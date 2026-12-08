#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""make-package.py - signed addon packages for the OpenP2000 addon partition (p2000-addon).

research/ota-updates.md, "Implementation (offline)". Runs on the owner's Mac (or in a build
container): Python 3 standard library, OpenSSL 3 (`openssl` on PATH) for Ed25519, and
mksquashfs (4.4 or later, zstd) for `build --tree`.

  make-package.py keygen --out KEY.pem
      A new Ed25519 signing key (PEM, mode 0600) and its public key (KEY.pem.pub, 64 hex
      digits). Refuses a path inside a Git work tree: the private key stays on the owner's
      machine, never in the repository, a log or a chat.
  make-package.py pubkey --key KEY.pem
      Prints the public key (64 hex digits) for rootfs-nand/build.sh OTA_PUBKEY=.
  make-package.py build --key KEY.pem --tree DIR --version N --kernel-id ID [--min-root-version N]
                        [--build TEXT] [--allow-downgrade] [--out PKG]
      DIR holds the files as they are to appear in the root (opt/openp2000/..., usr/share/openp2000/...,
      usr/lib/openp2000/...; nothing else). Makes overlay.sqsh (zstd, no xattrs, all files root-owned,
      times 0: reproducible), manifest.json and manifest.sig, and writes PKG, a ustar archive of
      exactly those three in that order.
  make-package.py inspect PKG [--pubkey HEX]
      Prints the manifest; checks the payload's size and SHA-512 and, with --pubkey, the
      signature (openssl). The unit's own verifier is p2000-ota verify.

