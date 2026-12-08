# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# skipframe.py IN OUT PIC[,PIC..] : replace the given P pictures by all-P_Skip slices (exact copy of refIdx0)
import sys
from nal import nals
from h264bits import *
src,dst=sys.argv[1],sys.argv[2]; targets=set(int(x) for x in sys.argv[3].split(","))
d=open(src,"rb").read(); out=[]; sps=pps=None; pic=-1
def bits_of(b): return [(x>>(7-i))&1 for x in b for i in range(8)]
for nal in nals(d):
    pre,hdr,rb=split(nal); t=hdr&31
    if t==7: sps=parse_sps(rb)
    if t==8: pps=parse_pps(rb)
    if t in (1,5):
        pic+=1
        if pic in targets:
            h,r=slice_header(rb,t,(hdr>>5)&3,sps,pps)
            assert h['slice_type']==0 and h['mod_flag']==0 and not pps['weighted_pred'] and not pps['cabac']
            if (hdr>>5)&3:
                amm=r.u(1); assert amm==0
            r.se()
            if pps['dbf_ctrl']:
                idc=r.ue()
                if idc!=1: r.se(); r.se()
            b=bits_of(rb)[:r.p]
            w=Wr(); w.ue(sps['w']*sps['h']); w.u(1,1)
            nb=b+w.bits
            while len(nb)%8: nb.append(0)
            nrb=bytes(int("".join(map(str,nb[i:i+8])),2) for i in range(0,len(nb),8))
            nal=pre+bytes([hdr])+escape(nrb)
    out.append(nal)
open(dst,"wb").write(b"".join(out))
