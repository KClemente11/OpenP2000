#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""trim-nand.py ROOT LIST REPORT_DIR - apply trim-nand.list to an unpacked root, then guard it.

Runs on the build host's tools container (any Python 3, no ARM code is executed).
Writes REPORT_DIR/removed-files.txt (one line per removed entry: group, path, files, bytes)
and REPORT_DIR/trim-report.txt (group totals and the guard results). Exit 0 only if every
guard holds:
  1. every NEEDED entry of every remaining ELF file resolves inside ROOT (RPATH/RUNPATH with
     $ORIGIN, ld.so.conf.d, /lib, /usr/lib), or was already unresolved before the trim;
  2. no remaining ELF file or PipeWire/WirePlumber/ALSA/etc configuration contains the name of
     a removed library or module (dlopen guard), except the list's allow-ref pairs;
  3. no remaining executable script starts with "#!" naming an interpreter that is gone,
     unless that was already so before the trim.
"""
import fnmatch
import os
import re
import stat
import struct
import sys

ROOT, LIST, REP = sys.argv[1], sys.argv[2], sys.argv[3]
LIBDIR = "usr/lib/arm-linux-gnueabihf"


def full(rel):
    return os.path.join(ROOT, rel)


def resolve(rel, depth=0):
    """Resolve REL (relative to ROOT) following symlinks inside ROOT. None if missing."""
    parts = [p for p in rel.split("/") if p and p != "."]
    cur = ""
    i = 0
    while i < len(parts):
        nxt = (cur + "/" + parts[i]).lstrip("/")
        if parts[i] == "..":
            cur = os.path.dirname(cur)
            i += 1
            continue
        fp = full(nxt)
        if os.path.islink(fp):
            if depth > 40:
                return None
            t = os.readlink(fp)
            base = "" if t.startswith("/") else cur
            r = resolve((base + "/" + t).lstrip("/") if base else t.lstrip("/"), depth + 1)
            if r is None:
                return None
            cur = r
        elif os.path.lexists(fp):
            cur = nxt
        else:
            return None
        i += 1
    return cur


def walk_files():
    for d, ds, fs in os.walk(ROOT):
        for n in fs:
            yield os.path.relpath(os.path.join(d, n), ROOT)


def is_elf(rel):
    fp = full(rel)
    if os.path.islink(fp) or not os.path.isfile(fp):
        return False
    with open(fp, "rb") as f:
        return f.read(4) == b"\x7fELF"


def elf_dyn(rel):
    """(needed list, rpath list) of an ELF file, or None if it has no dynamic section."""
    b = open(full(rel), "rb").read()
    cls, enc = b[4], b[5]
    e = "<" if enc == 1 else ">"
    if cls == 1:
        phoff, = struct.unpack(e + "I", b[28:32]); phentsize, phnum = struct.unpack(e + "HH", b[42:46])
        ph = lambda i: struct.unpack(e + "IIIIIIII", b[phoff + i * phentsize:phoff + i * phentsize + 32])
        dsz, dfmt = 8, e + "iI"
    else:
        phoff, = struct.unpack(e + "Q", b[32:40]); phentsize, phnum = struct.unpack(e + "HH", b[54:58])
        def ph(i):
            t, fl, off, va, pa, fsz, msz, al = struct.unpack(e + "IIQQQQQQ", b[phoff + i * phentsize:phoff + i * phentsize + 56])
            return (t, off, va, pa, fsz, msz, fl, al)
        dsz, dfmt = 16, e + "qQ"
    loads, dyn = [], None
    for i in range(phnum):
        t, off, va, pa, fsz, msz, fl, al = ph(i)
        if t == 1:
            loads.append((va, off, fsz))
        elif t == 2:
            dyn = (off, fsz)
    if not dyn:
        return None

    def v2o(v):
        for va, off, fsz in loads:
            if va <= v < va + fsz:
                return v - va + off
        return None
    ents = []
    off, sz = dyn
    for i in range(sz // dsz):
        tag, val = struct.unpack(dfmt, b[off + i * dsz:off + (i + 1) * dsz])
        if tag == 0:
            break
        ents.append((tag, val))
    strtab = [v for t, v in ents if t == 5]
    if not strtab:
        return [], []
    so = v2o(strtab[0])
    if so is None:
        return [], []

    def s(o):
        j = b.index(b"\0", so + o)
        return b[so + o:j].decode("latin-1")
    needed = [s(v) for t, v in ents if t == 1]
    rpath = []
    for t, v in ents:
        if t in (15, 29):
            rpath += s(v).split(":")
    return needed, rpath


def ld_dirs():
    dirs = []
    d = full("etc/ld.so.conf.d")
    if os.path.isdir(d):
        for n in sorted(os.listdir(d)):
            if n.endswith(".conf"):
                for line in open(os.path.join(d, n)):
                    line = line.strip()
                    if line and not line.startswith("#") and not line.startswith("include"):
                        dirs.append(line.lstrip("/"))
    return dirs + ["lib", "usr/lib", "lib/arm-linux-gnueabihf", "usr/lib/arm-linux-gnueabihf"]


def unresolved():
    dirs = ld_dirs()
    bad = set()
    for rel in walk_files():
        if not is_elf(rel):
            continue
        try:
            d = elf_dyn(rel)
        except Exception:
            continue
        if not d:
            continue
        needed, rpath = d
        origin = os.path.dirname(rel)
        search = [p.replace("$ORIGIN", "/" + origin).replace("${ORIGIN}", "/" + origin).lstrip("/") for p in rpath] + dirs
        for n in needed:
            if "/" in n:
                ok = resolve(n.lstrip("/")) is not None
            else:
                ok = any(resolve(os.path.normpath(sd + "/" + n)) is not None for sd in search)
            if not ok:
                bad.add((rel, n))
    return bad


def broken_scripts():
    bad = set()
    for rel in walk_files():
        fp = full(rel)
        if os.path.islink(fp) or not os.path.isfile(fp):
            continue
        st = os.stat(fp)
        if not st.st_mode & 0o111:
            continue
        with open(fp, "rb") as f:
            head = f.read(256)
        if not head.startswith(b"#!"):
            continue
        line = head[2:].split(b"\n")[0].decode("latin-1").split()
        if not line:
            continue
        interp = line[0]
        if interp.endswith("/env") and len(line) > 1:
            name = line[1]
            ok = any(resolve(d + "/" + name) for d in ("usr/bin", "usr/sbin", "usr/local/bin", "usr/local/sbin", "bin", "sbin"))
        else:
            ok = resolve(interp.lstrip("/")) is not None
        if not ok:
            bad.add((rel, " ".join(line[:2])))
    return bad


def dangling_links():
    out = set()
    for d, ds, fs in os.walk(ROOT):
        for n in fs + ds:
            p = os.path.join(d, n)
            if os.path.islink(p):
                rel = os.path.relpath(p, ROOT)
                if resolve(rel) is None:
                    out.add(rel)
    return out


def tree_size(rel):
    fp = full(rel)
    if os.path.islink(fp) or not os.path.isdir(fp):
        return 1, (os.lstat(fp).st_size if os.path.islink(fp) else os.path.getsize(fp))
    n = sz = 0
    for d, ds, fs in os.walk(fp):
        for f in fs:
            p = os.path.join(d, f)
            n += 1
            sz += os.lstat(p).st_size if os.path.islink(p) else os.path.getsize(p)
    return n, sz


def remove(rel):
    fp = full(rel)
    if os.path.isdir(fp) and not os.path.islink(fp):
        for d, ds, fs in os.walk(fp, topdown=False):
            for f in fs:
                os.unlink(os.path.join(d, f))
            for x in ds:
                p = os.path.join(d, x)
                os.unlink(p) if os.path.islink(p) else os.rmdir(p)
        os.rmdir(fp)
    else:
        os.unlink(fp)


def rglob(pat):
    """Glob relative to ROOT without following the final symlink (lexists)."""
    parts = pat.split("/")
    cur = [""]
    for i, p in enumerate(parts):
        nxt = []
        for c in cur:
            d = full(c) if c else ROOT
            if any(ch in p for ch in "*?["):
                if os.path.isdir(d):
                    nxt += [(c + "/" + n).lstrip("/") for n in sorted(os.listdir(d)) if fnmatch.fnmatchcase(n, p)]
            else:
                cand = (c + "/" + p).lstrip("/")
                if os.path.lexists(full(cand)):
                    nxt.append(cand)
        cur = nxt
    return cur


def main():
    os.makedirs(REP, exist_ok=True)
    print("trim-nand: baseline (unresolved NEEDED, broken scripts) before the trim")
    base_unres = unresolved()
    base_scripts = broken_scripts()
    base_dangling = dangling_links()

    group, reasons, order = None, {}, []
    removed = []          # (group, rel, files, bytes)
    allow = set()
    errors = []
    for ln, line in enumerate(open(LIST), 1):
        line = line.rstrip("\n")
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        op, _, rest = line.partition(" ")
        if op == "group":
            name, _, why = rest.partition(":")
            group = name.strip()
            reasons[group] = why.strip()
            order.append(group)
            continue
        if group is None:
            errors.append("line %d: no group before '%s'" % (ln, line))
            continue
        if op == "rm":
            m = rglob(rest.strip())
            if not m:
                errors.append("line %d: '%s' matches nothing (stale list?)" % (ln, rest.strip()))
            for rel in m:
                n, sz = tree_size(rel)
                remove(rel)
                removed.append((group, rel, n, sz))
        elif op == "keep-only":
            a = rest.split()
            d, keep = a[0], a[1:]
            if not os.path.isdir(full(d)):
                errors.append("line %d: keep-only dir %s missing" % (ln, d))
                continue
            for k in keep:
                if not any(fnmatch.fnmatchcase(n, k) for n in os.listdir(full(d))):
                    errors.append("line %d: keep-only '%s' matches nothing in %s" % (ln, k, d))
            for n in sorted(os.listdir(full(d))):
                if not any(fnmatch.fnmatchcase(n, k) for k in keep):
                    rel = d + "/" + n
                    c, sz = tree_size(rel)
                    remove(rel)
                    removed.append((group, rel, c, sz))
        elif op == "rm-scripts":
            a = rest.split()
            rx = re.compile(a[0].encode())
            for d in a[1:]:
                for dd, ds, fs in os.walk(full(d)):
                    for f in sorted(fs):
                        p = os.path.join(dd, f)
                        if os.path.islink(p) or not os.path.isfile(p):
                            continue
                        with open(p, "rb") as fh:
                            first = fh.readline(256)
                        if first.startswith(b"#!") and rx.search(first):
                            rel = os.path.relpath(p, ROOT)
                            removed.append((group, rel, 1, os.path.getsize(p)))
                            os.unlink(p)
        elif op == "allow-ref":
            f, n = rest.split()
            allow.add((f, n))
        else:
            errors.append("line %d: unknown operation '%s'" % (ln, op))

    # symlinks this trim left dangling (e.g. usr/bin/cpan -> cpan5.40-..., /etc/alternatives
    # entries): removed too, booked to the group that removed their target
    for rel in sorted(dangling_links() - base_dangling):
        t = os.readlink(full(rel))
        tb = os.path.basename(t)
        grp = next((g for g, r, _, _ in removed if os.path.basename(r) == tb), "dangling")
        removed.append((grp, rel, 1, len(t)))
        os.unlink(full(rel))

    with open(os.path.join(REP, "trim-report.txt"), "w") as rep:
        def say(s):
            print(s)
            rep.write(s + "\n")
        for e in errors:
            say("ERROR " + e)
        total_n = total_b = 0
        for g in order + (["dangling"] if any(x[0] == "dangling" for x in removed) else []):
            n = sum(x[2] for x in removed if x[0] == g)
            b = sum(x[3] for x in removed if x[0] == g)
            total_n += n
            total_b += b
            say("group %-18s %6d files %11d bytes  %s" % (g, n, b, reasons.get(g, "symlinks left dangling by the trim")))
        say("total               %6d files %11d bytes (uncompressed)" % (total_n, total_b))

        # guard 2: names of removed libraries/modules
        names = set()
        for _, rel, _, _ in removed:
            b = os.path.basename(rel)
            if rel.startswith(LIBDIR + "/") and ".so" in b and rel.count("/") == LIBDIR.count("/") + 1:
                names.add(b)
            if "/pipewire-0.3/" in rel or "/spa-0.2/" in rel or "/gstreamer-1.0/" in rel:
                names.add(b.split(".so")[0])
        refs = []
        scan_dirs = ("etc", "usr/share/pipewire", "usr/share/wireplumber", "usr/share/alsa")
        for rel in walk_files():
            fp = full(rel)
            if os.path.islink(fp) or not os.path.isfile(fp):
                continue
            if not (is_elf(rel) or rel.startswith(scan_dirs)):
                continue
            if rel == "etc/ld.so.cache":
                continue   # regenerated by ldconfig after the trim
            data = open(fp, "rb").read()
            for n in names:
                if n.encode() in data and (rel, n) not in allow:
                    refs.append((rel, n))
        for r in sorted(refs):
            say("FAIL  %s names removed %s" % r)
        say(("ok    " if not refs else "FAIL  ") + "dlopen guard: no remaining ELF/config names any of %d removed library/module names (allow-ref: %d)"
            % (len(names), len(allow)))

        unres = unresolved()
        new_unres = sorted(unres - base_unres)
        for u in new_unres:
            say("FAIL  %s: NEEDED %s no longer resolves" % u)
        say(("ok    " if not new_unres else "FAIL  ") + "NEEDED closure: no new unresolved library (%d already unresolved in the stick root: %s)"
            % (len(base_unres), ", ".join(sorted("%s:%s" % x for x in base_unres)) or "none"))
        scr = sorted(broken_scripts() - base_scripts)
        for s in scr:
            say("FAIL  script %s: interpreter %s is gone" % s)
        say(("ok    " if not scr else "FAIL  ") + "no remaining script lost its interpreter")
        fails = len(errors) + len(refs) + len(new_unres) + len(scr)
        say("TRIM GUARD FAILURES: %d" % fails)

    with open(os.path.join(REP, "removed-files.txt"), "w") as f:
        f.write("# generated by trim-nand.py from trim-nand.list: group, path, files, bytes (uncompressed)\n")
        for g, rel, n, b in sorted(removed, key=lambda x: (x[0], x[1])):
            f.write("%s\t/%s\t%d\t%d\n" % (g, rel, n, b))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
