# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
import importlib.util
import struct
import sys
import unittest
from pathlib import Path


MODULE_PATH = Path(__file__).parents[1] / "scripts" / "mcu_xor_decode.py"
SPEC = importlib.util.spec_from_file_location("mcu_xor_decode", MODULE_PATH)
MODULE = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
sys.modules[SPEC.name] = MODULE
SPEC.loader.exec_module(MODULE)


class McuXorDecodeTests(unittest.TestCase):
    def test_xor_mask_round_trip(self):
        source = bytes(range(256)) * 2
        encoded = MODULE.xor_with_mask(source)
        self.assertEqual(MODULE.xor_with_mask(encoded), source)

    def test_decode_requires_routing_header(self):
        with self.assertRaisesRegex(ValueError, "routing header"):
            MODULE.decode_package(bytes(256))

    def test_patch_initial_sp_is_explicit_and_little_endian(self):
        patched = MODULE.patch_initial_sp(bytes(16), 0x20010000)
        self.assertEqual(patched[:4], struct.pack("<I", 0x20010000))

    def test_known_v38_vector_block(self):
        package = Path(__file__).parents[1] / "firmware/original/mcu" / "LP2021_bmwCIC_App_v3.8.bin"
        if not package.exists():
            self.skipTest("v3.8 corpus member is not present")
        decoded = MODULE.decode_package(package.read_bytes())
        analysis_image = MODULE.patch_vector_words(decoded.image, MODULE.V38_VECTOR_PATCHES)
        words = MODULE.vector_words(analysis_image)
        self.assertEqual(words[1:7], [
            0x0800422D,
            0x08004235,
            0x08004237,
            0x08004239,
            0x0800423B,
            0x0800423D,
        ])
        self.assertEqual(words[7:11], [0, 0, 0, 0])
        self.assertEqual(words[11:16], [
            0x0800423F,
            0x08004241,
            0,
            0x08004243,
            0x08004245,
        ])


if __name__ == "__main__":
    unittest.main()
