#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""The install-root payload gates of kernel-boot/k612/install/make-stick.sh, for a release.

    python3 -I release/check-payload.py ZIMAGE ROOTFS_IMG UPDATE

Runs the same checks make-stick.sh runs on a kernel and root image before it writes an
install-root stick, without a stick (make-stick.sh is macOS only and needs a USB volume):

  - the kernel is at most 4,063,232 bytes (0x3E0000) and has the ARM zImage magic;
  - its appended device tree names a kernel id (p2000,kernel-id) and the SHA-256 of the
    zImage proper (p2000,zimage-sha256), and that hash matches;
  - rootfs-nand/check-ubi.py passes on the root image with --kmod-id <that id> and
    --max-pebs 688 (the recorded stock geometry, CRCs, the module tree of this kernel);
  - the image is whole PEBs, at most 688 of them, one static volume 'rootfs' with at most
    664 PEBs reserved;
  - update is exactly "kernel\\r\\nfilesystem\\r\\n".

Keep it in step with make-stick.sh (the gate there is the one a stick is written with).
Prints one "ok" line per check and the kernel id; exits non-zero on the first failure.
"""
import hashlib
import json
import pathlib
import struct
import subprocess
import sys
import tempfile

KERNEL_MAX = 4063232          # make-stick.sh KERNEL_MAX
OWN_ROOT_PEBS = 688           # make-stick.sh OWN_ROOT_PEBS
OWN_ROOT_VOL_MAX = 664        # make-stick.sh OWN_ROOT_VOL_MAX
PEB = 131072
UPDATE = b"kernel\r\nfilesystem\r\n"
CHECK_UBI = pathlib.Path(__file__).resolve().parent.parent / "kernel-boot/k612/rootfs-nand/check-ubi.py"


def fail(msg):
    sys.exit("FAIL  " + msg)


def kernel_id(path):
    d = path.read_bytes()
    if not 0 < len(d) <= KERNEL_MAX:
        fail(f"{path.name} is {len(d)} bytes; the limit is {KERNEL_MAX} (0x3E0000)")
    if d[36:40] != b"\x18\x28\x6f\x01":
        fail(f"{path.name} has no ARM zImage magic 0x016F2818 at offset 0x24")
    print(f"ok    kernel {len(d)} bytes, limit {KERNEL_MAX}, {KERNEL_MAX - len(d)} to spare; zImage magic")
    o = d.rfind(b"\xd0\x0d\xfe\xed", max(0, len(d) - 262144))
    while o >= 0 and struct.unpack(">I", d[o + 4:o + 8])[0] != len(d) - o:
        o = d.rfind(b"\xd0\x0d\xfe\xed", max(0, len(d) - 262144), o)
    if o < 0:
        fail("no device tree appended at the end of the kernel")
    dtb = d[o:]
    off_struct, off_str = struct.unpack(">II", dtb[8:16])
    props, depth, p = {}, 0, off_struct
    while True:
        tag = struct.unpack(">I", dtb[p:p + 4])[0]
        p += 4
        if tag == 1:
            e = dtb.index(b"\0", p)
            p = (e + 4) & ~3
            depth += 1
        elif tag == 2:
            depth -= 1
        elif tag == 3:
            ln, no = struct.unpack(">II", dtb[p:p + 8])
            p += 8
            name = dtb[off_str + no:dtb.index(b"\0", off_str + no)].decode()
            if depth == 1:
                props[name] = dtb[p:p + ln].rstrip(b"\0").decode("ascii", "replace")
            p = (p + ln + 3) & ~3
        elif tag == 4:
            continue
        else:
            break
    kid, zs = props.get("p2000,kernel-id", ""), props.get("p2000,zimage-sha256", "")
    if len(kid) != 64 or any(c not in "0123456789abcdef" for c in kid):
        fail("no p2000,kernel-id in the kernel's device tree: not a NAND install kernel")
    if hashlib.sha256(d[:o]).hexdigest() != zs:
        fail("the zImage proper does not have the SHA-256 its device tree names (p2000,zimage-sha256)")
    print(f"ok    kernel id {kid}; zImage SHA-256 {zs} matches its device tree")
    return kid


def main(argv):
    if len(argv) != 3:
        sys.exit(__doc__.strip())
    zimage, root, update = (pathlib.Path(a) for a in argv)
    kid = kernel_id(zimage)
    with tempfile.TemporaryDirectory() as t:
        js = pathlib.Path(t) / "ubi.json"
        r = subprocess.run([sys.executable, "-I", str(CHECK_UBI), str(root), "--volume", "rootfs",
                            "--kmod-id", kid, "--max-pebs", str(OWN_ROOT_PEBS), "--json", str(js)],
                           capture_output=True, text=True)
        if r.returncode != 0:
            sys.stderr.write("".join(l + "\n" for l in r.stdout.splitlines() if l.startswith(("FAIL", "FAILED"))))
            fail(f"{root.name} does not pass rootfs-nand/check-ubi.py --kmod-id {kid} --max-pebs {OWN_ROOT_PEBS}")
        oks = sum(1 for l in r.stdout.splitlines() if l.startswith("ok"))
        print(f"ok    check-ubi.py --kmod-id {kid[:8]}... --max-pebs {OWN_ROOT_PEBS}: {oks} ok, 0 failed")
        j = json.loads(js.read_text())
    v = j["volumes"].get("rootfs")
    if j["failed"] or v is None or len(j["volumes"]) != 1:
        fail("root image: check-ubi.py failed or no single volume 'rootfs'")
    if j["bytes"] % PEB or j["pebs"] > OWN_ROOT_PEBS:
        fail(f"root image is {j['bytes']} bytes = {j['bytes'] / PEB:.1f} PEBs; the limit is {OWN_ROOT_PEBS}")
    if v["type"] != "static" or v["reserved"] > OWN_ROOT_VOL_MAX:
        fail(f"root image volume: {v['type']}, {v['reserved']} PEBs reserved; needs static and at most {OWN_ROOT_VOL_MAX}")
    print(f"ok    root image {j['bytes']} bytes = {j['pebs']} of {OWN_ROOT_PEBS} PEBs; volume 'rootfs' "
          f"{v['type']}, {v['reserved']} PEBs reserved (limit {OWN_ROOT_VOL_MAX})")
    if update.read_bytes() != UPDATE:
        fail("update is not exactly 'kernel\\r\\nfilesystem\\r\\n'")
    print("ok    update is exactly kernel\\r\\nfilesystem\\r\\n")
    print(f"kernel-id {kid}")


if __name__ == "__main__":
    main(sys.argv[1:])
