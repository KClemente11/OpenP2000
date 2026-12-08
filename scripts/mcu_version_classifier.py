#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Classify transformation behavior across related MCU update versions."""

from __future__ import annotations

import argparse
import math
from collections import Counter
from dataclasses import dataclass
from difflib import Match, SequenceMatcher
from functools import reduce
from itertools import combinations
from pathlib import Path
from typing import Sequence, TypeVar


T = TypeVar("T")


@dataclass(frozen=True)
class PairMetrics:
    left: Path
    right: Path
    size_delta: int
    observed_equality: float
    independent_equality: float
    equality_lift: float
    best_shift: int
    best_shift_equality: float
    top_xor: tuple[tuple[int, int], ...]


def independent_equality(left: bytes, right: bytes) -> float:
    """Expected equality for independent bytes with the observed marginals."""
    if not left or not right:
        return 0.0
    left_counts = Counter(left)
    right_counts = Counter(right)
    return sum(
        (left_counts[value] / len(left)) * (right_counts[value] / len(right))
        for value in range(256)
    )


def equality_at_shift(left: bytes, right: bytes, shift: int) -> float:
    """Compare left[i] with right[i + shift] over their common range."""
    left_start = max(0, -shift)
    right_start = max(0, shift)
    length = min(len(left) - left_start, len(right) - right_start)
    if length <= 0:
        return 0.0
    equal = sum(
        left[left_start + index] == right[right_start + index]
        for index in range(length)
    )
    return equal / length


def best_shift(
    left: bytes,
    right: bytes,
    maximum: int = 256,
    step: int = 8,
) -> tuple[int, float]:
    candidates = (
        (shift, equality_at_shift(left, right, shift))
        for shift in range(-maximum, maximum + 1, step)
    )
    return max(candidates, key=lambda item: (item[1], -abs(item[0])))


def pair_metrics(
    left_path: Path,
    right_path: Path,
    start: int,
    maximum_shift: int,
    shift_step: int,
) -> PairMetrics:
    left_full = left_path.read_bytes()
    right_full = right_path.read_bytes()
    left = left_full[start:]
    right = right_full[start:]
    common = min(len(left), len(right))
    aligned_left = left[:common]
    aligned_right = right[:common]
    observed = equality_at_shift(aligned_left, aligned_right, 0)
    expected = independent_equality(aligned_left, aligned_right)
    shift, shifted_equality = best_shift(left, right, maximum_shift, shift_step)
    xor_counts = Counter(a ^ b for a, b in zip(aligned_left, aligned_right))
    return PairMetrics(
        left=left_path,
        right=right_path,
        size_delta=len(right_full) - len(left_full),
        observed_equality=observed,
        independent_equality=expected,
        equality_lift=observed / expected if expected else math.inf,
        best_shift=shift,
        best_shift_equality=shifted_equality,
        top_xor=tuple(xor_counts.most_common(8)),
    )


def longest_matching_blocks(
    left: Sequence[T], right: Sequence[T], limit: int = 12
) -> list[Match]:
    blocks = SequenceMatcher(None, left, right, autojunk=False).get_matching_blocks()
    return sorted((block for block in blocks if block.size), key=lambda block: block.size, reverse=True)[:limit]


def split_records(data: bytes, start: int, width: int, footer_size: int) -> tuple[list[bytes], bytes]:
    end = len(data) - footer_size if footer_size else len(data)
    body = data[start:end]
    if len(body) % width:
        raise ValueError(
            f"body length {len(body)} is not divisible by {width} "
            f"(start=0x{start:x}, footer={footer_size})"
        )
    records = [body[offset : offset + width] for offset in range(0, len(body), width)]
    footer = data[end:] if footer_size else b""
    return records, footer


