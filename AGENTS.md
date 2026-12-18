# AGENTS.md

Ethernet bootloader for the PLCJS module family (STM32F407VGT6, KSZ8863 switch,
firmware update over Modbus TCP). This file is the orientation map for agents;
user-facing documentation lives in `README.md` / `README_RU.md`, and the
update-utility protocol spec in `FW_UTIL_PROG_SPEC/`.

**This bootloader serves every module variant.** The code is identical across
boards; `PRODUCT_ID` / `HW_REVISION` select identity and the LED/button
pinout at build time.

**This repo owns the contracts the whole workspace depends on.** `flash_map.h`,
`app_validate.h` (`fw_header_t`) and `scripts/variants.csv` are the
authoritative definitions; every application firmware mirrors them by hand. A
change here is a breaking change for four other repos — see *Multi-repo*.

## Build

Toolchain: **`arm-none-eabi-gcc`** via `arm-none-eabi-toolchain.cmake` — note
this differs from the application firmwares, which use `starm-clang`. There are
no CMake presets here; the build is driven by scripts.

All variants at once (reads `scripts/variants.csv`, one isolated build dir per
variant, artefacts copied to `dist/`):

```powershell
./scripts/build_all.ps1                      # every variant, Release
./scripts/build_all.ps1 -Variant 4rtd -Clean # one variant, fresh
./scripts/build_all.ps1 -Config Debug
```

Single variant by hand:

```
cmake -B build -G Ninja --toolchain arm-none-eabi-toolchain.cmake -DPRODUCT_ID=0x504C1202 -DHW_REVISION=0x010101
cmake --build build
```

`PRODUCT_ID` and `HW_REVISION` are CMake cache variables that become the
`PRODUCT_ID_DEFAULT` / `HW_REVISION_DEFAULT` compile definitions consumed by
`flash_map.h`. Defaults are the 12DI values (`0x504C1201`, `0x020000`). Only HW 2.x (PD13/PD15) is supported for 12DI; HW 1.0 is archived.
BL 1.12 uses PE9/PE10 for all eight-channel modules. PC8 must never be driven on 8UAI (RCLK).

`scripts/make_metadata.ps1` produces a 340-byte sector-5 record for offline SWD
seeding of an already flashed application. It is not the OTA transport metadata
generator. Image size and CRC travel as OTA parameters, outside the image header.
It validates vectors and header for both standalone and `service_flash.ps1`
use. Optional identity arguments are assertions, never overrides.

`scripts/service_flash.ps1` is the supported "cheat" path for RMA/debug: it
programs an application over ST-Link (sectors 6-7) and then the matching
metadata (sector 5). It is needed because since 1.8 `boot_entry_should_stay()`
CRC-checks the installed image against `app_image_size/app_image_crc32` from the
metadata before every boot — an app flashed over SWD (IDE/debugger, ST-Link
`-w`) without matching metadata keeps the board in the bootloader. Never
mass-erase: sector 11 holds the write-once calibration of 4RTD/8AIC/8AOC and the 8AOV journal.

Host tests live in `tests/`: configure with a native C compiler using
`cmake -S tests -B build/host-tests -G Ninja -DCMAKE_C_COMPILER=gcc`, build, then
`ctest --test-dir build/host-tests --output-on-failure`. Node tests:
`node --test tests/test_client.mjs`. Flash/power-cut tests use mapped host memory,
not hardware. "Hardware verified" still requires a real OTA/power-cut campaign.

### Node helpers (`tools/`)
- `fw_update.mjs` — reference OTA client: PDP discovery, then
  BEGIN → blocks → FINALIZE → INSTALL. The Qt tool's `FwWorker` is a port of this.
- `device_id.mjs` — computes a board's MAC / link-local label address from its
  UID (`--stlink --variant 12do`).
- `hil/` — hardware-in-the-loop helpers (PDP scan / SET_NET, abandoned-session timeout, fault injection). See `tools/hil/README.md`.

## Module map (`Application/`)

