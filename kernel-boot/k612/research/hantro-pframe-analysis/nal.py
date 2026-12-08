# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
import sys
def nals(data):
    i=0; pos=[]
    n=len(data)
    while True:
        j=data.find(b"\x00\x00\x01",i)
        if j<0: break
        s=j-1 if j>0 and data[j-1]==0 else j
        pos.append((s,j+3)); i=j+3
    out=[]
    for k,(s,p) in enumerate(pos):
        e=pos[k+1][0] if k+1<len(pos) else n
        out.append(data[s:e])
    return out
def nal_type(nal):
    k=nal.find(b"\x00\x00\x01")+3
    return nal[k]&0x1f
if __name__=="__main__":
    src,dst,drop=sys.argv[1],sys.argv[2],set(int(x) for x in sys.argv[3].split(","))
    d=open(src,"rb").read(); out=[]; pic=-1
    for nal in nals(d):
        t=nal_type(nal)
        if t in (1,5): pic+=1
        if t in (1,5) and pic in drop: continue
        out.append(nal)
    open(dst,"wb").write(b"".join(out)); print("pictures",pic+1)
