# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
import base64
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from ssh import setup as module


def key(value=1):
    blob = struct.pack(">I", 11) + b"ssh-ed25519" + struct.pack(">I", 32) + bytes([value]) * 32
    return b"ssh-ed25519 " + base64.b64encode(blob) + b"\n"


class SetupTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.repo = Path(self.temporary.name) / "repo"
        self.repo.mkdir()
        self.source = Path(self.temporary.name) / "input.pub"
        self.source.write_bytes(key())

    def fake_keygen(self, arguments, **kwargs):
        self.arguments = arguments
        self.kwargs = kwargs
        target = Path(arguments[arguments.index("-f") + 1])
        if "-y" in arguments:
            return subprocess.CompletedProcess(arguments, 0, stdout=key())
        target.write_bytes(b"test private placeholder")
        target.chmod(0o600)
        target.with_suffix(".pub").write_bytes(key())
        return subprocess.CompletedProcess(arguments, 0)

    def authorized(self):
        return self.repo / "ssh/config/authorized_keys"

    def test_import_does_not_create_private_identity(self):
        result = module.setup(self.repo, public_key_file=self.source)
        self.assertEqual(self.authorized().read_bytes(), key())
        self.assertEqual(self.authorized().stat().st_mode & 0o777, 0o600)
        self.assertFalse((self.repo / ".local").exists())
        self.assertIsNone(result["private_key"])
        self.assertTrue(result["fingerprint"].startswith("SHA256:"))

    def test_import_is_idempotent_and_canonical(self):
        self.source.write_bytes(key().rstrip() + b" user-comment\n")
        module.setup(self.repo, public_key_file=self.source)
        before = self.authorized().stat().st_ino
        module.setup(self.repo, public_key_file=self.source)
        self.assertEqual(self.authorized().read_bytes(), key())
        self.assertEqual(before, self.authorized().stat().st_ino)

    def test_malformed_and_private_imports_make_no_changes(self):
        for raw in (b"-----BEGIN OPENSSH PRIVATE KEY-----\n", b"ssh-ed25519 !!!\n", key() + key()):
            self.source.write_bytes(raw)
            with self.assertRaises(ValueError):
                module.setup(self.repo, public_key_file=self.source)
            self.assertEqual(list(self.repo.iterdir()), [])

    def test_import_refuses_symlink(self):
        alias = self.source.with_name("alias.pub")
        alias.symlink_to(self.source)
        with self.assertRaises(ValueError):
            module.setup(self.repo, public_key_file=alias)
        self.assertEqual(list(self.repo.iterdir()), [])

    def test_changed_authorized_requires_explicit_replace(self):
        module.setup(self.repo, public_key_file=self.source)
        self.source.write_bytes(key(2))
        with self.assertRaises(ValueError):
            module.setup(self.repo, public_key_file=self.source)
        self.assertEqual(self.authorized().read_bytes(), key())
        module.setup(self.repo, public_key_file=self.source, replace_authorized_key=True)
        self.assertEqual(self.authorized().read_bytes(), key(2))

    def test_generation_inherits_passphrase_terminal_by_default(self):
        with patch.object(module.subprocess, "run", side_effect=self.fake_keygen):
            result = module.setup(self.repo)
        self.assertNotIn("-N", self.arguments)
        self.assertEqual(self.kwargs, {"check": True})
        self.assertTrue(result["generated"])
        for name in (".local", ".local/ssh"):
            self.assertEqual((self.repo / name).stat().st_mode & 0o777, 0o700)
        for name in (".local/ssh/id_ed25519", ".local/ssh/id_ed25519.pub"):
            self.assertEqual((self.repo / name).stat().st_mode & 0o777, 0o600)

    def test_unencrypted_generation_requires_explicit_option(self):
        with patch.object(module.subprocess, "run", side_effect=self.fake_keygen):
            module.setup(self.repo, no_passphrase=True)
        self.assertEqual(self.arguments[-2:], ["-N", ""])

    def test_existing_complete_keypair_reused_without_overwrite(self):
        with patch.object(module.subprocess, "run", side_effect=self.fake_keygen):
            module.setup(self.repo, no_passphrase=True)
            private = self.repo / ".local/ssh/id_ed25519"
            before = private.read_bytes(), private.stat().st_ino
            result = module.setup(self.repo)
        self.assertFalse(result["generated"])
        self.assertEqual((private.read_bytes(), private.stat().st_ino), before)
        self.assertIn("-y", self.arguments)
        self.assertEqual(self.kwargs, {"check": True, "stdout": subprocess.PIPE})

    def test_incomplete_keypair_is_not_overwritten(self):
        directory = self.repo / ".local/ssh"
        directory.mkdir(parents=True, mode=0o700)
        directory.parent.chmod(0o700)
        private = directory / "id_ed25519"
        private.write_bytes(b"keep")
        private.chmod(0o600)
        with self.assertRaises(ValueError):
            module.setup(self.repo)
        self.assertEqual(private.read_bytes(), b"keep")

    def test_unsafe_and_symlinked_directories_refused(self):
        directory = self.repo / ".local"
        directory.mkdir(mode=0o755)
        with self.assertRaises(ValueError):
            module.setup(self.repo)
        directory.rmdir()
        directory.symlink_to(self.source.parent, target_is_directory=True)
        with self.assertRaises(ValueError):
            module.setup(self.repo)

    def test_existing_authorized_symlink_refused(self):
        self.authorized().parent.mkdir(parents=True)
        self.authorized().symlink_to(self.source)
        with self.assertRaises(ValueError):
            module.setup(self.repo, public_key_file=self.source, replace_authorized_key=True)
        self.assertEqual(self.source.read_bytes(), key())

    def test_import_refuses_writable_public_source(self):
        self.source.chmod(0o666)
        with self.assertRaises(ValueError):
            module.setup(self.repo, public_key_file=self.source)
        self.assertEqual(list(self.repo.iterdir()), [])

    def test_import_rejects_no_passphrase_option(self):
        with self.assertRaises(ValueError):
            module.setup(self.repo, public_key_file=self.source, no_passphrase=True)
        self.assertEqual(list(self.repo.iterdir()), [])

    def test_failed_generator_does_not_publish_partial_pair(self):
        with patch.object(module.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "ssh-keygen")):
            with self.assertRaises(subprocess.CalledProcessError):
                module.setup(self.repo)
        self.assertEqual(list((self.repo / ".local/ssh").iterdir()), [])
        self.assertFalse(self.authorized().exists())

    def test_generation_refuses_existing_authorized_before_writes(self):
        module.setup(self.repo, public_key_file=self.source)
        with patch.object(module.subprocess, "run") as run:
            with self.assertRaises(ValueError):
                module.setup(self.repo)
        run.assert_not_called()
        self.assertFalse((self.repo / ".local").exists())

    @unittest.skipUnless(shutil.which("ssh-keygen"), "ssh-keygen not installed")
    def test_real_temporary_key_generation_and_pair_reuse(self):
        result = module.setup(self.repo, no_passphrase=True)
        again = module.setup(self.repo)
        self.assertEqual(result["fingerprint"], again["fingerprint"])
        private = self.repo / ".local/ssh/id_ed25519"
        public = subprocess.run(["ssh-keygen", "-y", "-f", str(private)], check=True, capture_output=True).stdout
        self.assertEqual(public.split()[:2], self.authorized().read_bytes().split()[:2])
        self.assertEqual(result["private_key"], ".local/ssh/id_ed25519")

    @unittest.skipUnless(shutil.which("ssh-keygen"), "ssh-keygen not installed")
    def test_real_keypair_reused_under_group_writable_umask(self):
        result = module.setup(self.repo, no_passphrase=True)
        previous = os.umask(0o002)
        try:
            again = module.setup(self.repo)
        finally:
            os.umask(previous)
        self.assertFalse(again["generated"])
        self.assertEqual(result["fingerprint"], again["fingerprint"])


if __name__ == "__main__":
    unittest.main()
