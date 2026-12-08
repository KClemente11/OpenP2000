#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""compare.py ref.raw other.raw - S16LE stereo PCM: length, best lag (multiples of 1024 +-16 frames, on a 2 s window),
max abs error, RMS error and SNR of other against ref."""
import array, math, sys
def load(p):
    a = array.array('h'); a.frombytes(open(p, 'rb').read()); return a
ref, oth = load(sys.argv[1]), load(sys.argv[2])
print(f"samples ref={len(ref)} other={len(oth)} (diff {len(oth)-len(ref)})")
def err(lag, n=96000*2, off=48000*2*10):
    s = 0
    for i in range(off, off + n, 2):  # left channel only
        d = ref[i] - oth[i + lag*2]; s += d*d
    return s / (n/2)
# decoders differ in dropped priming by whole AAC frames (1024): try those +- 16 samples
cands = [k + c*1024 for c in (-2, -1, 0, 1, 2) for k in range(-16, 17)]
best = min(cands, key=err)
print("best lag (frames):", best)
lag = best*2
n = min(len(ref), len(oth) - max(lag, 0)) - abs(lag)
mx = 0; se = 0; sr = 0
lo = max(0, -lag)
for i in range(lo, lo + n):
    d = ref[i] - oth[i + lag]
    if abs(d) > mx: mx = abs(d)
    se += d*d; sr += ref[i]*ref[i]
rms = math.sqrt(se / n)
print(f"compared {n} samples: max abs error {mx} LSB, rms error {rms:.3f} LSB, SNR {10*math.log10(sr/se) if se else float('inf'):.1f} dB (ref rms {math.sqrt(sr/n):.0f})")
