#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Validate/decompress an ARM LZO zImage and report its boot/platform evidence."""

from __future__ import annotations

import argparse
import ctypes
import ctypes.util
import hashlib
import json
from pathlib import Path
import re
import struct
import sys
import zlib


LZOP_MAGIC = b"\x89LZO\x00\r\n\x1a\n"
ZIMAGE_MAGIC = 0x016F2818
MAX_KERNEL_SIZE = 128 * 1024 * 1024


class InspectionError(ValueError):
    """An image is unsupported, incomplete, or corrupt."""


class Reader:
    def __init__(self, data: bytes, offset: int):
        self.data = data
        self.offset = offset

    def read(self, size: int) -> bytes:
        if size < 0 or self.offset + size > len(self.data):
            raise InspectionError(f"truncated LZOP data at offset {self.offset:#x}")
        value = self.data[self.offset:self.offset + size]
        self.offset += size
        return value

    def number(self, size: int) -> int:
        return int.from_bytes(self.read(size), "big")


def load_lzo():
    candidates = [ctypes.util.find_library("lzo2"), "liblzo2.so.2", "liblzo2.dylib"]
    candidates.extend(str(path) for root in (Path("/opt/homebrew/Cellar/lzo"), Path("/usr/local/Cellar/lzo"))
                      for path in sorted(root.glob("*/lib/liblzo2.dylib"), reverse=True))
    for candidate in filter(None, candidates):
        try:
            library = ctypes.CDLL(candidate)
            function = library.lzo1x_decompress_safe
        except (OSError, AttributeError):
            continue
        function.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p,
                             ctypes.POINTER(ctypes.c_size_t), ctypes.c_void_p]
        function.restype = ctypes.c_int

        def decompress(source: bytes, expected_size: int) -> bytes:
            destination = ctypes.create_string_buffer(expected_size)
            size = ctypes.c_size_t(expected_size)
            status = function(source, len(source), destination, ctypes.byref(size), None)
            if status != 0 or size.value != expected_size:
                raise InspectionError(f"LZO decompression failed (status={status}, size={size.value}, expected={expected_size})")
            return destination.raw

        return decompress
    raise InspectionError("liblzo2 was not found; run on a host/container with liblzo2 installed, or expose it through the system library search path")


def checksum(data: bytes, crc: bool) -> int:
    return (zlib.crc32(data) if crc else zlib.adler32(data)) & 0xFFFFFFFF


def decompress_lzop(data: bytes, offset: int, decompressor=None) -> tuple[bytes, dict]:
    reader = Reader(data, offset)
    if reader.read(9) != LZOP_MAGIC:
        raise InspectionError(f"no LZOP header at {offset:#x}")
    header_start = reader.offset
    version = reader.number(2)
    reader.number(2)  # LZO library version.
    needed = reader.number(2) if version >= 0x0940 else 0x0900
    method = reader.number(1)
    if version >= 0x0940:
        reader.number(1)  # Compression level.
    flags = reader.number(4)
    if method not in (1, 2, 3) or needed > 0x1030:
        raise InspectionError(f"unsupported LZOP method/version: {method}/{needed:#x}")
    if flags & (0x40 | 0x400 | 0x800):
        raise InspectionError("LZOP extra fields, multipart streams, and filters are not supported")
    reader.read(8)  # Mode and modification time.
    if version >= 0x0940:
        reader.read(4)  # High timestamp word.
    reader.read(reader.number(1))
    header_end = reader.offset
    expected_header = reader.number(4)
    if checksum(data[header_start:header_end], bool(flags & 0x1000)) != expected_header:
        raise InspectionError(f"LZOP header checksum mismatch at {offset:#x}")

    output = bytearray()
    blocks = []
    while True:
        block_offset = reader.offset
        size = reader.number(4)
        if not size:
            break
        if size > MAX_KERNEL_SIZE or len(output) + size > MAX_KERNEL_SIZE:
            raise InspectionError(f"LZOP output exceeds {MAX_KERNEL_SIZE} bytes")
        compressed_size = reader.number(4)
        if not 0 < compressed_size <= size:
            raise InspectionError(f"invalid LZOP block size at {block_offset:#x}: {compressed_size}/{size}")
        adler_out = reader.number(4) if flags & 0x1 else None
        crc_out = reader.number(4) if flags & 0x100 else None
        compressed = compressed_size < size
        adler_in = reader.number(4) if compressed and flags & 0x2 else None
        crc_in = reader.number(4) if compressed and flags & 0x200 else None
        source = reader.read(compressed_size)
        for expected, use_crc in ((adler_in, False), (crc_in, True)):
            if expected is not None and checksum(source, use_crc) != expected:
                raise InspectionError(f"compressed block checksum mismatch at {block_offset:#x}")
        if compressed:
            if decompressor is None:
                decompressor = load_lzo()
            chunk = decompressor(source, size)
        else:
            chunk = source
        if len(chunk) != size:
            raise InspectionError(f"decompressed block size mismatch at {block_offset:#x}")
        for expected, use_crc in ((adler_out, False), (crc_out, True)):
            if expected is not None and checksum(chunk, use_crc) != expected:
                raise InspectionError(f"decompressed block checksum mismatch at {block_offset:#x}")
        output.extend(chunk)
        blocks.append({"offset": block_offset, "size": size, "compressed_size": compressed_size})
    if not output:
        raise InspectionError("LZOP stream has no kernel data")
    return bytes(output), {"offset": offset, "end_offset": reader.offset, "flags": flags,
                           "block_count": len(blocks), "blocks": blocks,
                           "checksums_verified": {"header": True, "decompressed_blocks": bool(flags & 0x101),
                                                  "compressed_blocks": bool(flags & 0x202)}}


