# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# usage: python3 -I analyse-capture.py mic-*.wav   (48 kHz stereo S16 recordings from unit-capture-probe.sh)
# Prints per file: per-channel peak/RMS/DC/clipped samples, L/R correlation, noise floor per band,
# speech spectrum balance, 50/100 Hz and 8-24 kHz energy. numpy + scipy needed (host only).
import sys, wave, numpy as np
from scipy.signal import welch
def load(p):
    w = wave.open(p); n = w.getnchannels()
    x = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(float).reshape(-1, n)
    return x, w.getframerate()
def db(v): return 20*np.log10(max(v, 1e-9)/32768)
for p in sys.argv[1:]:
    x, fs = load(p)
    print("\n== %s  (%d Hz, %d ch, %.1f s)" % (p, fs, x.shape[1], len(x)/fs))
    for c in range(x.shape[1]):
        y = x[:, c]
        print("  ch%d  peak %6.1f dBFS  rms %6.1f dBFS  dc %7.1f LSB  clipped %d  distinct values %d" %
              (c, db(np.abs(y).max()), db(y.std()), y.mean(), int((np.abs(y) >= 32767).sum()), len(np.unique(y))))
    if x.shape[1] == 2 and x[:, 0].std() > 0 and x[:, 1].std() > 0:
        print("  L/R correlation %.3f" % np.corrcoef(x[:, 0], x[:, 1])[0, 1])
    y = x[:, 0] - x[:, 0].mean()
    f, P = welch(y, fs, nperseg=4096)
    band = lambda a, b: 10*np.log10(P[(f >= a) & (f < b)].sum() + 1e-12)
    tot = 10*np.log10(P[(f >= 100) & (f < 8000)].sum() + 1e-12)
    print("  band level re 100-8k (dB): " + "  ".join("%s %+.1f" % (n, band(a, b) - tot) for n, a, b in
          [("<100", 0, 100), ("100-300", 100, 300), ("0.3-1k", 300, 1000), ("1-2k", 1000, 2000), ("2-4k", 2000, 4000),
           ("4-6k", 4000, 6000), ("6-8k", 6000, 8000), ("8-12k", 8000, 12000), ("12-24k", 12000, 24000)]))
    print("  50 Hz %+.1f  100 Hz %+.1f dB re 100-8k (hum)" % (band(45, 55) - tot, band(95, 105) - tot))
    # 'sharpness': 4-8 kHz share and spectral centroid of 100-8k
    m = (f >= 100) & (f < 8000)
    print("  spectral centroid 100-8k: %.0f Hz   share of 4-8k: %.1f %%" % ((f[m]*P[m]).sum()/P[m].sum(),
          100*P[(f >= 4000) & (f < 8000)].sum()/P[m].sum()))
    # 10 ms RMS frames: speech vs floor
    n = fs//100; fr = y[:len(y)//n*n].reshape(-1, n).std(1)
    print("  10 ms frames: floor (10th pct) %.1f dBFS, speech (90th pct) %.1f dBFS, spread %.1f dB" %
          (db(np.percentile(fr, 10)), db(np.percentile(fr, 90)), db(np.percentile(fr, 90)) - db(np.percentile(fr, 10))))