| Module | Responsibility |
|---|---|
| `boot/boot_main.c` | The state machine. Start here. |
| `boot/boot_entry.c` | Entry decision: stay in the bootloader or jump to the app. |
| `boot/boot_jump.c` | Vector-table relocation and the jump into the application. |
| `boot/boot_state.h` | `boot_state_t` / `boot_error_t` enums, reported over Modbus. |
| `flash/flash_map.h` | **Authoritative** Flash/RAM layout and identity defaults. |
| `flash/flash_if.c` | Erase/program primitives. |
| `flash/metadata.c` | Persistent update state in sector 5. |
| `validate/app_validate.c` | Vector sanity, header identity check, CRC32 over the image. |
| `installer/fw_installer.c` | Copies staging → application. |
| `modbus/fw_update_proto.c` | The OTA register interface. **Protocol documented in the header comment of `fw_update_proto.h`.** |
| `modbus/modbus_boot_server.c` | Modbus TCP server used while in the bootloader. |
| `discovery/` | PDP responder — advertises `inBoot` so tools can find a bootloader by MAC. SET_NET is applied only after the `addr_probe` check. |
| `addr_probe/` | Non-blocking ARP address-in-use probe (3 probes + wait, lwIP timers). **`LWIP/Target/ethernetif.c` must call `addr_probe_input(p)` for every received frame before `netif->input()`**; the file is mirrored in every application firmware. |
| `net_id/` | MAC / link-local IPv4 from the MCU UID — identical algorithm to the apps, so the address does not change across the app↔bootloader transition. |
| `net_id/netbiosns.c` | NetBIOS name responder. |
| `crc/crc32.c` | CRC32 used for image verification. |
| `led/led_indication.c` | Bootloader-specific LED patterns; STAT_LED is driven by a TIM7 software PWM (IDLE = 1 Hz fade). **TIM7 is taken**; `led_indication_deinit()` must run before `boot_jump_to_app()`. |
| `third_party/nanomodbus/` | Vendored protocol library. |

## Flash and RAM layout (authoritative)

| Sector | Address | Size | Usage |
|---|---|---|---|
| 0–4 | `0x08000000` | 128 KB | Bootloader |
| 5 | `0x08020000` | 128 KB | Update metadata |
| 6–7 | `0x08040000` | 256 KB | Application |
| 8–9 | `0x08080000` | 256 KB | Staging |
| 10 | `0x080C0000` | 128 KB | Application settings (NVM) |
| 11 | `0x080E0000` | 128 KB | Nominally a 3rd staging sector — **currently unused** |

Max firmware image: 256 KB (staging is treated as contiguous sectors 8–9 only;
sector 11 is non-contiguous and not used).

**Sector 11 is not free.** The 4RTD firmware stores its *write-once* calibration
there (`Application/calstore/` in that repo). Extending staging to use sector 11
would silently destroy factory calibration on those boards. Do not repurpose it
without coordinating with `PLCJS_ETH_MODULE_4RTD_D4MG_...`.

Linker: bootloader `FLASH` origin is `0x08000000`, length 128 K (applications
link at `0x08040000`). `RAM` length is `0x1FFF0`, not 128 K — the top 16 bytes
hold the no-init boot-request cell. **Both this script and every application
linker script must reserve it identically.**

## Invariants

### Contracts mirrored by hand in other repos
Change any of these and you must update all four application firmwares in the
same breath, or OTA/discovery breaks in the field:

- **`fw_header_t`** (`Application/validate/app_validate.h`) — packed, 28 bytes.
  Mirrored as `fw_header_t` in each firmware's `Application/fw_header/fw_header.h`.
- **`FW_HEADER_OFFSET = 0x200`** — the header sits at `APP_FLASH_BASE + 0x200`,
  right after the vector table. Each application's linker script pads
  `.fw_header` to exactly this offset.
- **`BOOT_REQUEST_FLAG_ADDR = 0x2001FFF0`, `BOOT_REQUEST_MAGIC = 0xB007CAFE`** —
  the app writes the magic into no-init RAM and resets to request that the
  bootloader stay active. One-shot: the bootloader clears it on entry. Survives a
  warm reset (`NVIC_SystemReset`), not a power cycle.
- **`FW_IMAGE_MAGIC = 0x504C434A`** ("PLCJ").
- **Flash map** — sector boundaries above.
- **PDP wire format** — 38-byte IDENTIFY, fixed 16-byte name field, UDP/20556.
  Shared with every firmware and with `Pdp.cpp` in ModbusTool.

