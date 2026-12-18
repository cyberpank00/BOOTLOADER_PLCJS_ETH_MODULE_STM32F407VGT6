"""Offline regression tests for make_metadata.ps1. No programmer required."""
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest
import zlib


SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "make_metadata.ps1"
SHELL = shutil.which("powershell") or shutil.which("pwsh")


@unittest.skipUnless(SHELL, "PowerShell required")
class MetadataTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.output = self.root / "meta.bin"
        self.image = bytearray(1024)
        struct.pack_into("<II", self.image, 0, 0x2001FFF0, 0x08040301)
        struct.pack_into("<IIH2xI", self.image, 0x200, 0x504C434A, 0x504C0806, 0x0102, 0x0105)

    def generate(self, *args):
        (self.root / "app.bin").write_bytes(self.image)
        return subprocess.run(
            [SHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(SCRIPT),
             "-AppBin", "app.bin", "-OutBin", "meta.bin", *args],
            cwd=self.root, capture_output=True)

    def test_identity_and_crc(self):
        result = self.generate()
        self.assertEqual(result.returncode, 0, result.stderr)
        data = self.output.read_bytes()
        self.assertEqual(len(data), 340)
        self.assertEqual(struct.unpack_from("<IIH", data, 28), (0x0105, 0x504C0806, 0x0102))
        self.assertEqual(struct.unpack_from("<III", data, 48),
                         (0x0105, len(self.image), zlib.crc32(self.image)))
        self.assertEqual(struct.unpack_from("<I", data, 336)[0], zlib.crc32(data[:336]))

    def test_rejection_preserves_output(self):
        self.output.write_bytes(b"previous")
        for key, wrong in [("-ProductId", "0x504C1202"), ("-HwRevision", "0x0101"),
                           ("-FwVersion", "0x0104")]:
            with self.subTest(key=key):
                self.assertNotEqual(self.generate(key, wrong).returncode, 0)
                self.assertEqual(self.output.read_bytes(), b"previous")
        for offset in (0, 4, 0x200, 0x210):
            with self.subTest(offset=offset):
                self.image[offset] ^= 1
                self.assertNotEqual(self.generate().returncode, 0)
                self.assertEqual(self.output.read_bytes(), b"previous")
                self.image[offset] ^= 1


if __name__ == "__main__":
    unittest.main()
