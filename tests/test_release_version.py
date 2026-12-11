# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""release/bump-version.py and release/changelog-section.py on a scratch tree."""
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent

LOG = """# Changelog

## Unreleased

- New thing.

## 0.3.0 (2026-12-12)

First.
"""


class BumpVersion(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        (self.tmp / "release").mkdir()
        for name in ("bump-version.py", "changelog-section.py"):
            shutil.copy(ROOT / "release" / name, self.tmp / "release" / name)
        (self.tmp / "VERSION").write_text("0.3.0\n")
        (self.tmp / "CHANGELOG.md").write_text(LOG)

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def run_script(self, name, *args):
        return subprocess.run([sys.executable, "-I", str(self.tmp / "release" / name), *args],
                              capture_output=True, text=True)

    def test_patch_bump_moves_unreleased(self):
        r = self.run_script("bump-version.py", "patch", "--date=2026-12-13")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((self.tmp / "VERSION").read_text(), "0.3.1\n")
        log = (self.tmp / "CHANGELOG.md").read_text()
        self.assertIn("## Unreleased\n\nNothing yet.\n\n## 0.3.1 (2026-12-13)\n\n- New thing.\n\n## 0.3.0", log)
        notes = self.run_script("changelog-section.py", "0.3.1")
        self.assertEqual(notes.stdout.strip(), "- New thing.")

    def test_minor_and_major(self):
        self.assertEqual(self.run_script("bump-version.py", "minor").returncode, 0)
        self.assertEqual((self.tmp / "VERSION").read_text(), "0.4.0\n")

    def test_refuses_empty_unreleased(self):
        self.assertEqual(self.run_script("bump-version.py", "patch").returncode, 0)
        r = self.run_script("bump-version.py", "patch")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("empty", r.stderr)
        self.assertEqual((self.tmp / "VERSION").read_text(), "0.3.1\n")

    def test_refuses_lower_version(self):
        r = self.run_script("bump-version.py", "0.2.9")
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual((self.tmp / "VERSION").read_text(), "0.3.0\n")

    def test_repository_version_has_a_changelog_section(self):
        version = (ROOT / "VERSION").read_text().strip()
        r = subprocess.run([sys.executable, "-I", str(ROOT / "release" / "changelog-section.py"), version],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(r.stdout.strip())


if __name__ == "__main__":
    unittest.main()
