# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
import sys
from collections import Counter
W,H=1280,480;F=W*H*3//2;REC=1075232
L=__import__("os").path.dirname(__import__("os").path.abspath(__file__)) + "/../../../build/k612/logs/"
raw=open(L+"hantro-first45.raw","rb").read(); ref=open(L+"ref-first45.nv12","rb").read()
t=int(sys.argv[1]); h=raw[t*REC:t*REC+F]; r=ref[t*F:(t+1)*F]
cands={n:open(n,"rb").read()[-F:] for n in sys.argv[2:]}
def eq(a,b,mx,my):
    return all(a[(my*16+y)*W+mx*16:(my*16+y)*W+mx*16+16]==b[(my*16+y)*W+mx*16:(my*16+y)*W+mx*16+16] for y in range(16))
c=Counter(); rows=[]
for my in range(30):
    line=""
    for mx in range(80):
        if eq(h,r,mx,my): line+="."; c['correct']+=1; continue
        hit=[n for n in cands if eq(h,cands[n],mx,my)]
        if hit: line+=str(list(cands).index(hit[0])); c[hit[0]]+=1
        else: line+="X"; c['none']+=1
    rows.append(line)
print("\n".join(rows)); print(c)
