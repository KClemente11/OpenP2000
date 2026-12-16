#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# gen-clicks.py OUT.wav: 120 s, 48 kHz stereo, one 30 ms click per second, click k at
# 500 + 250 * (k % 8) Hz (the uplink's test signal; the same scheme as the reproducer's downlink).
import math, struct, sys, wave
rate, secs = 48000, 120
w = wave.open(sys.argv[1], 'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(rate)
for k in range(secs):
    f = 500 + 250 * (k % 8)
    frames = bytearray()
    for n in range(rate):
        v = int(0.6 * 32767 * math.sin(2 * math.pi * f * (k * rate + n) / rate)) if n < rate * 30 // 1000 else 0
        frames += struct.pack('<hh', v, v)
    w.writeframes(bytes(frames))
w.close()
