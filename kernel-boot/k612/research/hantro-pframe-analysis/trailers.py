# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
import zlib
L=__import__("os").path.dirname(__import__("os").path.abspath(__file__)) + "/../../../build/k612/logs/"
W,H=1280,480; F=W*H*3//2; REC=1075232
for name in ["hantro-first45.raw","hantro-first4.raw"]:
    raw=open(L+name,"rb").read(); n=len(raw)//REC
    ids={}; seq=[]
    for i in range(n):
        t=raw[i*REC+F:(i+1)*REC]
        c=zlib.crc32(t)
        if c not in ids: ids[c]=len(ids)
        z=t.count(0)
        seq.append((i,ids[c],"%08x"%c,z, t[:16].hex()))
    print(name, n, "distinct trailers", len(ids))
    for s in seq: print(*s)
