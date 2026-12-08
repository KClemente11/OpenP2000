#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""check-ubi.py - offline structural check of a UBI image for the P2000 rootfs partition (mtd6).

    check-ubi.py IMAGE [--stock STOCK_ROOTFS_IMG] [--payload FILE] [--volume NAME]
                       [--skip-check | --no-skip-check] [--kmod-id ID]... [--max-pebs N] [--json OUT]

Parses every PEB of IMAGE (EC header, VID header), both copies of the volume table
and every record's CRC, and the data of each volume. For a static volume it checks
used_ebs, data_size and data_crc of every LEB, that bytes after the data are 0xFF,
and (with --payload) that the reassembled volume equals FILE byte for byte.
The geometry fields (EC/VID offsets, UBI version, PEB/LEB size, layout volume, record
count) are always compared one by one with STOCK_GEOMETRY below, the values measured on
the vendor's own rootfs.img, and a difference is a failure: no vendor file is needed.
With --stock (optional, a rootfs.img the user supplies) the same fields are also read
from that image and compared, with the new image and with the recorded values. With --kmod-id (repeatable), the volume must be a squashfs
holding usr/lib/p2000-kmod/<ID>/ with p2000-kernel-id and the four module groups (bt i2c
audio media): the module tree a NAND install kernel with that id loads (the directory
tables are read here; zstd needs Python 3.14's compression.zstd or the zstd command, gzip
and xz are in the standard library). Exit status: number of failed checks (0 = all good).

Geometry of mtd6 (docs: kernel-boot/k612/research/nand-driver-port.md, section on UBI):
PEB 131072, min I/O 2048, no sub-page writes (VID header at 2048, data at 4096),
LEB 126976, 848 PEBs in the partition. Pure Python 3, no third-party modules.

