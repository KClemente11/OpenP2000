#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Create a private, checkout-local SSH client identity or import a public key."""
import argparse
import base64
import hashlib
import os
from pathlib import Path
import stat
import struct
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[1]


def read_authorized_key(path):
    try:
        raw = Path(path).read_bytes()
    except FileNotFoundError as exc:
        raise ValueError("public SSH key is missing; run python3 ssh/setup.py or pass an "
                         "Ed25519 public key") from exc
    if len(raw) > 16384 or b"PRIVATE KEY" in raw:
        raise ValueError("expected one public Ed25519 key, never a private key")
    lines = [line for line in raw.splitlines() if line.strip()]
    if len(lines) != 1:
        raise ValueError("expected exactly one public key")
    parts = lines[0].split()
    if len(parts) < 2 or parts[0] != b"ssh-ed25519":
        raise ValueError("expected an ssh-ed25519 public key without options")
    try:
        blob = base64.b64decode(parts[1], validate=True)
    except ValueError as exc:
        raise ValueError("invalid public-key encoding") from exc
    if len(blob) != 51 or blob[:19] != struct.pack(">I", 11) + b"ssh-ed25519" + struct.pack(">I", 32):
        raise ValueError("invalid Ed25519 public-key structure")
    return b"ssh-ed25519 " + base64.b64encode(blob) + b"\n"


def ordinary_file(path, *, private=False):
    metadata = path.lstat()
    if (not stat.S_ISREG(metadata.st_mode) or metadata.st_nlink != 1
            or metadata.st_uid != os.getuid() or stat.S_IMODE(metadata.st_mode) & 0o022):
        raise ValueError("expected an ordinary, owned file not writable by others")
    if private and stat.S_IMODE(metadata.st_mode) != 0o600:
        raise ValueError("private key must have mode 0600")
    return metadata


def managed_directory(path, *, private=False, create=False):
    try:
        metadata = path.lstat()
    except FileNotFoundError:
        if not create:
            return
        path.mkdir(mode=0o700 if private else 0o755)
        metadata = path.lstat()
    if (not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != os.getuid()
            or stat.S_IMODE(metadata.st_mode) & 0o022):
        raise ValueError("managed directories must be ordinary, owned and not writable by others")
    if private and stat.S_IMODE(metadata.st_mode) != 0o700:
        raise ValueError("local private directories must have mode 0700")


def public_key(path):
    ordinary_file(path)
    return read_authorized_key(path)


def derive_public(path, keygen):
    # ssh-keygen reads an optional passphrase directly from the terminal.
    # Only its public-key output is captured; no secret is passed as an argument.
    result = subprocess.run([keygen, "-y", "-f", str(path)], check=True,
                            stdout=subprocess.PIPE)
    with tempfile.TemporaryDirectory(prefix="p2000-public-") as temporary:
        candidate = Path(temporary) / "key.pub"
        candidate.write_bytes(result.stdout)
        candidate.chmod(0o600)
        return public_key(candidate)


def atomic_authorized_key(path, key):
    descriptor, temporary = tempfile.mkstemp(prefix=".authorized-", dir=path.parent)
    temporary = Path(temporary)
    try:
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(key)
            stream.flush()
            os.fsync(stream.fileno())
        # Destination was checked before writing; replacement is only authorized
        # by setup() after comparing the current public identity.
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def setup(repo=REPO, *, public_key_file=None, no_passphrase=False,
          replace_authorized_key=False, keygen="ssh-keygen"):
    repo = Path(repo).absolute()
    private_dir = repo / ".local/ssh"
    private = private_dir / "id_ed25519"
    public = private_dir / "id_ed25519.pub"
    authorized = repo / "ssh/config/authorized_keys"
    managed_directory(repo)
    for path in (repo / "ssh", repo / "ssh/config"):
        managed_directory(path)
    current = public_key(authorized) if authorized.exists() or authorized.is_symlink() else None

    # Validate imported input before creating directories or replacing any files.
    if public_key_file is not None:
        if no_passphrase:
            raise ValueError("--no-passphrase applies only to key generation")
        key = public_key(Path(public_key_file))
        generated = False
    else:
        for path in (repo / ".local", private_dir):
            managed_directory(path, private=True)
        exists = [path.exists() or path.is_symlink() for path in (private, public)]
        if any(exists) and not all(exists):
            raise ValueError("incomplete local keypair; refusing to overwrite it")
        if all(exists):
            ordinary_file(private, private=True)
            key = public_key(public)
            if derive_public(private, keygen) != key:
                raise ValueError("local private and public key do not match")
            generated = False
        else:
            if current is not None and not replace_authorized_key:
                raise ValueError("authorized key already exists; use --replace-authorized-key to change it")
            for path in (repo / ".local", private_dir):
                managed_directory(path, private=True, create=True)
            with tempfile.TemporaryDirectory(prefix=".generate-", dir=private_dir) as temporary:
                candidate = Path(temporary) / "id_ed25519"
                arguments = [keygen, "-q", "-t", "ed25519", "-C", "p2000-operator", "-f", str(candidate)]
                if no_passphrase:
                    arguments.extend(["-N", ""])
                # Inherit the terminal: the default prompts for a passphrase.
                subprocess.run(arguments, check=True)
                ordinary_file(candidate, private=True)
                candidate_public = candidate.with_suffix(".pub")
                key = public_key(candidate_public)
                candidate_public.chmod(0o600)
                # link() refuses any existing destination, including a race.
                os.link(candidate, private)
                try:
                    os.link(candidate_public, public)
                except BaseException:
                    private.unlink()
                    raise
            generated = True

    if current is not None and current != key and not replace_authorized_key:
        raise ValueError("authorized key differs; use --replace-authorized-key to change it")
    for path in (repo / "ssh", repo / "ssh/config"):
        managed_directory(path, create=True)
    if current != key:
        atomic_authorized_key(authorized, key)
    else:
        authorized.chmod(0o600)
    blob = base64.b64decode(key.split()[1])
    fingerprint = "SHA256:" + base64.b64encode(hashlib.sha256(blob).digest()).decode().rstrip("=")
    return {"generated": generated, "fingerprint": fingerprint,
            "authorized_key": "ssh/config/authorized_keys",
            "private_key": None if public_key_file is not None else ".local/ssh/id_ed25519"}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--public-key", type=Path, help="import one existing Ed25519 public key")
    parser.add_argument("--no-passphrase", action="store_true", help="explicit bench/automation opt-in")
    parser.add_argument("--replace-authorized-key", action="store_true", help="replace a different local authorized key")
    args = parser.parse_args(argv)
    try:
        result = setup(public_key_file=args.public_key, no_passphrase=args.no_passphrase,
                       replace_authorized_key=args.replace_authorized_key)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, "SSH setup failed: " + (str(error) if isinstance(error, ValueError) else "key or filesystem operation failed") + "\n")
    print("Authorized operator key: " + result["fingerprint"])
    print("Public configuration: " + result["authorized_key"])
    if result["private_key"]:
        print("Private client identity: " + result["private_key"] + " (keep private)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
