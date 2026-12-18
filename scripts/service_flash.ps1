<#
    service_flash.ps1 - SERVICE / RMA path: program an application image through
    ST-Link and seed the matching bootloader metadata, so the bootloader accepts
    it without an OTA cycle.

    OTA is the only supported production path. Since bootloader 1.8 the boot
    decision runs a full CRC check of the installed image against the size and
    CRC stored in the sector-5 metadata, so an application written over SWD
    without matching metadata is refused (the board stays in the bootloader).
    This script writes both.

    What it touches:  sector 5 (metadata) and the application sectors needed by
                      the image (6-7).
    What it keeps:    bootloader (0-4), settings (10) and the 4RTD / 8AIC / 8AOC
                      write-once calibration (11). It never mass-erases.

    Order is power-cut safe: application first, metadata last. A cut in between
    leaves the old metadata, whose CRC no longer matches, so the board stays in
    the bootloader and can be recovered over OTA.

    The metadata fields (product id, hw revision, fw version) are read from the
    image's own fw_header_t (offset 0x200). The bootloader still rejects an image
    whose product id does not match its own build, so a wrong-variant image ends
    up in the bootloader, not running.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$AppBin,
    [string]$Cli,
    [string]$Serial,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'

$AppBase  = 0x08040000
$MetaBase = 0x08020000
$AppBin = (Resolve-Path -LiteralPath $AppBin).Path

# --- metadata ------------------------------------------------------------------
$meta = Join-Path ([IO.Path]::GetTempPath()) ('metadata_' + [Guid]::NewGuid().ToString('N') + '.bin')
& "$PSScriptRoot\make_metadata.ps1" -AppBin $AppBin -OutBin $meta

# --- programmer ----------------------------------------------------------------
if (-not $Cli) {
    $c = Get-Command STM32_Programmer_CLI -ErrorAction SilentlyContinue
    if ($c) { $Cli = $c.Source }
    else {
        $Cli = Get-ChildItem 'C:\ST\STM32CubeCLT_*\STM32CubeProgrammer\bin\STM32_Programmer_CLI.exe' -ErrorAction SilentlyContinue |
               Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
    }
}
if (-not $Cli -or -not (Test-Path $Cli)) { throw 'STM32_Programmer_CLI not found; pass -Cli' }

$conn = @('-c', 'port=SWD', 'mode=UR', 'reset=HWrst')
if ($Serial) { $conn += "sn=$Serial" }
$cliArgs = $conn + @('-w', $AppBin, ('0x{0:X8}' -f $AppBase), '-v',
                  '-w', $meta, ('0x{0:X8}' -f $MetaBase), '-v', '-rst')
Write-Host "Command : $Cli $($cliArgs -join ' ')"
if ($DryRun) { Write-Host 'Dry run: nothing programmed.'; Remove-Item $meta -ErrorAction SilentlyContinue; return }

& $Cli @cliArgs
$rc = $LASTEXITCODE
Remove-Item $meta -ErrorAction SilentlyContinue
if ($rc -ne 0) { throw "STM32_Programmer_CLI failed (exit $rc)" }
Write-Host 'Done. The application should start; confirm with PDP discovery.'
