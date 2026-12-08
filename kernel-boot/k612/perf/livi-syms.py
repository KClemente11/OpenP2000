#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Symbol files for the deployed (stripped) LIVI and UI binaries.

    livi-syms.py UNSTRIPPED_DIR SYMROOT

The LIVI fork's `embedded` profile strips its binaries (strip = true), so the
build cache holds no symbols for what runs on the unit. Rebuilding with symbols
(CARGO_PROFILE_EMBEDDED_STRIP=false, same sources, toolchain and flags, its own
CARGO_TARGET_DIR) should give the same code; only the symbol tables and hence
the build ID differ. For each ELF in UNSTRIPPED_DIR whose deployed counterpart
is in SYMROOT (top-level files: opt/openp2000/<name>, or tmp/openp2000-ui/openp2000-ui for
the UI; files in subdirectories: the same relative path, e.g.
usr/lib/arm-linux-gnueabihf/libavcodec.so.61.19.101 of an unstripped slim
FFmpeg build), this
checks that every loaded segment is byte-identical (the build-ID bytes
excepted) and then writes a copy of the unstripped file, carrying the deployed
build ID, to SYMROOT/usr/lib/debug/.build-id/xx/yyyy.debug, where perf looks
for debug files. A binary whose code differs is refused: its symbols would be
wrong, not just missing.
"""
import os, struct, sys

def elf(path):
    d = open(path, "rb").read()
    if d[:4] != b"\x7fELF" or d[4] != 1 or d[5] != 1:
        return None
    phoff, shoff = struct.unpack_from("<II", d, 0x1C)
    phentsize, phnum, shentsize, shnum, shstrndx = struct.unpack_from("<HHHHH", d, 0x2A)
    loads, notes = [], []
    for i in range(phnum):
        p_type, off, vaddr, _pa, filesz, memsz, flags, _al = struct.unpack_from("<8I", d, phoff + i * phentsize)
        if p_type == 1:
            loads.append((off, vaddr, filesz, memsz, flags))
        elif p_type == 4:
            notes.append((off, filesz))
    bid = None
    for off, size in notes:
        p = off
        while p + 12 <= off + size:
            namesz, descsz, ntype = struct.unpack_from("<III", d, p)
            name_end = p + 12 + ((namesz + 3) & ~3)
            if ntype == 3 and d[p + 12:p + 12 + namesz] == b"GNU\0":
                bid = (name_end, descsz)
            p = name_end + ((descsz + 3) & ~3)
    return d, loads, bid

def segments(d, loads, bid):
    out = []
    for off, vaddr, filesz, memsz, flags in loads:
        seg = bytearray(d[off:off + filesz])
        if bid and off <= bid[0] < off + filesz:
            s = bid[0] - off
            seg[s:s + bid[1]] = b"\0" * bid[1]
        if off == 0:
            # The ELF header is mapped too: section header offset, count and
            # string index (e_shoff, e_shnum, e_shstrndx) differ with the
            # symbol tables; they are not code.
            seg[0x20:0x24] = b"\0" * 4
            seg[0x30:0x34] = b"\0" * 4
        out.append((vaddr, filesz, memsz, flags, bytes(seg)))
    return out

def main(src, root):
    candidates = {"openp2000-ui": "tmp/openp2000-ui/openp2000-ui", "openp2000-ui-armv7": "tmp/openp2000-ui/openp2000-ui"}
    rc = 0
    files = []
    for top, _dirs, names in os.walk(src):
        for n in names:
            r = os.path.relpath(os.path.join(top, n), src)
            files.append(r)
    for name in sorted(files):
        u = os.path.join(src, name)
        if os.path.islink(u):
            continue
        rel = name if "/" in name else candidates.get(name, "opt/openp2000/" + name)
        dep = os.path.join(root, rel)
        if not os.path.isfile(u) or not os.path.isfile(dep):
            continue
        a, b = elf(u), elf(dep)
        if not a or not b or not a[2] or not b[2]:
            print("livi-syms: %s: not a 32-bit ELF with a build ID, skipped" % name)
            continue
        if segments(*a) != segments(*b):
            print("livi-syms: %s: loaded segments DIFFER from /%s; not used (rebuild from the same commit)" % (name, rel))
            rc = 1
            continue
        d = bytearray(a[0])
        bo, bl = a[2]
        dbid = b[0][b[2][0]:b[2][0] + b[2][1]]
        d[bo:bo + bl] = dbid
        h = dbid.hex()
        out = os.path.join(root, "usr/lib/debug/.build-id", h[:2], h[2:] + ".debug")
        os.makedirs(os.path.dirname(out), exist_ok=True)
        open(out, "wb").write(d)
        print("livi-syms: %s -> /%s: same code, symbols written for build ID %s" % (name, rel, h))
    return rc

if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1], sys.argv[2]))
