# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
import sys
L=__import__("os").path.dirname(__import__("os").path.abspath(__file__)) + "/../../../build/k612/logs/"
W,H=1280,480; F=W*H*3//2; REC=1075232
raw=open(L+"hantro-first45.raw","rb").read(); ref=open(L+"ref-first45.nv12","rb").read()
hf=lambda i: raw[i*REC:i*REC+F]; rf=lambda i: ref[i*F:(i+1)*F]
def mbeq(a,b,mx,my):
    for y in range(16):
        o=(my*16+y)*W+mx*16
        if a[o:o+16]!=b[o:o+16]: return False
    return True
f=int(sys.argv[1])
h=hf(f); r=rf(f); rp=rf(f-1)
for my in range(30):
    line=""
    for mx in range(80):
        ok=mbeq(h,r,mx,my); moving=not mbeq(r,rp,mx,my)
        if ok: line+= "." if not moving else "o"
        else:
            # equal to some earlier correct frame at same pos?
            k=next((k for k in range(1,f+1) if mbeq(h,rf(f-k),mx,my)),0)
            line+= str(k) if k else ("X" if moving else "S")
    print(line)
