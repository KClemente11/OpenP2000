#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Decode the Mr12Volt MCU payload protected by its repeating XOR mask.

BMW CIC packages begin with a 16-byte ASCII routing/version header. The bytes
after that header are XORed with a fixed 128-byte mask. The first decoded word
does not currently behave as a Cortex-M initial stack pointer, so this tool
preserves it by default and offers an explicit analysis-only SP replacement.
"""

from __future__ import annotations

import argparse
import struct
from dataclasses import dataclass
from pathlib import Path


HEADER_SIZE = 16
XOR_MASK = bytes.fromhex(
    "8757fb392198cb0559189f2c2d660d1e"
    "ea3182af076b7c991a2a3c7770f08655"
    "20015862cc1ca1c3687570487a273e92"
    "663942843b6f718389050f19aa6b3353"
    "9025366fbefc63ca0691820729841289"
    "081710131117201215020d1988480607"
    "31fd9697cf3a94598a253e077a3b680d"
    "3e504f38a36a49532936376d540c92fc"
)

# These v3.8 first-block values are routing/update metadata overwrites, not XOR
# mask bytes. Repair them only in a disposable analysis copy.
V38_VECTOR_PATCHES = {
    7: 0x00000000,
    8: 0x00000000,
    13: 0x00000000,
    19: 0x08004247,
    20: 0x08004247,
    26: 0x08004211,
    30: 0x08005125,
}


@dataclass(frozen=True)
class DecodedPackage:
    header: bytes
    image: bytes


def is_routing_header(header: bytes) -> bool:
    return len(header) == HEADER_SIZE and all(0x20 <= byte < 0x7F for byte in header)


def xor_with_mask(data: bytes, mask: bytes = XOR_MASK) -> bytes:
    if not mask:
        raise ValueError("XOR mask must not be empty")
    return bytes(byte ^ mask[index % len(mask)] for index, byte in enumerate(data))


def decode_package(data: bytes) -> DecodedPackage:
    if len(data) < HEADER_SIZE:
        raise ValueError("package is shorter than its 16-byte routing header")
    header = data[:HEADER_SIZE]
    if not is_routing_header(header):
        raise ValueError("package does not have a printable 16-byte routing header")
    return DecodedPackage(header=header, image=xor_with_mask(data[HEADER_SIZE:]))


def patch_initial_sp(image: bytes, initial_sp: int) -> bytes:
    if len(image) < 4:
        raise ValueError("decoded image is too short to contain an initial SP")
    if not 0x20000000 <= initial_sp < 0x20020000 or initial_sp % 4:
        raise ValueError("initial SP must be an aligned Cortex-M SRAM address")
    output = bytearray(image)
    struct.pack_into("<I", output, 0, initial_sp)
    return bytes(output)


def patch_vector_words(image: bytes, patches: dict[int, int]) -> bytes:
    if len(image) < (max(patches, default=-1) + 1) * 4:
        raise ValueError("decoded image is too short for the requested vector patches")
    output = bytearray(image)
    for index, value in patches.items():
        struct.pack_into("<I", output, index * 4, value)
    return bytes(output)


def vector_words(image: bytes, count: int = 32) -> list[int]:
    available = min(count, len(image) // 4)
    return list(struct.unpack_from(f"<{available}I", image)) if available else []


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path, help="packaged Mr12Volt MCU update")
    parser.add_argument("--output", "-o", type=Path, required=True, help="decoded image path")
    parser.add_argument(
        "--initial-sp",
        type=lambda value: int(value, 0),
        help="analysis-only replacement for decoded word zero, for example 0x20010000",
    )
    parser.add_argument(
        "--repair-v38-vectors",
        action="store_true",
        help="analysis-only repair of known v3.8 metadata-overwritten vector words",
    )
    parser.add_argument("--vectors", action="store_true", help="print the first 32 decoded words")
    return parser


def main() -> int:
    args = build_parser().parse_args()
    decoded = decode_package(args.package.read_bytes())
    image = decoded.image
    original_word = struct.unpack_from("<I", image)[0] if len(image) >= 4 else None
    if args.initial_sp is not None:
        image = patch_initial_sp(image, args.initial_sp)
    if args.repair_v38_vectors:
        if decoded.header != b"2021_bmwCIC_v3.8":
            raise SystemExit("--repair-v38-vectors requires the v3.8 CIC package")
        image = patch_vector_words(image, V38_VECTOR_PATCHES)

    args.output.write_bytes(image)
    print(f"routing header: {decoded.header.decode('ascii')}")
    print(f"decoded bytes: {len(image)}")
    print(f"XOR period: {len(XOR_MASK)} bytes")
    if original_word is not None:
        print(f"decoded word zero: 0x{original_word:08x}")
    if args.initial_sp is not None:
        print(f"analysis SP replacement: 0x{args.initial_sp:08x}")
    if args.repair_v38_vectors:
        print(f"analysis vector repairs: {len(V38_VECTOR_PATCHES)} words")
    print(f"output: {args.output}")
    if args.vectors:
        for index, word in enumerate(vector_words(image)):
            print(f"  vector[{index:02d}] = 0x{word:08x}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
