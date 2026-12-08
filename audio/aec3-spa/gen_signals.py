#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Synthetic far-end / near-end / echo test signals, float32 mono 16 kHz.

Writes far.f32 (reference), mic.f32 (echo + near-end talker + room noise) and
near.f32 (the clean near-end talker, for scoring only). Fixed seed, no numpy.
Timeline: 0-20 s far-end talks (echo only), 20-26 s near-end only,
26-34 s double talk, 34-38 s far-end only again.
"""
import array, math, random, sys

FS = 16000
SECONDS = 38


def voice(seconds, f0_lo, f0_hi, seed, active):
    """Voiced, formant-filtered, syllable-gated excitation. active(t) -> bool."""
    rnd = random.Random(seed)
    n = int(seconds * FS)
    out = [0.0] * n
    # three resonators; formants move per syllable
    state = [[0.0, 0.0] for _ in range(3)]
    phase = 0.0
    f0 = (f0_lo + f0_hi) / 2
    form = [(700, 1200, 2600), (300, 2200, 3000), (500, 1500, 2500), (800, 1100, 2800)]
    syl_end, env, vow = 0, 0.0, form[0]
    for i in range(n):
        t = i / FS
        if i >= syl_end:
            dur = rnd.randint(int(0.12 * FS), int(0.28 * FS))
            syl_end = i + dur
            gap = rnd.random() < 0.18
            env_target = 0.0 if gap else rnd.uniform(0.5, 1.0)
            vow = rnd.choice(form)
            f0 = rnd.uniform(f0_lo, f0_hi)
        env += (env_target - env) * 0.002
        phase += f0 / FS
        if phase >= 1.0:
            phase -= 1.0
            exc = 1.0
        else:
            exc = 0.0
        exc += rnd.uniform(-0.03, 0.03)
        x = exc
        y = 0.0
        for k, fc in enumerate(vow):
            r = 0.97 - 0.01 * k
            a1 = -2 * r * math.cos(2 * math.pi * fc / FS)
            a2 = r * r
            s1, s2 = state[k]
            v = x - a1 * s1 - a2 * s2
            state[k][1], state[k][0] = s1, v
            y += v * (1.0 - 0.25 * k)
        out[i] = y * env if active(t) else 0.0
    peak = max(abs(v) for v in out) or 1.0
    return [v / peak for v in out]


def main(outdir):
    rnd = random.Random(7)
    far = voice(SECONDS, 95, 150, 1, lambda t: not (20 <= t < 26))
    far = [v * 0.35 for v in far]                       # about -9 dBFS peak
    near = voice(SECONDS, 190, 260, 2, lambda t: 20 <= t < 34)
    near = [v * 0.12 for v in near]
    # echo path: 70 ms bulk delay, 48 ms decaying random impulse response, -8 dB
    delay = int(0.070 * FS)
    ir = [rnd.uniform(-1, 1) * math.exp(-i / (0.012 * FS)) for i in range(int(0.048 * FS))]
    ir[0] = 1.0
    norm = sum(abs(c) for c in ir)
    ir = [c * 0.40 / norm * 3 for c in ir]
    n = len(far)
    echo = [0.0] * n
    for k, c in enumerate(ir):
        d = delay + k
        for i in range(d, n):
            echo[i] += c * far[i - d]
    # soft speaker non-linearity (mild)
    echo = [math.tanh(1.5 * v) / 1.5 for v in echo]
    noise_state = 0.0
    mic = array.array('f')
    for i in range(n):
        noise_state = 0.98 * noise_state + rnd.uniform(-1, 1) * 0.002   # low-passed cabin noise
        mic.append(max(-1.0, min(1.0, echo[i] + near[i] + noise_state)))
    for name, data in (("far", far), ("mic", mic), ("near", near), ("echo", echo)):
        with open("%s/%s.f32" % (outdir, name), "wb") as f:
            array.array('f', data).tofile(f)


main(sys.argv[1])
