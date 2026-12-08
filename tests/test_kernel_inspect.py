# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
import struct
import unittest

from scripts.kernel_inspect import (
    InspectionError, LZOP_MAGIC, MAX_KERNEL_SIZE, ZIMAGE_MAGIC,
    checksum, decompress_lzop, inspect_image,
)


def lzop_stream(payload=b"Linux version 3.4.0 test\n\0ARMv7 Processor\0", flags=1, source=None):
    header = struct.pack(">HHHBBIIIIB", 0x1030, 0x2060, 0x0940, 3, 9, flags, 0, 0, 0, 0)
    header_checksum = struct.pack(">I", checksum(header, bool(flags & 0x1000)))
    block = struct.pack(">II", len(payload), len(source) if source is not None else len(payload))
    for mask, crc in ((1, False), (0x100, True)):
        if flags & mask:
            block += struct.pack(">I", checksum(payload, crc))
    if source is not None:
        for mask, crc in ((2, False), (0x200, True)):
            if flags & mask:
                block += struct.pack(">I", checksum(source, crc))
    return LZOP_MAGIC + header + header_checksum + block + (payload if source is None else source) + b"\0" * 4


def zimage(stream):
    header = bytearray(0x30)
    struct.pack_into("<III", header, 0x24, ZIMAGE_MAGIC, 0, len(header) + len(stream))
    return bytes(header) + stream


class KernelInspectTests(unittest.TestCase):
    def test_stored_block_and_metadata(self):
        report, kernel = inspect_image(zimage(lzop_stream()))
        self.assertEqual(report["kernel"]["banner"], "Linux version 3.4.0 test")
        self.assertTrue(report["kernel"]["armv7_processor_string"])
        self.assertFalse(report["kernel"]["ikconfig_start_present"])
        self.assertEqual(report["compression"]["block_count"], 1)
        self.assertEqual(kernel, b"Linux version 3.4.0 test\n\0ARMv7 Processor\0")

    def test_crc_and_adler_checksums_for_compressed_block(self):
        payload = b"kernel" * 20
        source = b"compressed"
        flags = 1 | 2 | 0x100 | 0x200 | 0x1000
        result, info = decompress_lzop(lzop_stream(payload, flags, source), 0,
                                       lambda data, size: payload if data == source and size == len(payload) else b"")
        self.assertEqual(result, payload)
        self.assertTrue(all(info["checksums_verified"].values()))

    def test_skips_false_magic_before_valid_stream(self):
        report, _ = inspect_image(zimage(LZOP_MAGIC + b"invalid header bytes" + lzop_stream()))
        self.assertGreater(report["compression"]["offset"], 0x30)

    def test_bad_zimage_magic_and_length(self):
        with self.assertRaisesRegex(InspectionError, "shorter"):
            inspect_image(b"short")
        with self.assertRaisesRegex(InspectionError, "magic"):
            inspect_image(bytes(0x30))
        with self.assertRaisesRegex(InspectionError, "size mismatch"):
            inspect_image(zimage(lzop_stream()) + b"trailing")

    def test_rejects_header_checksum_corruption(self):
        stream = bytearray(lzop_stream())
        stream[9 + 8 + 4] ^= 1
        with self.assertRaisesRegex(InspectionError, "header checksum"):
            decompress_lzop(bytes(stream), 0)

    def test_rejects_payload_corruption(self):
        stream = bytearray(lzop_stream())
        stream[-5] ^= 1
        with self.assertRaisesRegex(InspectionError, "decompressed block checksum"):
            decompress_lzop(bytes(stream), 0)

    def test_rejects_compressed_checksum_corruption_before_decompression(self):
        stream = bytearray(lzop_stream(b"kernel" * 20, 3, b"compressed"))
        stream[-5] ^= 1
        with self.assertRaisesRegex(InspectionError, "compressed block checksum"):
            decompress_lzop(bytes(stream), 0, lambda data, size: self.fail("corrupt data was decompressed"))

    def test_rejects_wrong_decompressed_size(self):
        with self.assertRaisesRegex(InspectionError, "size mismatch"):
            decompress_lzop(lzop_stream(b"kernel" * 20, 1, b"compressed"), 0,
                            lambda data, size: b"short")

    def test_rejects_truncated_stream(self):
        with self.assertRaisesRegex(InspectionError, "truncated"):
            decompress_lzop(lzop_stream()[:-1], 0)

    def test_rejects_unbounded_block_size(self):
        stream = bytearray(lzop_stream())
        struct.pack_into(">I", stream, 38, MAX_KERNEL_SIZE + 1)
        with self.assertRaisesRegex(InspectionError, "exceeds"):
            decompress_lzop(bytes(stream), 0)

    def test_rejects_invalid_compressed_size(self):
        stream = bytearray(lzop_stream())
        struct.pack_into(">I", stream, 42, 0)
        with self.assertRaisesRegex(InspectionError, "invalid LZOP block size"):
            decompress_lzop(bytes(stream), 0)

    def test_multiple_stored_blocks(self):
        first = lzop_stream(b"first")
        second = lzop_stream(b"second")
        payload, info = decompress_lzop(first[:-4] + second[38:], 0)
        self.assertEqual(payload, b"firstsecond")
        self.assertEqual(info["block_count"], 2)

    def test_extracts_ark_machine_descriptor(self):
        kernel = bytearray(0x300)
        struct.pack_into("<I", kernel, 0x48, 0x80008048)
        kernel[0x100:0x108] = b"ARK1680\0"
        struct.pack_into("<III", kernel, 0x200, 4200, 0x80008100, 0x100)
        report, _ = inspect_image(zimage(lzop_stream(bytes(kernel))))
        self.assertEqual(report["kernel"]["inferred_virtual_entry"], 0x80008000)
        self.assertEqual(report["kernel"]["candidate_machine_descriptors"],
                         [{"offset": 0x200, "name": "ARK1680", "machine_id": 4200, "atag_offset": 0x100}])


if __name__ == "__main__":
    unittest.main()