CRC32 and image size are deliberately **not** in the header; they travel in OTA
metadata. Do not "improve" this by adding them.

### OTA acceptance rule
An image is accepted iff:
- `product_id` matches **exactly**, and
- `hw_revision` **major byte only** matches: `(hdr >> 8) == (expected >> 8)`.

Mind the two encodings: `fw_header_t.hw_revision` is 16-bit
`(major << 8) | minor`, while the bootloader's own `HW_REVISION_DEFAULT` and
`variants.csv` are 24-bit `(major << 16) | (minor << 8) | patch`. Pass
`HW_REVISION_DEFAULT_U16` (= `>> 8`) to `app_validate_header()`, never a bare
`(uint16_t)` cast — that truncation dropped the major byte and rejected every
HW2.x image with `PRODUCT_MISMATCH` (fixed in v1.6; HW1.x variants only worked
because `0x010101` truncates to `0x0101` by coincidence).

### Version policy — bump the minor on every change

**Mandatory.** Every change to bootloader behaviour ships with
`BOOTLOADER_VERSION` in `Application/flash/flash_map.h` incremented by one minor
(`0x0000010B` → `0x0000010C`). It is reported over Modbus (IR `0x0002`), so it is
the only way to identify which bootloader is on a board that will not boot its
application — an un-bumped change is a defect.

- Minor bump: any bootloader-only change.
- Major bump: only for a change that breaks the app-facing contract
  (`fw_header_t`, register interface, flash map, boot-request cell).
- Pure documentation-only commits do not need a bump.

Encoding is `(major << 8) | minor`, mirroring `fw_version` in `fw_header_t`.
Changelog: every version bump of any repo also adds an entry (`DATE -- reason`, appended
at the end) to `CHANGELOG.md` and the identical `CHANGELOG.txt` in this repo - one shared
file for the whole family; in this repo add it in the same commit as the bump.

Note the bootloader version is independent of application `fw_version` — do not
try to keep them aligned.

### Update sequence
`CMD_BEGIN_UPDATE` (with size/CRC/identity params) → repeated write-block →
`CMD_FINALIZE_UPDATE` (completeness + CRC over staging) → `CMD_INSTALL_UPDATE`
(copy staging → application) → `CMD_REBOOT`. Block payload is capped at
`FW_MAX_BLOCK_SIZE = 240` bytes (120 registers).

Identity is validated at BEGIN, and the image is validated again after install
(`BOOT_VERIFY_APP`). Never shorten that to a single check: a mid-install power
loss must leave the device recoverable in the bootloader, not booting a
half-written application.

BL 1.8 invariants:
- FINALIZE persists verified staging, never install intent. Reset waits for
  INSTALL; legacy FINALIZE-only flags are normalized in RAM. Only a durably
  started install is automatically retried, from the beginning of staging.
- Network initialization precedes every recovery/installer path. Mandatory
  metadata saves/read-back gate erase and successful completion. The single
  metadata sector is still not power-fail atomic; invalid records enter recovery.
- Installation/final verification locks modifying Modbus commands (exception 6)
  and PDP SET_NET/REBOOT. PDP mutations also require an exact nonzero target MAC.
- Block size 4..240, multiple of four; count/last length must match image size.
  Read-back precedes bitmap marking; identical duplicates do not program/count
  again. Finalization checks the complete bitmap and exact image CRC.
- MAC is appended at IR `0x0019..0x001B`, high byte first. Existing offsets stay
  fixed. Node/Qt select through PDP and verify MAC on the actual TCP connection
  before mutations and after reconnect. Protected writes require BL 1.8+.
- One client, no active-client eviction: 30 s idle, 5 s incomplete ADU, keepalive.
  Disconnect does not cancel installation. RX is bounded by an ADU/window; TX
  responses are retained on ERR_MEM.
- Ethernet TX is synchronous with descriptor release. Failure quarantines the
  buffer until MAC/DMA recovery, without KSZ reset. The app jump stops TIM7/DMA
  and disables SysTick after RCC deinit; the MSP handoff is an assembly trampoline.

