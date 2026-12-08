# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# usage: analyse.py OUTDIR   (numbers for research/call-mic-sharp.md)
import sys, os, wave, numpy as np
from scipy.signal import welch, resample_poly
d = sys.argv[1]
def rd(n):
    w = wave.open(os.path.join(d,n+".wav")); x = np.frombuffer(w.readframes(w.getnframes()),dtype="<i2").astype(float)/32768
    return x.reshape(-1,w.getnchannels())[:,0], w.getframerate()   # channel 0 = the microphone (L)
def bands(x, fs=16000):
    f,p = welch(x, fs, nperseg=1024)
    e = lambda a,b: p[(f>=a)&(f<b)].sum()
    tot = e(100,8000)
    return {k: 10*np.log10(e(a,b)/tot+1e-12) for k,(a,b) in {"<1k":(100,1000),"1-2k":(1000,2000),"2-4k":(2000,4000),"4-6k":(4000,6000),"6-8k":(6000,8000)}.items()}
ref48,_ = rd("src48")
ref = resample_poly(ref48[:,None].T[0], 1, 3)  # ideal 16 kHz reference (scipy polyphase, high quality)
n = min(len(ref), 10**9)
print("%-26s %s   rms_dBFS  HF(4-8k)/LF(<2k) dB" % ("variant", "  ".join("%6s"%k for k in bands(ref))))
def line(name, x):
    b = bands(x); rms = 20*np.log10(np.sqrt(np.mean(x**2))+1e-9)
    hf = 10*np.log10(sum(10**(b[k]/10) for k in ("4-6k","6-8k"))/sum(10**(b[k]/10) for k in ("<1k","1-2k")))
    print("%-26s %s   %7.1f  %7.2f" % (name, "  ".join("%6.1f"%b[k] for k in b), rms, hf))
line("ideal 16k reference", ref)
for q in (0,1,4,10): line("gst audioresample q%d"%q, rd("rs_q%d"%q)[0])
for q in (0,2,4,8):
    if os.path.exists(os.path.join(d,"pw_rs_q%d.wav"%q)): line("pipewire resample q%d"%q, rd("pw_rs_q%d"%q)[0])
for n_ in sorted(f[:-4] for f in os.listdir(d) if f.startswith("opus_")): line(n_, rd(n_)[0])
def alias_table(prefix, qs, title):
    print("\n" + title)
    print("tone    expected alias  " + "  ".join("q%-2d" % q for q in qs))
    segs = [1000,10500,13000,17000,20000]; res = {}
    for q in qs:
        x,_ = rd("%s_q%d"%(prefix,q)); out=[]
        for i,f in enumerate(segs):
            s_ = x[int((i*0.6+0.1)*16000):int((i*0.6+0.5)*16000)]
            sp = np.abs(np.fft.rfft(s_*np.hanning(len(s_))))
            out.append(20*np.log10(sp.max()+1e-9))
        res[q]=out
    for i,f in enumerate(segs):
        print("%5d   %7.0f Hz     " % (f, abs(((f+8000)%16000)-8000)) + "  ".join(("%+5.0f" % (res[q][i]-res[qs[0]][0])) if res[q][i] > -100 else " <-96" for q in qs))   # exact digital zero = below S16 resolution
alias_table("tone",(0,1,4,10),"alias test, GStreamer audioresample: 48 kHz tone -> 16 kHz, strongest component per 0.6 s segment, dB re the 1 kHz tone")
if os.path.exists(os.path.join(d,"pw_tone_q0.wav")):
    alias_table("pw_tone",(0,2,4,8),"alias test, PipeWire native resampler (spa-resample), same tones")
