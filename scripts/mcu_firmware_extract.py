#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Inspect Mr12Volt MCU updates and recover files from YMODEM captures.

This tool deliberately distinguishes a packaged MCU update from a raw
GD32F105 flash dump. The Box-P200 updater sends the packaged file unchanged
inside standard 128/1024-byte YMODEM blocks. BMW CIC packages can now be
decoded offline with ``mcu_xor_decode.py``; an SWD dump remains useful for
verifying the installed bytes and the initial stack-pointer word.
"""

from __future__ import annotations

import argparse
import hashlib
import math
import struct
from collections import Counter
from pathlib import Path


SOH = 0x01
STX = 0x02
EOT = 0x04


def crc16_ymodem(data: bytes) -> int:
    crc = 0
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
    return crc


def entropy(data: bytes) -> float:
    if not data:
        return 0.0
    counts = Counter(data)
    length = len(data)
    return -sum((count / length) * math.log2(count / length) for count in counts.values())


def cortex_vector_at(data: bytes, offset: int) -> tuple[int, int] | None:
    if offset < 0 or offset + 8 > len(data):
        return None
    stack, reset = struct.unpack_from("<II", data, offset)
    stack_ok = 0x20000000 <= stack < 0x20020000 and stack % 4 == 0
    reset_addr = reset & ~1
    reset_ok = bool(reset & 1) and (
        0x08000000 <= reset_addr < 0x08020000
        or offset <= reset_addr < offset + len(data)
    )
    return (stack, reset) if stack_ok and reset_ok else None


def vector_candidates(data: bytes) -> list[tuple[int, int, int]]:
    candidates = []
    for offset in range(0, max(0, len(data) - 7), 4):
        vector = cortex_vector_at(data, offset)
        if vector:
            candidates.append((offset, *vector))
    return candidates


def ascii_header(data: bytes) -> str | None:
    if len(data) < 16:
        return None
    header = data[:16]
    if all(0x20 <= byte < 0x7F for byte in header):
        return header.decode("ascii")
    return None


def inspect_file(path: Path) -> int:
    data = path.read_bytes()
    header = ascii_header(data)
    candidates = vector_candidates(data)

    print(f"file: {path}")
    print(f"size: {len(data)} bytes")
    print(f"sha256: {hashlib.sha256(data).hexdigest()}")
    print(f"entropy: {entropy(data):.4f} bits/byte")
    print(f"routing header: {header or 'none'}")
    if header and len(data) >= 0x238:
        print(f"platform code @ 0x0010: 0x{struct.unpack_from('<H', data, 0x10)[0]:04x}")
        print(
            "selectors @ 0x021c/0x022a/0x0236: "
            + ", ".join(f"0x{struct.unpack_from('<H', data, offset)[0]:04x}" for offset in (0x21C, 0x22A, 0x236))
        )
    print(f"Cortex-M vector candidates: {len(candidates)}")
    for offset, stack, reset in candidates[:8]:
        print(f"  0x{offset:08x}: SP=0x{stack:08x} reset=0x{reset:08x}")

    if header and not candidates:
        print("classification: packaged MCU update (not a directly loadable Cortex-M image)")
        return 0
    if candidates:
        print("classification: raw or near-raw Cortex-M firmware candidate")
        return 0
    print("classification: unknown opaque binary")
    return 1


def parse_metadata(payload: bytes) -> tuple[str, int | None]:
    fields = payload.split(b"\0")
    name = fields[0].decode("utf-8", errors="replace") if fields else ""
    size = None
    if len(fields) > 1:
        size_text = fields[1].split(b" ", 1)[0]
        try:
            size = int(size_text)
        except ValueError:
            pass
    return name, size


def extract_ymodem(capture: bytes) -> tuple[bytes, str, int | None, int]:
    position = 0
    metadata_seen = False
    filename = ""
    declared_size = None
    output = bytearray()
    expected_block = 1
    blocks = 0

    while position < len(capture):
        marker = capture[position]
        if marker == EOT:
            break
        if marker not in (SOH, STX):
            position += 1
            continue

        payload_size = 128 if marker == SOH else 1024
        frame_size = 3 + payload_size + 2
        if position + frame_size > len(capture):
            raise ValueError(f"truncated YMODEM frame at capture offset 0x{position:x}")

        block = capture[position + 1]
        complement = capture[position + 2]
        payload = capture[position + 3 : position + 3 + payload_size]
        received_crc = int.from_bytes(capture[position + 3 + payload_size : position + frame_size], "big")
        if complement != (block ^ 0xFF):
            raise ValueError(f"bad block complement at capture offset 0x{position:x}")
        calculated_crc = crc16_ymodem(payload)
        if received_crc != calculated_crc:
            raise ValueError(
                f"bad CRC at capture offset 0x{position:x}: got 0x{received_crc:04x}, expected 0x{calculated_crc:04x}"
            )

        if block == 0 and not metadata_seen:
            filename, declared_size = parse_metadata(payload)
            metadata_seen = True
        elif metadata_seen:
            if block == ((expected_block - 1) & 0xFF):
                pass  # retransmission; ignore the duplicate
            elif block != (expected_block & 0xFF):
                raise ValueError(f"unexpected block {block}, expected {expected_block & 0xFF}")
            else:
                output.extend(payload)
                expected_block += 1
                blocks += 1

        position += frame_size

    if not metadata_seen:
        raise ValueError("no YMODEM metadata block found")
    if declared_size is not None:
        if len(output) < declared_size:
            raise ValueError(f"capture contains {len(output)} data bytes, expected {declared_size}")
        del output[declared_size:]
    return bytes(output), filename, declared_size, blocks


def extract_capture(capture_path: Path, output_path: Path | None) -> int:
    recovered, filename, declared_size, blocks = extract_ymodem(capture_path.read_bytes())
    destination = output_path or Path(filename or "recovered-mcu-update.bin")
    destination.write_bytes(recovered)
    print(f"metadata filename: {filename or '(empty)'}")
    print(f"declared size: {declared_size if declared_size is not None else '(missing)'}")
    print(f"data blocks: {blocks}")
    print(f"recovered: {destination} ({len(recovered)} bytes)")
    print(f"sha256: {hashlib.sha256(recovered).hexdigest()}")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    inspect_parser = subparsers.add_parser("inspect", help="classify and inspect an MCU binary")
    inspect_parser.add_argument("path", type=Path)

    capture_parser = subparsers.add_parser("extract-ymodem", help="recover an update file from a raw UART/YMODEM capture")
    capture_parser.add_argument("capture", type=Path)
    capture_parser.add_argument("--output", "-o", type=Path)
    return parser


def main() -> int:
    args = build_parser().parse_args()
    if args.command == "inspect":
        return inspect_file(args.path)
    if args.command == "extract-ymodem":
        return extract_capture(args.capture, args.output)
    raise AssertionError(args.command)


if __name__ == "__main__":
    raise SystemExit(main())
