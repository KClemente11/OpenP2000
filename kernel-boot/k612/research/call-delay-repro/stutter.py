#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# stutter.py OUTDIR TAG...: gaps in the 440 Hz "music" of a stutter run (ark_dac.monitor recording)
# and the CPU figures the reproducer printed. A gap: a 10 ms window whose 440 Hz level is under
# a quarter of the median, inside the music (its first and last second left out).
import array, math, re, statistics, sys

def goertzel(x, f, rate):
    w = 2 * math.pi * f / rate; c = 2 * math.cos(w); s1 = s2 = 0.0
    for v in x:
        s0 = v + c * s1 - s2; s2 = s1; s1 = s0
    return s1 * s1 + s2 * s2 - c * s1 * s2

for tag in sys.argv[2:]:
    d = sys.argv[1]
    a = array.array('h'); a.frombytes(open(f"{d}/{tag}.raw", 'rb').read())
    left = a[0::2]
    win = 480
    lv = [goertzel(left[i:i + win], 440, 48000) for i in range(0, len(left) - win, win)]
    on = [i for i, v in enumerate(lv) if v > 1e9]
    if not on:
        print(f"== {tag}: no music found"); continue
    a0, a1 = on[0] + 100, on[-1] - 100
    med = statistics.median(lv[a0:a1])
    gaps = [i for i in range(a0, a1) if lv[i] < med / 4]
    runs = []
    for i in gaps:
        if runs and i == runs[-1][1] + 1: runs[-1][1] = i
        else: runs.append([i, i])
    err = open(f"{d}/{tag}.err").read()
    cpu = re.findall(r'repro: (.*cpu.*)', err)
    print(f"== {tag}: music {(a1 - a0) / 100:.1f} s checked; {len(gaps)} x 10 ms under a quarter level in {len(runs)} gap(s)"
          + (": " + ", ".join(f"{(r[0] - on[0]) * 10} ms +{(r[1] - r[0] + 1) * 10}" for r in runs[:8]) if runs else ""))
    for c in cpu: print(f"    {c}")
    sp = [goertzel(left[i:i + win], 1000, 48000) for i in range(0, len(left) - win, win)]
    top = max(sp) if sp else 0
    son = [i for i, v in enumerate(sp) if v > top / 20]
    if son:
        smed = statistics.median(sp[son[0]:son[-1] + 1])
        sgap = sum(1 for i in range(son[0], son[-1] + 1) if sp[i] < smed / 4)
        print(f"   new stream (1 kHz): {(son[-1] - son[0] + 1) / 100:.2f} s heard (3.00 pushed), {sgap} x 10 ms under a quarter level inside it")
    for l in re.findall(r'^\[cp_.*', err, re.M)[:6]: print(f"    {l}")
