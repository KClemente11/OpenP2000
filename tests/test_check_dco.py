# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""scripts/check_dco.py on a scratch Git repository."""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "check_dco.py"


class CheckDco(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
                        GIT_AUTHOR_NAME="Ann Author", GIT_AUTHOR_EMAIL="ann@example.org",
                        GIT_COMMITTER_NAME="Ann Author", GIT_COMMITTER_EMAIL="ann@example.org")
        self.git("init", "-q", "-b", "main")
        self.commit("base")
        self.base = self.git("rev-parse", "HEAD").strip()

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def git(self, *args, env=None):
        return subprocess.run(["git", *args], cwd=self.tmp, env=env or self.env,
                              check=True, capture_output=True, text=True).stdout

    def commit(self, message, env=None):
        self.git("commit", "-q", "--allow-empty", "-m", message, env=env)

    def check(self):
        return subprocess.run([sys.executable, str(SCRIPT), self.base, "HEAD"], cwd=self.tmp,
                              env=self.env, capture_output=True, text=True)

    def test_signed_off_commits_pass(self):
        self.commit("one\n\nSigned-off-by: Ann Author <ann@example.org>")
        self.commit("two\n\nSigned-off-by: Ann Author <ANN@example.org>")
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("All 2 commits", result.stdout)

    def test_missing_signoff_fails(self):
        self.commit("signed\n\nSigned-off-by: Ann Author <ann@example.org>")
        self.commit("unsigned change")
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("unsigned change: no Signed-off-by line", result.stdout)
        self.assertNotIn("signed:", result.stdout)

    def test_signoff_by_someone_else_fails(self):
        self.commit("other\n\nSigned-off-by: Bob Other <bob@example.org>")
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("with the author's email", result.stdout)

    def test_signoff_in_body_text_is_not_a_trailer(self):
        self.commit("quote\n\nSigned-off-by: Ann Author <ann@example.org> was missing here.\n\nMore text.")
        self.assertEqual(self.check().returncode, 1)

    def test_merge_commits_are_skipped(self):
        self.git("checkout", "-q", "-b", "side")
        self.commit("side\n\nSigned-off-by: Ann Author <ann@example.org>")
        self.git("checkout", "-q", "main")
        self.commit("main\n\nSigned-off-by: Ann Author <ann@example.org>")
        self.git("merge", "-q", "--no-ff", "--no-edit", "side")
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("All 2 commits", result.stdout)

    def test_empty_range_passes(self):
        self.assertEqual(self.check().returncode, 0)


if __name__ == "__main__":
    unittest.main()