BL 1.10 invariants:
- Watchdog (oot_wdg.c, register-level IWDG, LSI/128 reload 4095 = 16.4 s nominal,
  11.1 s worst case): armed in sm_check_entry() **only when the bootloader stays**,
  never on the plain jump to the app. Refreshed at the top of oot_run(), in the
  2 s post-install loop and around HAL_FLASHEx_Erase in lash_if.c (one erase call
  = up to two 128 KB sectors, ~4 s worst case — keep the timeout well above it).
  Frozen while a debugger halts the core (DBGMCU). An IWDG cannot be stopped, so
  after oot_jump_to_app() the application's MX_IWDG_Init() takes over the
  running counter: **every application must keep starting its IWDG early** (all
  five do, 8 s). A system reset clears the IWDG, so app->bootloader resets start
  clean. A watchdog reset re-enters the normal boot decision (valid app starts; an
  open session / interrupted install is kept or resumed).

BL 1.9 invariants:
- Abandoned sessions expire: `fw_proto_session_timeout()` (called from
  `sm_commands()`) clears a session — blocks being received, or verified staging
  waiting for INSTALL — after `FW_SESSION_TIMEOUT_MS` (120 s) without a client
  write, sets `last_error = UPDATE_TIMEOUT`, and resets into the application only
  if it passes the full CRC check (otherwise the board stays in the bootloader).
  An idle bootloader without a session never expires. The logic is in
  `fw_update_proto.c` (no HAL dependency) so host tests cover it.
- PDP `SET_NET` answers only after `addr_probe` finished: status 1 if the address
  answers (PC, PLC or another module), status 0 once applied. Re-applying the
  current address and retransmits of the pending request are answered/ignored
  without a new probe. Tools must wait ~1.5 s for the reply.
- Verified on hardware: abandoned-session timeout (4RTD), SET_NET rejection
  against the PC and two modules, OTA of 12DI/12DO/4RTD, three bootloaders on
  one segment, corrupt/erased/half-written application at boot. Real power loss
  mid-erase/program is NOT verified: an SWD reset is serviced only after the Flash
  operation completes (44/44 attempts landed outside it), so it cannot imitate one.

## Gotchas

- **Never brick the recovery path.** Any change to `boot_entry.c`,
  `boot_jump.c` or the linker script can make boards unreachable with no
  software remedy — they would need SWD. Review these with extra care and prefer
  additive changes.
- The bootloader must leave the KSZ8863 usable for the application, and vice
  versa: the switch survives warm resets by design (`ETHRST` stays high, board
  pull-up covers the reset window). Do not add an unconditional switch reset.
- `net_id/` must stay algorithmically identical to the applications' copy, or a
  device changes MAC/IP when it enters the bootloader and tools lose it
  mid-update.
- Discovery advertises `inBoot`; tools rely on it to distinguish a bootloader
  from a running application at the same address.
- Metadata lives in sector 5 and persists across resets — a stale session can
  affect the next boot decision. Check `metadata.c` before changing state logic.
- `variants.csv` is the single list of shipped variants; adding a board means
  adding a row there **and** creating the matching firmware repo identity.

## Known gaps (open work)

- **DEFERRED (owner has doubts): duplicate IPs that bypass the PDP probe.** Only PDP
  `SET_NET` is probed (bootloader 1.9+, apps 1.11/1.10/2.11/1.6/1.4). Still
  unprotected: writing the IP holding registers (HR104..116) + SAVE, and the stored
  static address applied at boot. The most likely commissioning mistake is switching
  several modules to static mode (HR116=0) without editing the IP: the factory
  static fields are `192.168.1.10` on every module, so they all collide. Idea if
  this is picked up again: probe on HR-SAVE and at boot, and on conflict fall back
  to link-local without persisting. Do not start without the owner's go-ahead.
- **Watchdog reset loop.** A hang with a persistent cause (the same state is
  re-entered after every reset) now shows up as a reset loop of ~16 s cycles
  instead of a static hang; neither is recoverable over the network. A no-init RAM
  counter of consecutive IWDG resets (12 spare bytes above the boot-request cell)
  could make the bootloader stay idle without resuming after N resets — not done.
- **Real power loss during Flash erase/program is unverified** (see 1.9
  invariants); needs a relay rig on the board supply.

## Multi-repo workspace

