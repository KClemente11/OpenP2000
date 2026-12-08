# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# graft.py IN OUT G SRC : stream = pictures 0..G (in order) + picture SRC's slice renumbered as frame_num G+1
import sys
from nal import nals
from h264bits import *
src,dst,g,s=sys.argv[1],sys.argv[2],int(sys.argv[3]),int(sys.argv[4])
d=open(src,"rb").read(); sps=pps=None; pic=-1; out=[]; srcnal=None
L=nals(d)
for nal in L:
    pre,hdr,rb=split(nal); t=hdr&31
    if t==7: sps=parse_sps(rb)
    if t==8: pps=parse_pps(rb)
    if t in (1,5):
        pic+=1
        if pic==s: srcnal=nal
        if pic<=g: out.append(nal)
    elif pic<g: out.append(nal)
pre,hdr,rb=split(srcnal)
def bits_of(b): return [(x>>(7-i))&1 for x in b for i in range(8)]
b=bits_of(rb); rr=R(rb); rr.ue(); rr.ue(); rr.ue(); p=rr.p; n=sps['log2_max_frame_num']
fn=(g+1-((g//30)*30)) % (1<<n)   # frame_num restarts at each IDR (GOP 30)
b=b[:p]+[(fn>>(n-1-i))&1 for i in range(n)]+b[p+n:]
nrb=bytes(int("".join(map(str,b[i:i+8])),2) for i in range(0,len(b),8))
out.append(pre+bytes([hdr])+escape(nrb))
open(dst,"wb").write(b"".join(out))