def inspect_image(data: bytes, decompressor=None) -> tuple[dict, bytes]:
    if len(data) < 0x30:
        raise InspectionError("image is shorter than an ARM zImage header")
    magic, start, end = struct.unpack_from("<III", data, 0x24)
    if magic != ZIMAGE_MAGIC:
        raise InspectionError(f"invalid ARM little-endian zImage magic: {magic:#x}")
    if end - start != len(data):
        raise InspectionError(f"zImage size mismatch: header={end - start}, file={len(data)}")
    failures = []
    position = data.find(LZOP_MAGIC)
    while position >= 0:
        try:
            kernel, compression = decompress_lzop(data, position, decompressor)
            break
        except InspectionError as error:
            failures.append(f"{position:#x}: {error}")
        position = data.find(LZOP_MAGIC, position + 1)
    else:
        detail = "; ".join(failures) if failures else "no LZOP payload found"
        raise InspectionError(f"cannot extract kernel: {detail}")

    banner = re.search(rb"Linux version [^\x00\n]+", kernel)
    report = {"format": 1, "zimage": {"size": len(data), "sha256": hashlib.sha256(data).hexdigest(),
                                     "magic": magic, "start": start, "end": end},
              "compression": {"type": "lzop", **compression},
              "kernel": {"size": len(kernel), "sha256": hashlib.sha256(kernel).hexdigest(),
                         "banner": banner.group().decode("ascii", errors="replace") if banner else None,
                         "banner_offset": banner.start() if banner else None,
                         "armv7_processor_string": b"ARMv7 Processor\0" in kernel,
                         "ikconfig_start_present": b"IKCFG_ST" in kernel,
                         "ikconfig_end_present": b"IKCFG_ED" in kernel},
              "limitations": ["Decompression/checksums do not prove the kernel can boot.",
                              "An emulated board must match the kernel's platform, interrupt controller, timers, UART, and storage."]}
    # ARM 3.4 head.S places a linked pointer to this word at Image+0x48.
    if len(kernel) >= 0x4C:
        linked_word, = struct.unpack_from("<I", kernel, 0x48)
        virtual_base = linked_word - 0x48
        if virtual_base >= 0x80000000 and virtual_base & 0xFFFF == 0x8000:
            report["kernel"]["inferred_virtual_entry"] = virtual_base
            name_offset = kernel.find(b"ARK1680\0")
            if name_offset >= 0:
                pointer = struct.pack("<I", virtual_base + name_offset)
                descriptors = []
                for match in re.finditer(re.escape(pointer), kernel):
                    if match.start() >= 4 and match.start() + 8 <= len(kernel):
                        number, = struct.unpack_from("<I", kernel, match.start() - 4)
                        atag_offset, = struct.unpack_from("<I", kernel, match.start() + 4)
                        if number < 65536 and atag_offset == 0x100:
                            descriptors.append({"offset": match.start() - 4, "name": "ARK1680", "machine_id": number,
                                                "atag_offset": atag_offset})
                report["kernel"]["candidate_machine_descriptors"] = descriptors
    return report, kernel


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--report", type=Path, help="write the JSON report here instead of stdout")
    parser.add_argument("--raw-kernel", type=Path, help="also write the verified decompressed ARM Image")
    args = parser.parse_args()
    try:
        outputs = [path.resolve() for path in (args.report, args.raw_kernel) if path is not None]
        if args.image.resolve() in outputs or len(outputs) != len(set(outputs)):
            raise InspectionError("input, report, and raw-kernel paths must be different")
        report, kernel = inspect_image(args.image.read_bytes())
        rendered = json.dumps(report, indent=2, sort_keys=True) + "\n"
        if args.raw_kernel:
            args.raw_kernel.write_bytes(kernel)
        if args.report:
            args.report.write_text(rendered)
        else:
            print(rendered, end="")
    except (InspectionError, OSError) as error:
        print(f"kernel inspection failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