Sibling repos under `E:\STM_Programming\`:

| Repo | product_id | IR125 | Notes |
|---|---|---|---|
| `PLCJS_ETH_MODULE_12DI_D4MG_...` | `0x504C1201` | `0x12D1` | 12 discrete inputs. Reference variant for shared app subsystems. |
| `PLCJS_ETH_MODULE_12DQ_D4MG_...` | `0x504C1202` | `0x12D0` | 12 discrete outputs. **Product name is 12DO** (PDP name `12DO_xxxx`, `variants.csv` `12do`, ModbusTool map); only the repo / CMake project / artefact names keep the historical `12DQ` spelling. |
| `PLCJS_ETH_MODULE_4RTD_D4MG_...` | `0x504C0403` | `0x04D1` | 4x RTD, HW2.1 (`hw_revision 0x020100`, ADS1220). **Uses sector 11 for write-once calibration.** HW1.x boards need an `0x010101` build (firmware tag `hw1.1-last`). |
| `PLCJS_ETH_MODULE_8AIC_D4MG_...` | `0x504C0804` | `0x08AC` | 8x 4–20 mA current inputs (HW 1.0, two ADS1220). STAT_LED/FACT_RES on PE9/PE10 like 4RTD. **Also uses sector 11 for write-once calibration.** |
| `PLCJS_ETH_MODULE_8AOC_D4MG_...` | `0x504C0806` | `0x08A0` | HW 1.2 (`0x010200`): 8x 0–20 mA current outputs (DAC80508 + XTR111), Q19 on CTRL. PE9/PE10. **Also uses sector 11 for write-once calibration.** |
| `PLCJS_ETH_MODULE_8UAI_D4MG_...` | `0x504C0807` | `0x08A7` | 8 universal analog inputs (ADS8688 + TPIC6C595/74HC595 key chain). PE9/PE10. Sector 11 **not** used. SYSCLK 160 MHz (own clock tree; irrelevant to the bootloader). |
| `PLCJS_ETH_MODULE_8AIV_D4MG_...` | `0x504C0805` | `0x08A5` | 8 isolated voltage inputs on one ADS8688 (SPI1 behind an isolator, same wiring as 8UAI, no key chain). PE9/PE10. Sector 11 **not** used. SYSCLK 160 MHz (own clock tree; irrelevant to the bootloader). Bring-up platform for the ADS8688 path. |
| `PLCJS_ETH_MODULE_8AOV_D4MG_...` | `0x504C0808` | `0x08A8` | 8x 0–10 V voltage outputs (DAC80508 + MCP3008 readback). Same MCU pins as 8AOC. **Uses sectors 10 and 11** for its A/B settings/calibration journal. |
| `PLCJS_Module_ModbusTool` | — | — | Qt6 client; `FwWorker`/`BootloaderProtocol` implement this repo's OTA protocol, `Pdp.cpp` the discovery protocol. |

`scripts/variants.csv` additionally declares `4aic`, `4aiv` and `4ao`, which have
no firmware repo yet.

Changing the OTA register interface in `fw_update_proto.h` requires updating
`src/protocol/BootloaderProtocol.*` and `src/tabs/FwWorker.*` in ModbusTool, plus
`tools/fw_update.mjs` here. There is no shared code between them — three
independent implementations of the same protocol.

## Maintaining this file

`AGENTS.md` is a living document, not a one-time write. Update it **in the same
commit** as the change it describes — a stale map is worse than no map, because
it actively misleads. Touch it when:

- a contract mirrored in other repos changes (`fw_header_t`, `FW_HEADER_OFFSET`,
  `BOOT_REQUEST_*`, flash map, PDP wire format) — update the *Invariants* section
  here **and** the corresponding section in every application firmware;
- the OTA register interface (`fw_update_proto.h`) or update sequence changes;
- the build procedure, toolchain or linker contract changes;
- `BOOTLOADER_VERSION` is bumped and the version-policy text needs the new
  example value;
- a variant is added to or removed from `scripts/variants.csv`;
- the flash-sector-11 / 4RTD-calibration conflict rule changes.

Pure refactors with no behavioural change do not require an update, but when in
doubt, update — the cost is a few lines of text, the cost of a stale invariant
is a bricked board.
