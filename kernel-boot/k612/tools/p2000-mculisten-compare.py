#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Compare two builds of p2000-mculisten (no hardware): the glibc build and the
nolibc build of the 6.12 NAND initramfs (install/inner.sh runs it on the two ARM
binaries where the build container can execute ARM code).

    python3 -I p2000-mculisten-compare.py REFERENCE CANDIDATE

The same MCU byte stream (keys with a repeat, status, version, overlay, radar,
steering, profile, end of announcements, an unknown frame, junk and a bad
checksum, written in 7-byte pieces) goes to each through a pty, with and
without map=; stdout (time stamps and the pty name masked), stderr, the exit
code (seconds=3) and the FIFO bytes must be identical; so must the usage and
argument errors. Known difference: perror() after a failed open prints
"errno=N" in the nolibc build (allowed).
"""
import os, pty, re, subprocess, sys, tempfile, termios, time, select
def frame(g, c, p, s=0):
    f = bytes([0xFA, s, g, c, len(p)]) + bytes(p); x = 0
    for b in f: x ^= b
    return f + bytes([x, 0xAF])
def run(tool, extra):
    m, s = pty.openpty(); t = termios.tcgetattr(s); t[3] &= ~termios.ECHO; termios.tcsetattr(s, termios.TCSANOW, t)
    d = tempfile.mkdtemp(); fifo = os.path.join(d, "k"); os.mkfifo(fifo); rd = os.open(fifo, os.O_RDONLY | os.O_NONBLOCK)
    p = subprocess.Popen([tool, os.ttyname(s), "3", "keys=" + fifo] + extra, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    time.sleep(0.4)
    fr = [frame(0x13,0x21,[1,3]), frame(0x13,0x21,[3,3]), frame(0x13,0x21,[1,0x0c]), frame(0x13,0x21,[1,0x0c]), frame(0x13,0x21,[2,4]),
          frame(0x13,0x13,[0x0e],0x4e), frame(0x13,0x32,list(b"V1.2\x01abc")), frame(0x16,0x16,[1]), frame(0x16,0x16,[0]),
          frame(0x16,0x10,[0,0,0,0,6,6,0,0]), frame(0x16,0x11,[0,0,6]), frame(0x16,0x04,[]), frame(0x13,0x30,[]), frame(0x99,0x01,[1,2,3])]
    bad = bytearray(frame(0x16,0x11,[0,0,9])); bad[-2] ^= 0xff
    stream = b"\x00\x11" + b"".join(fr[:5]) + bytes(bad) + b"\x55" + b"".join(fr[5:])
    for i in range(0, len(stream), 7):
        os.write(m, stream[i:i+7]); time.sleep(0.03)
    fifo_out = b""; end = time.time() + 4
    while time.time() < end and p.poll() is None:
        r, _, _ = select.select([rd], [], [], 0.05)
        if r: fifo_out += os.read(rd, 4096)
    out, err = p.communicate(timeout=10)
    mask = lambda b: re.sub(rb"/dev/pts/\d+", b"PTY", re.sub(rb"\b\d+\.\d{3}\b", b"T", b))
    return mask(out), err, p.returncode, fifo_out
a, b = sys.argv[1], sys.argv[2]
ok = True
for extra in (["map=03:Left,0c:TiltLeft,04:Right"], []):
    ra, rb = run(a, extra), run(b, extra)
    for i, n in enumerate(("stdout", "stderr", "exit", "fifo")):
        same = ra[i] == rb[i]; ok &= same
        print(("same " if same else "DIFF ") + n + " " + str(extra))
        if not same: print(ra[i]); print(rb[i])
for args in ([], ["/nonexistent"], ["/dev/null", "0", "bogus"], ["/dev/null", "0", "map=zz:X"]):
    x = subprocess.run([a] + args, capture_output=True); y = subprocess.run([b] + args, capture_output=True)
    same = (x.returncode, x.stdout, x.stderr) == (y.returncode, y.stdout, y.stderr)
    print(("same " if same else "DIFF ") + "args %s: %d %r %r | %d %r %r" % (args, x.returncode, x.stdout, x.stderr, y.returncode, y.stdout, y.stderr))
    ok &= same or args == ["/nonexistent"]
print("RESULT", "same" if ok else "different")
sys.exit(0 if ok else 1)
