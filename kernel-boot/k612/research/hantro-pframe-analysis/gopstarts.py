# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# For each 30-frame GOP of each CRC run: offset of the first wrong picture and
# whether every later picture of the GOP is wrong too.
import sys
from collections import Counter
B = __import__("os").path.dirname(__import__("os").path.abspath(__file__)) + "/../../../build/"
def load(p): return [l.split()[2] for l in open(B + p)]
def gops(ref, run, gop=30):
    out = []
    for g in range(0, len(ref), gop):
        f = next((i - g for i in range(g, min(g + gop, len(ref))) if ref[i] != run[i]), None)
        out.append((f, None if f is None else all(ref[i] != run[i] for i in range(g + f, min(g + gop, len(ref))))))
    return out
c = Counter()
for name, ref, runs in (("clip", "k419/h264/clip.crc", ["k612/logs/hantro-mainline-run%d.crc" % r for r in range(1, 7)]),
                        ("clip-ref1", "k612/logs/clip-ref1.crc", ["k612/logs/hantro-ref1-run%d.crc" % r for r in (1, 2)])):
    for r in runs:
        o = gops(load(ref), load(r)); print(name, r.split("/")[-1], o); c.update((name, x[0]) for x in o)
print(sorted(c.items(), key=str))
