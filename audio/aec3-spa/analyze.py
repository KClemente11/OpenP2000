#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Score smoke-test output. usage: analyze.py DIR OUT.f32 [label]"""
import array, math, sys

FS = 16000


def load(p):
    a = array.array('f'); a.frombytes(open(p, 'rb').read()); return a


def seg(a, t0, t1):
    return a[int(t0 * FS):int(t1 * FS)]


def power(a):
    return sum(v * v for v in a) / max(1, len(a))


def db(x):
    return 10 * math.log10(max(x, 1e-20))


def main(d, outp, label=""):
    mic, near, echo, out = (load(d + "/mic.f32"), load(d + "/near.f32"), load(d + "/echo.f32"), load(outp))
    n = min(len(mic), len(out))
    mic, near, echo, out = mic[:n], near[:n], echo[:n], out[:n]
    res = {}
    # 1. echo only (far talking, no near-end): converged window 10-20 s
    pm, po = power(seg(mic, 10, 20)), power(seg(out, 10, 20))
    res["echo-only ERLE 10-20 s (mic/out power)"] = db(pm) - db(po)
    pm0, po0 = power(seg(mic, 2, 6)), power(seg(out, 2, 6))
    res["echo-only ERLE 2-6 s (during convergence)"] = db(pm0) - db(po0)
    # The engine (AEC3 block framing) delays the output by a fixed number of samples;
    # find it from the near-end-only segment and align before scoring the talker.
    def corr(lag):
        x = near[int(22 * FS):int(24 * FS)]; y = out[int(22 * FS) + lag:int(24 * FS) + lag]
        return sum(a * b for a, b in zip(x, y))
    lag = max(range(0, 301), key=corr)
    res["engine delay, mic to out (samples @16k)"] = lag
    res["engine delay (ms)"] = lag / 16.0
    # 2. near-end only: how much of the talker survives (least-squares gain, residual)
    def fit(t0, t1):
        x = seg(near, t0, t1)
        y = out[int(t0 * FS) + lag:int(t1 * FS) + lag]
        xx = sum(v * v for v in x); xy = sum(a * b for a, b in zip(x, y))
        g = xy / xx if xx else 0.0
        r = sum((b - g * a) ** 2 for a, b in zip(x, y)) / len(x)
        return g, r, xx / len(x)
    g, r, px = fit(20.5, 26)
    res["near-only: near-end gain (dB, LS fit)"] = db(g * g)
    res["near-only: residual/near power (dB)"] = db(r) - db(px)
    # 3. double talk
    g, r, px = fit(27, 34)
    res["double-talk: near-end gain (dB, LS fit)"] = db(g * g)
    res["double-talk: residual (echo+distortion) vs echo power in mic (dB)"] = db(r) - db(power(seg(echo, 27, 34)))
    # 4. far-end only again
    res["echo-only ERLE 35-38 s"] = db(power(seg(mic, 35, 38))) - db(power(seg(out, 35, 38)))
    print("== %s" % label)
    for k, v in res.items():
        print("  %-66s %7.1f" % (k, v))
    return res


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "")
