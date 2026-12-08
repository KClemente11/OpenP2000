# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# usage: mksrc.py speech.aiff src48.wav tones48.wav
# src48: speech on L at about -20 dBFS peak-ish plus a little white mic noise, R = 0 (as the unit's capture).
# tones48: 48 kHz stereo L-only: tones at 1 k (reference) and 10.5, 13, 17, 20 kHz, to count aliases at 16 kHz.
import sys, wave, numpy as np
def rd(p):
    import subprocess
    raw = subprocess.run(["ffmpeg","-v","error","-i",p,"-f","s16le","-ac","1","-ar","48000","-"],capture_output=True,check=True).stdout
    return np.frombuffer(raw,dtype="<i2").astype(float)/32768
def wr(p, L):
    st = np.zeros((len(L),2)); st[:,0]=L
    pcm = np.clip(st*32767,-32768,32767).astype("<i2")
    w = wave.open(p,"wb"); w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000); w.writeframes(pcm.tobytes()); w.close()
x = rd(sys.argv[1]); x = x/np.max(np.abs(x))*0.25
rng = np.random.default_rng(1)
wr(sys.argv[2], x + rng.normal(0,0.0015,len(x)))
t = np.arange(48000*3)/48000
tones = np.zeros(len(t))
for f in (1000,10500,13000,17000,20000):
    seg = (t >= [1000,10500,13000,17000,20000].index(f)*0.6) & (t < ([1000,10500,13000,17000,20000].index(f)+1)*0.6)
    tones[seg] = 0.25*np.sin(2*np.pi*f*t[seg])
wr(sys.argv[3], tones)
