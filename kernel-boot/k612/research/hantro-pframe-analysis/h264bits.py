# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Minimal H.264 Annex-B bit tools: parse SPS/PPS and P-slice headers, rewrite ref list modification.
from nal import nals
def unescape(b):
    out=bytearray(); z=0
    for x in b:
        if z>=2 and x==3: z=0; continue
        out.append(x); z = z+1 if x==0 else 0
    return bytes(out)
def escape(b):
    out=bytearray(); z=0
    for x in b:
        if z>=2 and x<=3: out.append(3); z=0
        out.append(x); z = z+1 if x==0 else 0
    return bytes(out)
class R:
    def __init__(s,b): s.b=b; s.p=0
    def u(s,n):
        v=0
        for _ in range(n): v=(v<<1)|((s.b[s.p>>3]>>(7-(s.p&7)))&1); s.p+=1
        return v
    def ue(s):
        z=0
        while s.u(1)==0: z+=1
        return (1<<z)-1+s.u(z)
    def se(s):
        k=s.ue(); return (k+1)//2 if k&1 else -(k//2)
class Wr:
    def __init__(s): s.bits=[]
    def u(s,n,v):
        for i in range(n-1,-1,-1): s.bits.append((v>>i)&1)
    def ue(s,v):
        v+=1; n=v.bit_length(); s.u(n-1,0); s.u(n,v)
    def se(s,v): s.ue(2*v-1 if v>0 else -2*v)
def split(nal):
    k=nal.find(b"\x00\x00\x01")+3
    return nal[:k], nal[k], unescape(nal[k+1:])
def parse_sps(rbsp):
    r=R(rbsp); prof=r.u(8); r.u(8); r.u(8); r.ue()
    if prof in (100,110,122,244,44,83,86,118,128): raise SystemExit("high profile sps not handled")
    d={}
    d['log2_max_frame_num']=r.ue()+4; d['poc_type']=r.ue()
    if d['poc_type']==0: d['log2_max_poc_lsb']=r.ue()+4
    elif d['poc_type']==1: raise SystemExit("poc type 1")
    d['max_num_ref_frames']=r.ue(); d['gaps']=r.u(1)
    d['w']=r.ue()+1; d['h']=r.ue()+1; d['frame_mbs_only']=r.u(1)
    return d
def parse_pps(rbsp):
    r=R(rbsp); d={}
    d['pps_id']=r.ue(); d['sps_id']=r.ue(); d['cabac']=r.u(1); d['bottom_field_pic_order']=r.u(1)
    d['num_slice_groups']=r.ue()+1
    d['ref_l0']=r.ue()+1; d['ref_l1']=r.ue()+1; d['weighted_pred']=r.u(1); d['weighted_bipred']=r.u(2)
    d['qp']=r.se(); d['qs']=r.se(); d['cqp']=r.se(); d['dbf_ctrl']=r.u(1); d['cip']=r.u(1); d['redundant']=r.u(1)
    return d
def slice_header(rbsp, nal_type, nal_ref_idc, sps, pps):
    """Return dict with fields and bit position of ref_pic_list_modification_flag_l0."""
    r=R(rbsp); h={}
    h['first_mb']=r.ue(); h['slice_type']=r.ue()%5; h['pps']=r.ue()
    h['frame_num']=r.u(sps['log2_max_frame_num'])
    if nal_type==5: h['idr_pic_id']=r.ue()
    if sps['poc_type']==0: h['poc_lsb']=r.u(sps['log2_max_poc_lsb'])
    if pps['redundant']: r.ue()
    if h['slice_type'] in (0,3):
        h['override_pos']=r.p
        h['override']=r.u(1)
        if h['override']: h['num_ref_l0']=r.ue()+1
        else: h['num_ref_l0']=pps['ref_l0']
        h['mod_pos']=r.p
        h['mod_flag']=r.u(1)
        if h['mod_flag']:
            cmds=[]
            while True:
                c=r.ue()
                if c==3: break
                cmds.append((c,r.ue()))
            h['mods']=cmds
        h['after_mod_pos']=r.p
    return h,r