--max-pebs N (default 848) caps the image and the volumes' reserved PEBs at N PEBs instead
of the stock 848: OUR root images are built and installed with --max-pebs 688 (ROOT_CAP_PEBS),
so that the last 160 PEBs of mtd6 stay free for the p2000-addon partition that ark_nand_ro
splits off (research/ota-updates.md, option A3). With 688 the hard limit for the volumes is
684 PEBs and, with the 6.12 default bad-block reserve of 20, 664 LEBs for the root volume.
"""
import argparse
import hashlib
import json
import lzma
import shutil
import struct
import subprocess
import sys
import zlib

PEB = 131072
MIN_IO = 2048
VID_OFF = 2048
DATA_OFF = 4096
LEB = PEB - DATA_OFF
PART_PEBS = 848
# Our root's cap with the p2000-addon split (rootfs 0x5a0000 + 688 PEBs, addon = the last 160).
ROOT_CAP_PEBS = 688
EC_MAGIC = b"UBI#"
VID_MAGIC = b"UBI!"
LAYOUT_VOL_ID = 0x7FFFEFFF
LAYOUT_LEBS = 2
VTBL_REC = 172
MAX_VOLS = 128
FLG_AUTORESIZE = 0x01
FLG_SKIP_CHECK = 0x02
# UBI reserves these PEBs besides the volumes (drivers/mtd/ubi: layout 2, WL 1, EBA 1).
UBI_FIXED_RSVD = LAYOUT_LEBS + 1 + 1
# Bad-block reserve with the kernel default CONFIG_MTD_UBI_BEB_LIMIT=20 per 1024 PEBs of the
# whole chip (1024 blocks of 128 KiB = 128 MiB): 20. The 3.4 stock kernel reserved 8.
BEB_DEFAULT = 20
BEB_STOCK = 8
# The UBI geometry of the vendor image for mtd6, as summary() reports it. Measured
# 2026-12-06 with this script (--stock) on rootfs.img of the vendor update package
# v20221121 (the package kernel-boot/build.sh pins by SHA-256 f0f67009...2adc); that image
# is 100,925,440 bytes = 770 PEBs with one record, 'rootfs', dynamic, reserved_pebs 768,
# flags 0x01 (autoresize). The 2026-11 NAND dumps of the unit agree (research/
# nand-driver-port.md). A new image must match every field.
STOCK_GEOMETRY = {
    "ec.version": [1],
    "ec.vid_hdr_offset": [2048],
    "ec.data_offset": [4096],
    "peb_size": 131072,
    "leb_size": 126976,
    "layout.lebs": [0, 1],
    "layout.vol_type": [1],
    "layout.compat": [5],
    "layout.pnums": [0, 1],
    "vtbl.records": 128,
    "vid.version": [1],
    "image_seq_count": 1,
}
GEOMETRY_KEYS = ("ec.version", "ec.vid_hdr_offset", "ec.data_offset", "peb_size", "leb_size", "layout.lebs",
                 "layout.vol_type", "layout.compat", "layout.pnums", "vtbl.records", "vid.version", "image_seq_count")


def ubi_crc(b):
    # UBI: crc32(UBI_CRC32_INIT=0xFFFFFFFF, ...) without the final inversion
    return zlib.crc32(b) ^ 0xFFFFFFFF


class Report:
    def __init__(self):
        self.fail = 0
        self.lines = []

    def ok(self, msg):
        self.lines.append("ok    " + msg)
        print("ok    " + msg)

    def bad(self, msg):
        self.fail += 1
        self.lines.append("FAIL  " + msg)
        print("FAIL  " + msg)

    def info(self, msg):
        print("      " + msg)

    def check(self, cond, msg):
        (self.ok if cond else self.bad)(msg)
        return cond


def parse_ec(b):
    if b[:4] == b"\xff" * 4 and b[:64] == b"\xff" * 64:
        return None
    magic, ver, ec, vid, data, seq, crc = struct.unpack(">4sB3xQIII32xI", b[:64])
    return dict(magic=magic, version=ver, ec=ec, vid_hdr_offset=vid, data_offset=data,
                image_seq=seq, hdr_crc=crc, crc_ok=(ubi_crc(b[:60]) == crc))


def parse_vid(b):
    if b[:64] == b"\xff" * 64:
        return None
    (magic, ver, vol_type, copy_flag, compat, vol_id, lnum, data_size, used_ebs, data_pad,
     data_crc, sqnum, crc) = struct.unpack(">4sBBBBII4xIIII4xQ12xI", b[:64])
    return dict(magic=magic, version=ver, vol_type=vol_type, copy_flag=copy_flag, compat=compat,
                vol_id=vol_id, lnum=lnum, data_size=data_size, used_ebs=used_ebs,
                data_pad=data_pad, data_crc=data_crc, sqnum=sqnum, hdr_crc=crc,
                crc_ok=(ubi_crc(b[:60]) == crc))


def parse_vtbl(leb):
    recs = []
    n = min(MAX_VOLS, len(leb) // VTBL_REC)
    for i in range(n):
        r = leb[i * VTBL_REC:(i + 1) * VTBL_REC]
        rsv, align, pad, vtype, upd, nlen = struct.unpack(">IIIBBH", r[:16])
        name = r[16:16 + 128]
        flags = r[144]
        crc = struct.unpack(">I", r[168:172])[0]
        recs.append(dict(index=i, reserved_pebs=rsv, alignment=align, data_pad=pad, vol_type=vtype,
                         upd_marker=upd, name_len=nlen, name=name[:nlen].decode("latin-1"),
                         name_raw=name, flags=flags, crc=crc, crc_ok=(ubi_crc(r[:168]) == crc),
                         empty=(r[:168] == b"\0" * 168)))
    return recs


def scan(path):
    data = open(path, "rb").read()
    pebs = []
    for i in range(len(data) // PEB):
        p = data[i * PEB:(i + 1) * PEB]
        ec = parse_ec(p)
        vid = None
        if ec and ec["crc_ok"]:
            vid = parse_vid(p[ec["vid_hdr_offset"]:ec["vid_hdr_offset"] + 64])
        pebs.append(dict(pnum=i, ec=ec, vid=vid, raw=p))
    return data, pebs


def summary(pebs):
    """Geometry fields as UBI sees them, for the field-by-field comparison."""
    ecs = [p["ec"] for p in pebs if p["ec"]]
    s = {}
    for k in ("version", "vid_hdr_offset", "data_offset"):
        s["ec." + k] = sorted({e[k] for e in ecs})
    s["image_seq_count"] = len({e["image_seq"] for e in ecs})
    s["peb_size"] = PEB
    s["leb_size"] = PEB - (ecs[0]["data_offset"] if ecs else DATA_OFF)
    lay = [p for p in pebs if p["vid"] and p["vid"]["vol_id"] == LAYOUT_VOL_ID]
    s["layout.lebs"] = sorted(p["vid"]["lnum"] for p in lay)
    s["layout.vol_type"] = sorted({p["vid"]["vol_type"] for p in lay})
    s["layout.compat"] = sorted({p["vid"]["compat"] for p in lay})
    s["layout.pnums"] = sorted(p["pnum"] for p in lay)
    if lay:
        e = lay[0]["ec"]
        leb = lay[0]["raw"][e["data_offset"]:]
        s["vtbl.records"] = min(MAX_VOLS, len(leb) // VTBL_REC)
    s["vid.version"] = sorted({p["vid"]["version"] for p in pebs if p["vid"]})
    return s


def _unzstd(b):
    try:
        from compression import zstd  # Python 3.14
        return zstd.decompress(b)
    except ImportError:
        pass
    z = shutil.which("zstd")
    if not z:
        raise RuntimeError("no zstd decompressor (Python 3.14 compression.zstd or the zstd command)")
    return subprocess.run([z, "-d", "-q", "-c"], input=b, capture_output=True, check=True).stdout


class Squash:
    """The directory tables of a squashfs 4.0 image (no file data is read)."""
    COMP = {1: "gzip", 4: "xz", 6: "zstd"}

    def __init__(self, img):
        self.d = img
        sb = struct.unpack_from("<IIIIIHHHHHHQQQQQQQQ", img, 0)
        (magic, self.inodes, _mtime, self.block_size, _frags, comp, _blog, _flags, _ids, vmaj, vmin,
         self.root, self.bytes_used, id_t, xattr_t, ino_t, dir_t, frag_t, exp_t) = sb
        if magic != 0x73717368 or (vmaj, vmin) != (4, 0):
            raise ValueError("not a squashfs 4.0 image")
        if comp not in self.COMP:
            raise ValueError("compressor id %d not supported here" % comp)
        self.comp = comp
        ends = [t for t in (frag_t, exp_t, id_t, xattr_t) if t != 0xFFFFFFFFFFFFFFFF and t > dir_t]
        self.ino = self._table(ino_t, dir_t)
        self.dir = self._table(dir_t, min(ends) if ends else self.bytes_used)

    def _dec(self, b):
        if self.comp == 1:
            return zlib.decompress(b)
        if self.comp == 4:
            return lzma.decompress(b)
        return _unzstd(b)

    def _table(self, start, end):
        """Decompress the metadata blocks from start to end: (bytes, {block offset: position})."""
        out, where, pos = bytearray(), {}, start
        while pos < end:
            hdr = struct.unpack_from("<H", self.d, pos)[0]
            n = hdr & 0x7FFF
            blk = self.d[pos + 2:pos + 2 + n]
            where[pos - start] = len(out)
            out += blk if hdr & 0x8000 else self._dec(blk)
            pos += 2 + n
        return bytes(out), where

    def _inode(self, ref):
        data, where = self.ino
        p = where[ref >> 16] + (ref & 0xFFFF)
        t = struct.unpack_from("<H", data, p)[0]
        if t == 1:
            start, _nl, size, off, _par = struct.unpack_from("<IIHHI", data, p + 16)
        elif t == 8:
            _nl, size, start, _par, _ic, off, _x = struct.unpack_from("<IIIIHHI", data, p + 16)
        else:
            return t, None
        return t, (start, off, size)

    def listdir(self, ref):
        """{name: (type, inode ref)} of the directory with inode reference ref."""
        t, loc = self._inode(ref)
        if loc is None:
            raise NotADirectoryError
        start, off, size = loc
        data, where = self.dir
        p = where[start] + off
        end, out = p + size - 3, {}
        while p < end:
            count, blk, _base = struct.unpack_from("<III", data, p)
            p += 12
            for _ in range(count + 1):
                eoff, _delta, etype, nsz = struct.unpack_from("<HhHH", data, p)
                name = data[p + 8:p + 9 + nsz].decode("utf-8", "replace")
                out[name] = (etype, (blk << 16) | eoff)
                p += 9 + nsz
        return out

    def lookup(self, path):
        """(type, ref) of path ('a/b/c'), None if it is missing; type 1 = directory, 2 = file."""
        cur = (1, self.root)
        for part in [x for x in path.split("/") if x]:
            if cur[0] not in (1, 8):
                return None
            ent = self.listdir(cur[1]).get(part)
            if ent is None:
                return None
            cur = ent
        return cur


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("image")
    ap.add_argument("--stock")
    ap.add_argument("--payload")
    ap.add_argument("--volume", default="rootfs")
    g = ap.add_mutually_exclusive_group()
    g.add_argument("--skip-check", dest="skip", action="store_true", default=None)
    g.add_argument("--no-skip-check", dest="skip", action="store_false")
    ap.add_argument("--kmod-id", action="append", default=[])
    ap.add_argument("--max-pebs", type=int, default=PART_PEBS)
    ap.add_argument("--json")
    a = ap.parse_args()
    R = Report()
    if not 0 < a.max_pebs <= PART_PEBS:
        sys.exit("--max-pebs must be 1..%d" % PART_PEBS)
    cap = a.max_pebs

    data, pebs = scan(a.image)
    n = len(pebs)
    print("== %s: %d bytes, %d PEBs" % (a.image, len(data), n))
    R.check(len(data) % PEB == 0, "image size is a whole number of 131072-byte PEBs")
    R.check(0 < n <= cap, "image fits mtd6%s: %d of %d PEBs" % ("" if cap == PART_PEBS else " below the addon cap", n, cap))

    print("== EC headers")
    noec = [p["pnum"] for p in pebs if not p["ec"]]
    R.check(not noec, "every PEB has an EC header (%d without)" % len(noec))
    ecs = [p["ec"] for p in pebs if p["ec"]]
    R.check(all(e["magic"] == EC_MAGIC for e in ecs), "EC magic UBI#")
    R.check(all(e["crc_ok"] for e in ecs), "EC header CRC on every PEB")
    R.check({e["version"] for e in ecs} == {1}, "UBI version 1")
    R.check({e["vid_hdr_offset"] for e in ecs} == {VID_OFF}, "vid_hdr_offset 2048 everywhere")
    R.check({e["data_offset"] for e in ecs} == {DATA_OFF}, "data_offset 4096 everywhere (LEB 126976)")
    seqs = {e["image_seq"] for e in ecs}
    R.check(len(seqs) == 1, "one image_seq (%s)" % ",".join("0x%08x" % s for s in sorted(seqs)))
    R.info("erase counters: min %d max %d" % (min(e["ec"] for e in ecs), max(e["ec"] for e in ecs)))
    pad_bad = [p["pnum"] for p in pebs if p["ec"] and p["raw"][64:VID_OFF] != b"\xff" * (VID_OFF - 64)]
    R.check(not pad_bad, "bytes 64..2047 of every PEB are 0xFF (EC header page padding)")

    print("== VID headers")
    vids = [p for p in pebs if p["vid"]]
    R.check(all(p["vid"]["magic"] == VID_MAGIC for p in vids), "VID magic UBI!")
    R.check(all(p["vid"]["crc_ok"] for p in vids), "VID header CRC on every mapped PEB")
    free = [p["pnum"] for p in pebs if p["ec"] and not p["vid"]]
    R.info("%d mapped PEBs, %d PEBs with an EC header but no VID header (free)" % (len(vids), len(free)))
    vpad_bad = [p["pnum"] for p in vids if p["raw"][VID_OFF + 64:DATA_OFF] != b"\xff" * (DATA_OFF - VID_OFF - 64)]
    R.check(not vpad_bad, "bytes after the VID header up to 4096 are 0xFF")
    sq = [p["vid"]["sqnum"] for p in vids]
    # ubinize (and the vendor's image) give every VID header sqnum 0; UBI compares sqnum only
    # between two copies of the same LEB, and each LEB is mapped once (next check).
    R.info("sqnum values: %s" % sorted(set(sq))[:4])
    seen = {}
    dup = []
    for p in vids:
        k = (p["vid"]["vol_id"], p["vid"]["lnum"])
        if k in seen:
            dup.append(k)
        seen[k] = p
    R.check(not dup, "each (volume, LEB) mapped once")

    print("== volume table (layout volume)")
    lay = sorted([p for p in vids if p["vid"]["vol_id"] == LAYOUT_VOL_ID], key=lambda p: p["vid"]["lnum"])
    R.check([p["vid"]["lnum"] for p in lay] == [0, 1], "layout volume: LEB 0 and 1 present")
    R.check(all(p["vid"]["vol_type"] == 1 and p["vid"]["compat"] == 5 for p in lay),
            "layout volume dynamic, compat REJECT (5)")
    tables = [p["raw"][DATA_OFF:] for p in lay]
    vt = [parse_vtbl(t) for t in tables]
    if len(vt) == 2:
        R.check(tables[0][:MAX_VOLS * VTBL_REC] == tables[1][:MAX_VOLS * VTBL_REC], "both volume-table copies identical")
    recs = vt[0] if vt else []
    R.check(len(recs) == MAX_VOLS, "%d volume-table records" % len(recs))
    R.check(all(r["crc_ok"] for t in vt for r in t), "CRC of every record in both copies")
    used = [r for r in recs if not r["empty"]]
    R.check(all(r["reserved_pebs"] == 0 for r in recs if r["empty"]), "empty records are zero with a valid CRC")
    for r in used:
        R.info("record %d: name '%s', %s, reserved_pebs %d, alignment %d, data_pad %d, flags 0x%02x, upd_marker %d"
               % (r["index"], r["name"], {1: "dynamic", 2: "static"}.get(r["vol_type"], r["vol_type"]),
                  r["reserved_pebs"], r["alignment"], r["data_pad"], r["flags"], r["upd_marker"]))
        R.check(r["name_raw"][r["name_len"]:] == b"\0" * (128 - r["name_len"]), "record %d: name NUL-padded" % r["index"])
        R.check(r["upd_marker"] == 0, "record %d: no update marker" % r["index"])
    total_rsvd = sum(r["reserved_pebs"] for r in used)
    for label, beb in (("6.12 default bad-block reserve 20", BEB_DEFAULT), ("stock reserve 8", BEB_STOCK)):
        avail = cap - UBI_FIXED_RSVD - beb
        R.info("volumes reserve %d PEBs; with the %s: %d available, %d to spare" % (total_rsvd, label, avail, avail - total_rsvd))
    R.check(total_rsvd <= cap - UBI_FIXED_RSVD, "reserved PEBs within the hard limit %d (%d - layout 2 - WL 1 - EBA 1)"
            % (cap - UBI_FIXED_RSVD, cap))

    print("== volume data")
    result = {}
    for r in used:
        vid_id = r["index"]
        lebs = sorted([p for p in vids if p["vid"]["vol_id"] == vid_id], key=lambda p: p["vid"]["lnum"])
        R.check(len(lebs) <= r["reserved_pebs"], "volume %d: %d mapped LEBs <= reserved %d" % (vid_id, len(lebs), r["reserved_pebs"]))
        R.check(all(p["vid"]["vol_type"] == r["vol_type"] for p in lebs), "volume %d: VID vol_type matches the record" % vid_id)
        R.check(all(p["vid"]["data_pad"] == r["data_pad"] for p in lebs), "volume %d: VID data_pad matches the record" % vid_id)
        if r["vol_type"] != 2:
            R.info("volume %d is dynamic: no data CRC to check" % vid_id)
            result[r["name"]] = dict(type="dynamic", mapped=len(lebs), reserved=r["reserved_pebs"])
            continue
        used_ebs = {p["vid"]["used_ebs"] for p in lebs}
        R.check(len(used_ebs) == 1, "volume %d: one used_ebs value (%s)" % (vid_id, sorted(used_ebs)))
        ue = min(used_ebs) if used_ebs else 0
        R.check([p["vid"]["lnum"] for p in lebs] == list(range(ue)), "volume %d: LEBs 0..%d present, contiguous" % (vid_id, ue - 1))
        R.check(ue <= r["reserved_pebs"], "volume %d: used_ebs %d <= reserved_pebs %d" % (vid_id, ue, r["reserved_pebs"]))
        crc_bad, size_bad, tail_bad = [], [], []
        out = bytearray()
        for i, p in enumerate(lebs):
            v = p["vid"]
            ds = v["data_size"]
            if (i < ue - 1 and ds != LEB - r["data_pad"]) or ds == 0 or ds > LEB:
                size_bad.append(v["lnum"])
            d = p["raw"][DATA_OFF:DATA_OFF + ds]
            if ubi_crc(d) != v["data_crc"]:
                crc_bad.append(v["lnum"])
            # ubinize pads the last LEB to the min. I/O unit with 0xFF; the rest of the PEB is 0xFF too
            if p["raw"][DATA_OFF + ds:] != b"\xff" * (PEB - DATA_OFF - ds):
                tail_bad.append(v["lnum"])
            out += d
        R.check(not size_bad, "volume %d: data_size full on every LEB but the last (bad: %s)" % (vid_id, size_bad[:5]))
        R.check(not crc_bad, "volume %d: data_crc of all %d LEBs" % (vid_id, len(lebs)))
        R.check(not tail_bad, "volume %d: bytes after the data are 0xFF in every LEB" % vid_id)
        sha = hashlib.sha256(out).hexdigest()
        R.info("volume %d '%s': %d bytes of data, sha256 %s" % (vid_id, r["name"], len(out), sha))
        result[r["name"]] = dict(type="static", used_ebs=ue, reserved=r["reserved_pebs"], bytes=len(out), sha256=sha,
                                 flags=r["flags"])
        if a.payload and r["name"] == a.volume:
            pl = open(a.payload, "rb").read()
            R.check(bytes(out) == pl, "volume '%s' equals %s byte for byte (%d bytes)" % (a.volume, a.payload, len(pl)))
        if a.kmod_id and r["name"] == a.volume:
            try:
                sq = Squash(bytes(out))
                R.check(sq.bytes_used <= len(out), "volume '%s' is a squashfs 4.0 (%s), %d bytes used"
                        % (a.volume, Squash.COMP[sq.comp], sq.bytes_used))
                kd = sq.lookup("usr/lib/p2000-kmod")
                have = sorted(sq.listdir(kd[1])) if kd and kd[0] in (1, 8) else []
                R.info("usr/lib/p2000-kmod/ holds the kernel ids: %s" % (" ".join(have) or "none"))
                for kid in a.kmod_id:
                    base = "usr/lib/p2000-kmod/%s" % kid
                    parts = ["p2000-kernel-id"] + ["%s/%s" % (g, f) for g in ("bt", "i2c", "audio", "media")
                                                   for f in ("load-order.txt", "SHA256SUMS")]
                    miss = [x for x in parts if sq.lookup(base + "/" + x) is None]
                    R.check(kid in have and not miss, "module tree for kernel id %s: %s" % (
                        kid, "present (p2000-kernel-id, bt i2c audio media with load-order.txt and SHA256SUMS)"
                        if kid in have and not miss else "MISSING (%s)" % (", ".join(miss[:4]) if kid in have else "no directory")))
            except (ValueError, RuntimeError, KeyError, struct.error, NotADirectoryError, lzma.LZMAError, zlib.error,
                    subprocess.CalledProcessError) as e:
                R.check(False, "volume '%s': squashfs directory tables readable (%s)" % (a.volume, e))
    if a.kmod_id and not any(r["name"] == a.volume and r["vol_type"] == 2 for r in used):
        R.check(False, "--kmod-id: no static volume '%s'" % a.volume)
    if a.payload or a.skip is not None or a.kmod_id:
        tgt = [r for r in used if r["name"] == a.volume]
        R.check(len(tgt) == 1 and tgt[0]["index"] == 0, "volume '%s' exists as volume id 0" % a.volume)
        if tgt:
            t = tgt[0]
            R.check(t["vol_type"] == 2 and t["alignment"] == 1 and t["data_pad"] == 0,
                    "volume '%s': static, alignment 1, data_pad 0" % a.volume)
            R.check(not (t["flags"] & FLG_AUTORESIZE), "volume '%s': no autoresize flag (static volume)" % a.volume)
            if a.skip is not None:
                R.check(bool(t["flags"] & FLG_SKIP_CHECK) == a.skip, "volume '%s': skip-check flag %s"
                        % (a.volume, "set" if a.skip else "clear"))
        R.check(len(used) == 1, "exactly one volume")

    print("== geometry compared with the recorded stock geometry (STOCK_GEOMETRY)")
    s_new = summary(pebs)
    for k in GEOMETRY_KEYS:
        R.check(s_new.get(k) == STOCK_GEOMETRY[k], "%-18s new %-14s stock %s" % (k, s_new.get(k), STOCK_GEOMETRY[k]))

    if a.stock:
        print("== geometry compared with the stock image %s" % a.stock)
        sdata, spebs = scan(a.stock)
        s_old = summary(spebs)
        for k in GEOMETRY_KEYS:
            R.check(s_new.get(k) == s_old.get(k), "%-18s new %-14s stock image %s" % (k, s_new.get(k), s_old.get(k)))
        R.check(all(s_old.get(k) == STOCK_GEOMETRY[k] for k in GEOMETRY_KEYS), "the stock image has the recorded stock geometry")
        R.check(len(sdata) % PEB == 0 and len(sdata) // PEB <= PART_PEBS, "stock image is also whole PEBs within 848")
        so = [r for r in parse_vtbl(spebs[[p["pnum"] for p in spebs if p["vid"] and p["vid"]["vol_id"] == LAYOUT_VOL_ID][0]]["raw"][DATA_OFF:]) if not r["empty"]]
        for r in so:
            R.info("stock record %d: '%s', %s, reserved_pebs %d, flags 0x%02x (differences in name/type/size are intended)"
                   % (r["index"], r["name"], {1: "dynamic", 2: "static"}.get(r["vol_type"]), r["reserved_pebs"], r["flags"]))
        R.info("stock: %d bytes = %d PEBs; new: %d bytes = %d PEBs" % (len(sdata), len(sdata) // PEB, len(data), n))

    print("FAILED CHECKS: %d" % R.fail)
    if a.json:
        with open(a.json, "w") as f:
            json.dump(dict(image=a.image, bytes=len(data), pebs=n, failed=R.fail, volumes=result,
                           checks=R.lines), f, indent=1)
    return min(R.fail, 125)


if __name__ == "__main__":
    sys.exit(main())
