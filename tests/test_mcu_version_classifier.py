# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
import importlib.util
import sys
import unittest
from pathlib import Path


MODULE_PATH = Path(__file__).parents[1] / "scripts" / "mcu_version_classifier.py"
SPEC = importlib.util.spec_from_file_location("mcu_version_classifier", MODULE_PATH)
MODULE = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
sys.modules[SPEC.name] = MODULE
SPEC.loader.exec_module(MODULE)


class VersionClassifierTests(unittest.TestCase):
    def test_uniform_independent_equality(self):
        values = bytes(range(256)) * 4
        self.assertAlmostEqual(MODULE.independent_equality(values, values), 1 / 256)

    def test_shift_detects_inserted_record(self):
        prefix = bytes(range(64))
        suffix = bytes(range(64, 192))
        left = prefix + suffix
        right = prefix + (b"inserted" * 16) + suffix
        shift, score = MODULE.best_shift(left[64:], right[64:], maximum=128, step=8)
        self.assertEqual(shift, 128)
        self.assertEqual(score, 1.0)

    def test_longest_match_reports_displacement(self):
        left = b"header" + b"A" * 96 + b"tail-data" * 20
        right = b"header" + b"B" * 128 + b"A" * 96 + b"tail-data" * 20
        match = MODULE.longest_matching_blocks(left, right, limit=1)[0]
        self.assertEqual(match.b - match.a, 128)
        self.assertGreaterEqual(match.size, 96)

    def test_split_records_preserves_footer(self):
        records, footer = MODULE.split_records(b"HEAD" + b"12345678abcdefgh" + b"TAIL", 4, 8, 4)
        self.assertEqual(records, [b"12345678", b"abcdefgh"])
        self.assertEqual(footer, b"TAIL")


if __name__ == "__main__":
    unittest.main()