Manifest (signed, Ed25519 over the exact bytes of manifest.json):
  format 1, product "p2000-openmmi", class "software", kind "addon", version (integer,
  monotonic; >= the root's /etc/openp2000/ota-version), min_root_version, kernel_id and kmod_id
  (the NAND install kernel's id, /etc/p2000-kernel-id; the root must hold
  usr/lib/p2000-kmod/<id>), payload_name, payload_size, payload_sha512, files [{path, size,
  sha256, mode} or {path, link}], allow_downgrade, build, created_by.
"""
import argparse
import hashlib
import io
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile

PRODUCT = "p2000-openmmi"          # a p2000-* id: unchanged by the OpenP2000 rename (signed manifests carry it)
ALLOWED = ("opt/openp2000/", "usr/share/openp2000/", "usr/lib/openp2000/")
# p2000-addon: 160 PEBs, UBI 4 + 2 reserved -> 154 LEBs of 126976 bytes in one static volume
VOLUME_MAX = 154 * 126976
TRAILER = 64
SQUASHFS_ARGS = ["-comp", "zstd", "-Xcompression-level", "19", "-b", "65536", "-noappend", "-no-xattrs",
                 "-all-root", "-mkfs-time", "0", "-all-time", "0", "-no-progress"]


def die(msg):
    sys.exit("make-package: " + msg)


def in_git_tree(path):
    d = os.path.dirname(os.path.abspath(path))
    while True:
        if os.path.exists(os.path.join(d, ".git")):
            return d
        nd = os.path.dirname(d)
        if nd == d:
            return None
        d = nd


def openssl(*args, data=None):
    r = subprocess.run(["openssl"] + list(args), input=data, capture_output=True)
    if r.returncode:
        die("openssl %s failed: %s" % (args[0], r.stderr.decode(errors="replace").strip()))
    return r.stdout


def pubkey_hex(key):
    der = openssl("pkey", "-in", key, "-pubout", "-outform", "DER")
    # SubjectPublicKeyInfo for Ed25519: 12 bytes of header (OID 1.3.101.112) + 32 bytes of key
    if len(der) != 44 or der[:12] != bytes.fromhex("302a300506032b6570032100"):
        die("%s is not an Ed25519 key" % key)
    return der[12:].hex()


def sign(key, data):
    with tempfile.NamedTemporaryFile() as f:
        f.write(data)
        f.flush()
        sig = openssl("pkeyutl", "-sign", "-inkey", key, "-rawin", "-in", f.name)
    if len(sig) != 64:
        die("openssl returned a %d-byte signature" % len(sig))
    return sig


def verify(pub_hex, data, sig):
    der = bytes.fromhex("302a300506032b6570032100") + bytes.fromhex(pub_hex)
    with tempfile.TemporaryDirectory() as t:
        open(os.path.join(t, "pub.der"), "wb").write(der)
        open(os.path.join(t, "msg"), "wb").write(data)
        open(os.path.join(t, "sig"), "wb").write(sig)
        r = subprocess.run(["openssl", "pkeyutl", "-verify", "-pubin", "-keyform", "DER", "-inkey",
                            os.path.join(t, "pub.der"), "-rawin", "-in", os.path.join(t, "msg"),
                            "-sigfile", os.path.join(t, "sig")], capture_output=True)
    return r.returncode == 0


def allowed(rel, is_dir):
    if rel.startswith("/") or any(p in ("", ".", "..") for p in rel.split("/")):
        return False
    if any(rel.startswith(a) for a in ALLOWED):
        return True
    # parent directories of the allowed prefixes (opt, opt/openp2000, usr, usr/share, ...)
    return is_dir and any(a.startswith(rel + "/") for a in ALLOWED)


def scan_tree(tree):
    files, problems = [], []
    for dirpath, dirnames, filenames in os.walk(tree):
        dirnames.sort()
        for name in sorted(dirnames) + sorted(filenames):
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, tree).replace(os.sep, "/")
            st = os.lstat(full)
            if stat.S_ISDIR(st.st_mode):
                if not allowed(rel, True):
                    problems.append("directory %s is outside %s" % (rel, ", ".join(ALLOWED)))
                continue
            if not allowed(rel, False):
                problems.append("%s is outside %s" % (rel, ", ".join(ALLOWED)))
                continue
            if stat.S_ISLNK(st.st_mode):
                files.append({"path": rel, "link": os.readlink(full)})
            elif stat.S_ISREG(st.st_mode):
                h = hashlib.sha256()
                with open(full, "rb") as f:
                    for b in iter(lambda: f.read(1 << 20), b""):
                        h.update(b)
                files.append({"path": rel, "size": st.st_size, "sha256": h.hexdigest(),
                              "mode": "%04o" % stat.S_IMODE(st.st_mode)})
            else:
                problems.append("%s is not a regular file, directory or symbolic link" % rel)
    if problems:
        die("tree refused:\n  " + "\n  ".join(problems))
    if not files:
        die("tree has no files below %s" % ", ".join(ALLOWED))
    return sorted(files, key=lambda f: f["path"])


def squashfs_ok(data):
    if data[:4] != b"hsqs":
        return "not a squashfs"
    comp = int.from_bytes(data[20:22], "little")
    used = int.from_bytes(data[40:48], "little")
    xattr = int.from_bytes(data[56:64], "little")  # xattr_id_table_start
    if comp != 6:
        return "compressor %d, not zstd (6)" % comp
    if xattr != 0xFFFFFFFFFFFFFFFF:
        return "has extended attributes"
    if used > len(data) or len(data) - used >= 4096:
        return "uses %d of %d bytes" % (used, len(data))
    return None


def volume_bytes(payload_size, manifest_len):
    return ((payload_size + 4095) & ~4095) + manifest_len + 64 + TRAILER


def tarinfo(name, size):
    ti = tarfile.TarInfo(name)
    ti.size, ti.mode, ti.mtime, ti.uid, ti.gid, ti.uname, ti.gname = size, 0o644, 0, 0, 0, "", ""
    ti.type = tarfile.REGTYPE
    return ti


def write_package(out, manifest, sig, payload_path):
    tmp = out + ".tmp"
    with tarfile.open(tmp, "w", format=tarfile.USTAR_FORMAT) as t:
        t.addfile(tarinfo("manifest.json", len(manifest)), io.BytesIO(manifest))
        t.addfile(tarinfo("manifest.sig", 64), io.BytesIO(sig))
        with open(payload_path, "rb") as f:
            t.addfile(tarinfo("overlay.sqsh", os.path.getsize(payload_path)), f)
    os.replace(tmp, out)


def read_package(path):
    with tarfile.open(path, "r:") as t:
        names = t.getnames()
        if names != ["manifest.json", "manifest.sig", "overlay.sqsh"]:
            die("%s: entries %s, expected manifest.json, manifest.sig, overlay.sqsh" % (path, names))
        return [t.extractfile(n).read() for n in names]


def cmd_keygen(a):
    g = in_git_tree(a.out)
    if g:
        die("%s is inside the Git work tree %s: keep the signing key outside any repository" % (a.out, g))
    if os.path.exists(a.out):
        die("%s exists: not overwritten" % a.out)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), mode=0o700, exist_ok=True)
    old = os.umask(0o077)
    try:
        openssl("genpkey", "-algorithm", "ed25519", "-out", a.out)
    finally:
        os.umask(old)
    os.chmod(a.out, 0o600)
    pub = pubkey_hex(a.out)
    with open(a.out + ".pub", "w") as f:
        f.write(pub + "\n")
    print("private key: %s (0600; back it up offline, never commit or paste it)" % a.out)
    print("public key:  %s (also in %s.pub; give it to rootfs-nand/build.sh OTA_PUBKEY=)" % (pub, a.out))


def cmd_pubkey(a):
    print(pubkey_hex(a.key))


def cmd_build(a):
    if not re.fullmatch(r"[0-9a-f]{64}", a.kernel_id):
        die("--kernel-id must be 64 lowercase hex digits (the NAND install kernel's /etc/p2000-kernel-id)")
    if a.version < 1 or a.version >= 1 << 53:
        die("--version must be a positive integer below 2^53")
    if not os.path.isdir(a.tree):
        die("--tree %s is not a directory" % a.tree)
    files = scan_tree(a.tree)
    mksq = a.mksquashfs or shutil.which("mksquashfs")
    if not mksq:
        die("mksquashfs not found (give --mksquashfs, or run in the p2000-k419 build image)")
    out = a.out or "openp2000-addon-%d.p2000pkg" % a.version
    with tempfile.TemporaryDirectory() as t:
        sq = os.path.join(t, "overlay.sqsh")
        r = subprocess.run([mksq, a.tree, sq] + SQUASHFS_ARGS, capture_output=True)
        if r.returncode:
            die("mksquashfs failed: %s" % r.stderr.decode(errors="replace").strip())
        data = open(sq, "rb").read()
        bad = squashfs_ok(data)
        if bad:
            die("overlay.sqsh: %s" % bad)
        manifest = {
            "format": 1, "product": PRODUCT, "class": "software", "kind": "addon",
            "version": a.version, "min_root_version": a.min_root_version,
            "kernel_id": a.kernel_id, "kmod_id": a.kernel_id,
            "payload_name": "overlay.sqsh", "payload_size": len(data),
            "payload_sha512": hashlib.sha512(data).hexdigest(),
            "files": files, "allow_downgrade": bool(a.allow_downgrade),
            "build": a.build or "", "created_by": "kernel-boot/k612/ota/make-package.py",
        }
        mbytes = (json.dumps(manifest, indent=1, sort_keys=True) + "\n").encode()
        if len(mbytes) > 65536:
            die("manifest is %d bytes (limit 65536): too many files" % len(mbytes))
        vb = volume_bytes(len(data), len(mbytes))
        if vb > VOLUME_MAX:
            die("the addon volume would need %d bytes; p2000-addon holds %d (154 LEBs)" % (vb, VOLUME_MAX))
        sig = sign(a.key, mbytes)
        if not verify(pubkey_hex(a.key), mbytes, sig):
            die("the signature just made does not verify")
        write_package(out, mbytes, sig, sq)
    print("package %s: version %d, %d files, overlay.sqsh %d bytes (volume %d of %d bytes), sha256 %s"
          % (out, a.version, len(files), len(data), vb, VOLUME_MAX, hashlib.sha256(open(out, "rb").read()).hexdigest()))


def cmd_inspect(a):
    m, sig, payload = read_package(a.package)
    j = json.loads(m)
    print(json.dumps({k: v for k, v in j.items() if k != "files"}, indent=1, sort_keys=True))
    print("files: %d" % len(j.get("files", [])))
    ok = len(payload) == j.get("payload_size") and hashlib.sha512(payload).hexdigest() == j.get("payload_sha512")
    print("payload size and SHA-512: %s" % ("ok" if ok else "MISMATCH"))
    print("squashfs: %s" % (squashfs_ok(payload) or "ok"))
    if a.pubkey:
        print("signature: %s" % ("ok" if verify(a.pubkey, m, sig) else "BAD"))
    sys.exit(0 if ok else 1)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("keygen")
    p.add_argument("--out", required=True)
    p = sub.add_parser("pubkey")
    p.add_argument("--key", required=True)
    p = sub.add_parser("build")
    p.add_argument("--key", required=True)
    p.add_argument("--tree", required=True)
    p.add_argument("--version", type=int, required=True)
    p.add_argument("--kernel-id", required=True)
    p.add_argument("--min-root-version", type=int, default=0)
    p.add_argument("--build")
    p.add_argument("--allow-downgrade", action="store_true")
    p.add_argument("--mksquashfs")
    p.add_argument("--out")
    p = sub.add_parser("inspect")
    p.add_argument("package")
    p.add_argument("--pubkey")
    a = ap.parse_args()
    {"keygen": cmd_keygen, "pubkey": cmd_pubkey, "build": cmd_build, "inspect": cmd_inspect}[a.cmd](a)


if __name__ == "__main__":
    main()
