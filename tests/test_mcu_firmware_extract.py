# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
import importlib.util
import tempfile
import unittest
from pathlib import Path


MODULE_PATH = Path(__file__).parents[1] / "scripts" / "mcu_firmware_extract.py"
SPEC = importlib.util.spec_from_file_location("mcu_firmware_extract", MODULE_PATH)
MODULE = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(MODULE)


def frame(marker, block, payload):
    size = 128 if marker == MODULE.SOH else 1024
    padded = payload.ljust(size, b"\0")
    crc = MODULE.crc16_ymodem(padded)
    return bytes((marker, block, block ^ 0xFF)) + padded + crc.to_bytes(2, "big")


class FirmwareExtractTests(unittest.TestCase):
    def test_crc_standard_vector(self):
        self.assertEqual(MODULE.crc16_ymodem(b"123456789"), 0x31C3)

    def test_extracts_and_trims_ymodem_payload(self):
        data = bytes(range(256)) * 5
        metadata = b"LP2021_bmwCIC_App_v3.8.bin\0" + str(len(data)).encode() + b"\0"
        capture = b"noise" + frame(MODULE.SOH, 0, metadata)
        capture += frame(MODULE.STX, 1, data[:1024])
        capture += frame(MODULE.STX, 2, data[1024:]) + bytes((MODULE.EOT,))

        recovered, name, size, blocks = MODULE.extract_ymodem(capture)
        self.assertEqual(recovered, data)
        self.assertEqual(name, "LP2021_bmwCIC_App_v3.8.bin")
        self.assertEqual(size, len(data))
        self.assertEqual(blocks, 2)

    def test_detects_cortex_m_vector(self):
        raw = (0x20005000).to_bytes(4, "little") + (0x08000101).to_bytes(4, "little")
        self.assertEqual(MODULE.cortex_vector_at(raw, 0), (0x20005000, 0x08000101))


if __name__ == "__main__":
    unittest.main()