def print_metrics(metrics: PairMetrics, region_length: int) -> None:
    print(f"\n{metrics.left.name} -> {metrics.right.name}")
    print(f"  size delta: {metrics.size_delta:+d} bytes")
    print(
        f"  aligned equality: {metrics.observed_equality:.3%} "
        f"(independent baseline {metrics.independent_equality:.3%}, "
        f"lift {metrics.equality_lift:.1f}x)"
    )
    print(
        f"  best shift: {metrics.best_shift:+d} bytes "
        f"({metrics.best_shift_equality:.3%} equality)"
    )
    top_xor = ", ".join(
        f"{value:02x}:{count / region_length:.2%}" for value, count in metrics.top_xor
    )
    print(f"  top XOR deltas: {top_xor}")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="+", type=Path, help="chronologically ordered MCU update files")
    parser.add_argument("--start", type=lambda value: int(value, 0), default=0x2640, help="analysis start offset")
    parser.add_argument("--maximum-shift", type=lambda value: int(value, 0), default=0x100)
    parser.add_argument("--shift-step", type=lambda value: int(value, 0), default=8)
    parser.add_argument("--record-start", type=lambda value: int(value, 0), default=0x240)
    parser.add_argument("--record-width", type=lambda value: int(value, 0), default=8)
    parser.add_argument("--footer-size", type=lambda value: int(value, 0), default=4)
    parser.add_argument("--matching-blocks", action="store_true", help="run slower exact-substring analysis on the final pair")
    return parser


def main() -> int:
    args = build_parser().parse_args()
    if len(args.paths) < 2:
        raise SystemExit("Pass at least two chronologically ordered files.")

    print(f"MCU version transformation classifier (region starts at 0x{args.start:x})")
    sizes = [path.stat().st_size for path in args.paths]
    deltas = [right - left for left, right in zip(sizes, sizes[1:])]
    nonzero_deltas = [abs(delta) for delta in deltas if delta]
    delta_gcd = reduce(math.gcd, nonzero_deltas) if nonzero_deltas else 0
    print(f"size deltas: {deltas}")
    print(f"size-delta GCD: {delta_gcd} bytes")

    record_sets = []
    footers = []
    try:
        for path in args.paths:
            records, footer = split_records(
                path.read_bytes(), args.record_start, args.record_width, args.footer_size
            )
            record_sets.append(records)
            footers.append(footer)
        print(
            f"record layout: 0x{args.record_start:x}..EOF-{args.footer_size}, "
            f"{args.record_width}-byte units"
        )
        print(f"record counts: {[len(records) for records in record_sets]}")
        print(f"record-count deltas: {[len(right) - len(left) for left, right in zip(record_sets, record_sets[1:])]}")
        if len(set(footers)) == 1:
            print(f"common footer: {footers[0].hex()}")
        else:
            print(f"footers: {[footer.hex() for footer in footers]}")
    except ValueError as error:
        record_sets = []
        print(f"record layout: rejected ({error})")

    results = []
    for left, right in combinations(args.paths, 2):
        metrics = pair_metrics(left, right, args.start, args.maximum_shift, args.shift_step)
        common_length = min(left.stat().st_size, right.stat().st_size) - args.start
        print_metrics(metrics, common_length)
        results.append(metrics)

    if args.matching_blocks:
        left_path, right_path = args.paths[-2:]
        print(f"\nLongest exact matches: {left_path.name} -> {right_path.name}")
        for block in longest_matching_blocks(left_path.read_bytes(), right_path.read_bytes()):
            print(
                f"  left=0x{block.a:x} right=0x{block.b:x} "
                f"shift={block.b - block.a:+d} length=0x{block.size:x}"
            )
        if record_sets:
            print(f"\nLongest exact {args.record_width}-byte record runs in the final pair")
            for block in longest_matching_blocks(record_sets[-2], record_sets[-1]):
                print(
                    f"  left_record=0x{block.a:x} right_record=0x{block.b:x} "
                    f"shift={block.b - block.a:+d} records=0x{block.size:x} "
                    f"left_offset=0x{args.record_start + block.a * args.record_width:x} "
                    f"right_offset=0x{args.record_start + block.b * args.record_width:x}"
                )

    minimum_lift = min(result.equality_lift for result in results)
    maximum_shift_gain = max(
        result.best_shift_equality - result.observed_equality for result in results
    )
    print("\nEvidence verdict")
    print(f"  minimum aligned-equality lift: {minimum_lift:.1f}x")
    print(f"  maximum alignment gain: {maximum_shift_gain:.3%}")
    if minimum_lift >= 5:
        print("  strong whole-body cipher: contradicted")
    else:
        print("  strong whole-body cipher: not excluded")
    if delta_gcd and delta_gcd <= 16:
        print(f"  record granularity: consistent with {delta_gcd}-byte units")
    if maximum_shift_gain >= 0.01:
        print("  insertion/deletion structure: supported")
    print("  strongest current model: aligned structured records or independently transformed units")
    print("  remaining possibility: custom/blockwise compression or a weak repeating transform")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
