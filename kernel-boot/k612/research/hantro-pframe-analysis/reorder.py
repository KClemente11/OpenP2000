# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# reorder.py IN OUT PIC CMDS  e.g. CMDS="0:1,1:0" -> list modification commands (idc:abs_diff_pic_num_minus1)
import sys
from nal import nals
from h264bits import *
src,dst,target,cmds=sys.argv[1],sys.argv[2],int(sys.argv[3]),sys.argv[4]
cmds=[tuple(int(v) for v in c.split(":")) for c in cmds.split(",")]
d=open(src,"rb").read(); out=[]; sps=pps=None; pic=-1
def bits_of(b): return [(x>>(7-i))&1 for x in b for i in range(8)]
for nal in nals(d):
    pre,hdr,rb=split(nal); t=hdr&31
    if t==7: sps=parse_sps(rb)
    if t==8: pps=parse_pps(rb)
    if t in (1,5):
        pic+=1
        if pic==target:
            h,r=slice_header(rb,t,(hdr>>5)&3,sps,pps)
            assert h['mod_flag']==0
            b=bits_of(rb)
            last=max(i for i,v in enumerate(b) if v)  # rbsp stop bit
            w=Wr(); w.u(1,1)
            for c,a in cmds: w.ue(c); w.ue(a)
            w.ue(3)
            nb=b[:h['mod_pos']]+w.bits+b[h['mod_pos']+1:last+1]
            while len(nb)%8: nb.append(0)
            nrb=bytes(int("".join(map(str,nb[i:i+8])),2) for i in range(0,len(nb),8))
            nal=pre+bytes([hdr])+escape(nrb)
            print("rewrote picture",pic,h)
    out.append(nal)
open(dst,"wb").write(b"".join(out))
