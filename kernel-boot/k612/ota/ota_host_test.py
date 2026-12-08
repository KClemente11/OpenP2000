#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""ota_host_test.py - host tests of the addon package format (run by ota-host-test.sh).

    ota_host_test.py P2000_OTA_HOST_BINARY MAKE_PACKAGE_PY WORKDIR

Throwaway Ed25519 keys made here in WORKDIR (a scratch directory, deleted afterwards);
never a real signing key. Checks make-package.py's refusals and p2000-ota verify (the
unit's verifier, built for the host from the same source) on a good package and on
every kind of bad one. Prints "ok ..." / "FAIL ..." and a summary; exit 1 on a failure.
"""
import hashlib
import importlib.machinery
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tarfile

OTA, MKPKG, W = sys.argv[1:4]
spec = importlib.util.spec_from_loader("mkpkg", importlib.machinery.SourceFileLoader("mkpkg", MKPKG))
mk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mk)

KID = hashlib.sha256(b"test kernel").hexdigest()
OTHER_KID = hashlib.sha256(b"another kernel").hexdigest()
fails = oks = 0


def check(cond, what):
    global fails, oks
    print(("ok   " if cond else "FAIL ") + what)
    if cond:
        oks += 1
    else:
        fails += 1


def run(*args, env=None):
    e = dict(os.environ, P2000_OTA_KERNEL_ID=os.path.join(W, "kernel-id"))
    if env:
        e.update(env)
    r = subprocess.run(list(args), capture_output=True, text=True, env=e)
    return r.returncode, r.stdout + r.stderr


def ota(*args, root=None):
    return run(OTA, "--root", root or os.path.join(W, "root"), *args)


def mkroot(name, version=100, pub=None, kmod=KID):
    r = os.path.join(W, name)
    shutil.rmtree(r, ignore_errors=True)
    os.makedirs(os.path.join(r, "etc/openp2000"))
    if pub:
        open(os.path.join(r, "etc/openp2000/ota-pubkey.ed25519"), "w").write(pub + "\n")
    if version is not None:
        open(os.path.join(r, "etc/openp2000/ota-version"), "w").write("%d\n" % version)
    if kmod:
        d = os.path.join(r, "usr/lib/p2000-kmod", kmod)
        os.makedirs(d)
        open(os.path.join(d, "p2000-kernel-id"), "w").write(kmod + "\n")
    return r


def build(out, version=100, tree=None, key=None, kid=KID, extra=()):
    return run(sys.executable, "-I", MKPKG, "build", "--key", key or KEY, "--tree", tree or TREE,
               "--version", str(version), "--kernel-id", kid, "--build", "test", "--out", out, *extra)


def repack(src, out, manifest=None, sig=None, payload=None, entries=None, key=None):
    """a package made by hand: optionally changed parts, re-signed with key if given"""
    m, s, p = mk.read_package(src)
    m = manifest if manifest is not None else m
    p = payload if payload is not None else p
    if key:
        s = mk.sign(key, m)
    s = sig if sig is not None else s
    parts = entries or [("manifest.json", m), ("manifest.sig", s), ("overlay.sqsh", p)]
    with tarfile.open(out, "w", format=tarfile.USTAR_FORMAT) as t:
        for n, d in parts:
            t.addfile(mk.tarinfo(n, len(d)), io.BytesIO(d))
    return out


def resign_manifest(src, out, change, payload=None):
    m, s, p = mk.read_package(src)
    j = json.loads(m)
    change(j)
    mb = (json.dumps(j, indent=1, sort_keys=True) + "\n").encode()
    return repack(src, out, manifest=mb, payload=payload, key=KEY)


def refused(pkg, reason, root=None):
    rc, out = ota("verify", pkg, root=root)
    check(rc == 4 and reason in out, "refused (exit 4, '%s'): %s" % (reason, out.strip().splitlines()[-1] if out.strip() else "-"))


os.makedirs(W, exist_ok=True)
open(os.path.join(W, "kernel-id"), "w").write(KID + "\n")
KEY = os.path.join(W, "test-key.pem")
KEY2 = os.path.join(W, "other-key.pem")
for k in (KEY, KEY2):
    subprocess.run(["openssl", "genpkey", "-algorithm", "ed25519", "-out", k], check=True, capture_output=True)
PUB = mk.pubkey_hex(KEY)
mkroot("root", 100, PUB)
TREE = os.path.join(W, "tree")
os.makedirs(os.path.join(TREE, "opt/openp2000"))
os.makedirs(os.path.join(TREE, "usr/share/openp2000/icons"))
open(os.path.join(TREE, "opt/openp2000/openp2000-ui"), "wb").write(os.urandom(1 << 20))
os.chmod(os.path.join(TREE, "opt/openp2000/openp2000-ui"), 0o755)
open(os.path.join(TREE, "usr/share/openp2000/icons/a.png"), "wb").write(b"png" * 100)
os.symlink("openp2000-ui", os.path.join(TREE, "opt/openp2000/ui"))

rc, out = run(OTA, "selftest")
check(rc == 0 and "ok" in out, "Ed25519 RFC 8032 vectors (Monocypher)")

# ---- good ------------------------------------------------------------------------
GOOD = os.path.join(W, "good.p2000pkg")
rc, out = build(GOOD, version=101)
check(rc == 0, "make-package build: %s" % out.strip().splitlines()[-1])
rc, out = ota("verify", GOOD)
check(rc == 0 and "package ok: version 101" in out, "p2000-ota verify accepts the good package (signature made by OpenSSL)")
rc, out = run(sys.executable, "-I", MKPKG, "inspect", GOOD, "--pubkey", PUB)
check(rc == 0 and "signature: ok" in out and "payload size and SHA-512: ok" in out, "make-package inspect: signature and payload ok")
names = tarfile.open(GOOD).getnames()
check(names == ["manifest.json", "manifest.sig", "overlay.sqsh"], "package entries in order: %s" % names)
m, s, p = mk.read_package(GOOD)
j = json.loads(m)
check(j["payload_size"] == len(p) and j["kernel_id"] == KID and j["kmod_id"] == KID and len(j["files"]) == 3,
      "manifest: payload size, kernel and kmod id, 3 files (2 regular, 1 symlink)")
GOOD2 = os.path.join(W, "good2.p2000pkg")
build(GOOD2, version=101)
check(open(GOOD, "rb").read() == open(GOOD2, "rb").read(), "the same tree and version give a byte-identical package (reproducible)")
EQ = os.path.join(W, "equal-root.p2000pkg")
build(EQ, version=100)
rc, out = ota("verify", EQ)
check(rc == 0, "version equal to the root's (100) is accepted")

# ---- signature ---------------------------------------------------------------------
BADKEY = os.path.join(W, "badkey.p2000pkg")
build(BADKEY, version=101, key=KEY2)
refused(BADKEY, "bad signature")
mb = bytearray(m)
mb[mb.index(b'"build": "test"') + 10] = ord("T")
refused(repack(GOOD, os.path.join(W, "tampered-manifest.p2000pkg"), manifest=bytes(mb)), "bad signature")
sb = bytearray(s)
sb[5] ^= 1
refused(repack(GOOD, os.path.join(W, "tampered-sig.p2000pkg"), sig=bytes(sb)), "bad signature")
refused(repack(GOOD, os.path.join(W, "short-sig.p2000pkg"), sig=s[:63]), "manifest.sig is 63 bytes")
NOKEY = mkroot("root-nokey", 100, None)
refused(GOOD, "no public key", root=NOKEY)

# ---- payload -------------------------------------------------------------------------
pb = bytearray(p)
pb[len(pb) // 2] ^= 0x40
refused(repack(GOOD, os.path.join(W, "tampered-payload.p2000pkg"), payload=bytes(pb)), "does not have the SHA-512")
refused(repack(GOOD, os.path.join(W, "short-payload.p2000pkg"), payload=p[:-4096]), "overlay.sqsh is")
data = open(GOOD, "rb").read()
for cut, what in ((len(data) // 2, "inside overlay.sqsh"), (700, "inside the manifest"), (100, "inside the first header")):
    t = os.path.join(W, "trunc-%d.p2000pkg" % cut)
    open(t, "wb").write(data[:cut])
    refused(t, "truncated" if cut > 512 else "package truncated")
t = os.path.join(W, "trailing.p2000pkg")
open(t, "wb").write(data + b"x" * 100)
refused(t, "trailing bytes")
refused(repack(GOOD, os.path.join(W, "extra-entry.p2000pkg"),
               entries=[("manifest.json", m), ("manifest.sig", s), ("overlay.sqsh", p), ("evil.sh", b"#!/bin/sh\n")]),
        "more entries")
refused(repack(GOOD, os.path.join(W, "wrong-order.p2000pkg"),
               entries=[("manifest.sig", s), ("manifest.json", m), ("overlay.sqsh", p)]), "expected the regular file manifest.json")
# a gzip squashfs, and one whose super block names an xattr table (signed correctly: the unit
# still refuses both; the xattr case patches the super block field, which is all the check reads)
sq = os.path.join(W, "alt-gzip.sqsh")
subprocess.run(["mksquashfs", TREE, sq, "-noappend", "-no-progress", "-all-root", "-no-xattrs", "-comp", "gzip"],
               check=True, capture_output=True)
alt = open(sq, "rb").read()
xat = bytearray(p)
xat[56:64] = (len(p) - 64).to_bytes(8, "little")
for name, payload, what in (("gzip", alt, "not zstd"), ("xattr", bytes(xat), "extended attributes")):
    pk = resign_manifest(GOOD, os.path.join(W, "alt-%s.p2000pkg" % name),
                         lambda j, a=payload: j.update(payload_size=len(a), payload_sha512=hashlib.sha512(a).hexdigest()),
                         payload=payload)
    refused(pk, what)

# ---- compatibility -----------------------------------------------------------------------
OLD = os.path.join(W, "downgrade.p2000pkg")
build(OLD, version=99)
refused(OLD, "older than the root's 100")
refused(resign_manifest(GOOD, os.path.join(W, "minroot.p2000pkg"), lambda j: j.update(min_root_version=101)),
        "needs a root of version 101")
WK = os.path.join(W, "wrong-kernel.p2000pkg")
build(WK, version=101, kid=OTHER_KID)
refused(WK, "built for kernel")
refused(resign_manifest(GOOD, os.path.join(W, "kmod-differs.p2000pkg"), lambda j: j.update(kmod_id=OTHER_KID)),
        "kmod_id differs")
NOKMOD = mkroot("root-nokmod", 100, PUB, kmod=OTHER_KID)
refused(GOOD, "no module tree", root=NOKMOD)
BADVER = mkroot("root-badver", None, PUB)
open(os.path.join(BADVER, "etc/openp2000/ota-version"), "w").write("12x\n")
refused(GOOD, "is not an integer", root=BADVER)
NOVER = mkroot("root-nover", None, PUB)
rc, out = ota("verify", OLD, root=NOVER)
check(rc == 0, "root without ota-version counts as version 0 (version 99 accepted)")
refused(resign_manifest(GOOD, os.path.join(W, "product.p2000pkg"), lambda j: j.update(product="other")), "product is not")
refused(resign_manifest(GOOD, os.path.join(W, "class.p2000pkg"), lambda j: j.update({"class": "kernel"})), "class is not software")
refused(resign_manifest(GOOD, os.path.join(W, "format.p2000pkg"), lambda j: j.update(format=2)), "format is not 1")

# ---- size ------------------------------------------------------------------------------
BIG = os.path.join(W, "bigtree")
os.makedirs(os.path.join(BIG, "opt/openp2000"))
open(os.path.join(BIG, "opt/openp2000/blob"), "wb").write(os.urandom(20 * 1000 * 1000))
rc, out = build(os.path.join(W, "big.p2000pkg"), version=101, tree=BIG)
check(rc != 0 and "p2000-addon holds" in out, "make-package refuses an overlay over 154 LEBs: %s" % out.strip().splitlines()[-1])
refused(resign_manifest(GOOD, os.path.join(W, "oversize.p2000pkg"), lambda j: j.update(payload_size=154 * 126976 + 1)),
        "payload_size out of range")

# ---- paths and manifest syntax ---------------------------------------------------------------
EV = os.path.join(W, "eviltree")
shutil.copytree(TREE, EV, symlinks=True)
os.makedirs(os.path.join(EV, "etc/openp2000"))
open(os.path.join(EV, "etc/openp2000/ota-pubkey.ed25519"), "w").write("00" * 32)
rc, out = build(os.path.join(W, "evil.p2000pkg"), version=101, tree=EV)
check(rc != 0 and "etc/openp2000" in out, "make-package refuses a file outside the allowed prefixes (etc/openp2000/ota-pubkey...)")
FT = os.path.join(W, "fifotree")
shutil.copytree(TREE, FT, symlinks=True)
os.mkfifo(os.path.join(FT, "opt/openp2000/pipe"))
rc, out = build(os.path.join(W, "fifo.p2000pkg"), version=101, tree=FT)
check(rc != 0 and "not a regular file" in out, "make-package refuses a FIFO (no device nodes or whiteouts)")
for path in ("etc/shadow", "opt/openp2000/../../etc/shadow", "usr/lib/p2000-kmod/x", "opt/openp2000"):
    refused(resign_manifest(GOOD, os.path.join(W, "path.p2000pkg"),
                            lambda j, q=path: j["files"].append({"path": q, "size": 1, "sha256": "00" * 32})),
            "outside opt/openp2000/")
dup = m.replace(b'"version": 101', b'"version": 101, "version": 999')
refused(repack(GOOD, os.path.join(W, "dupkey.p2000pkg"), manifest=dup, key=KEY), "version given twice")
refused(repack(GOOD, os.path.join(W, "notjson.p2000pkg"), manifest=m + b"{}", key=KEY), "not one JSON object")
refused(repack(GOOD, os.path.join(W, "nul.p2000pkg"), manifest=m[:-2] + b"\0\n", key=KEY), "not one JSON object")

# ---- the key stays out of repositories ---------------------------------------------------------
repo = os.path.join(W, "repo")
os.makedirs(os.path.join(repo, ".git"))
rc, out = run(sys.executable, "-I", MKPKG, "keygen", "--out", os.path.join(repo, "keys/signing.pem"))
check(rc != 0 and "inside the Git work tree" in out and not os.path.exists(os.path.join(repo, "keys/signing.pem")),
      "keygen refuses a path inside a Git work tree")
rc, out = run(sys.executable, "-I", MKPKG, "keygen", "--out", os.path.join(W, "home/.config/p2000-ota/signing-key.pem"))
kp = os.path.join(W, "home/.config/p2000-ota/signing-key.pem")
check(rc == 0 and oct(os.stat(kp).st_mode & 0o777) == "0o600" and open(kp + ".pub").read().strip() == mk.pubkey_hex(kp),
      "keygen outside a repository: key 0600, .pub = its public key")

print("%d ok, %d failed" % (oks, fails))
sys.exit(1 if fails else 0)
