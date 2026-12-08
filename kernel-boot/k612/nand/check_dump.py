#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Offline checks of P2000 NAND partition images (corrected data, no OOB).

  check_dump.py REFDIR                      verify what can be verified offline
  check_dump.py REFDIR --manifest OUT.json  also write per-block SHA-256
  check_dump.py REFDIR --compare OTHERDIR   block-by-block compare of a second
                                            dump (e.g. read through the 6.12
                                            driver) against REFDIR
  check_dump.py REFDIR --vendor-zip ZIP     also compare with the vendor package

REFDIR holds mtdN.bin or mtdN.<tag>.bin files as read from /dev/mtdNro.
The output is hashes, counts and geometry only: no partition content is
printed, so the report can go into the repository. The images cannot.

Standard library only. Exit status 0 if every check passed, 1 otherwise.
"""
import argparse
import binascii
import glob
import hashlib
import json
import os
import struct
import sys
import zipfile

PAGE = 2048
BLOCK = 131072

# /proc/mtd of the unit, 2026-11-23 (stock 3.4), and U-Boot's mtdparts.
PARTS = [
    ("S-Loader", 0x20000), ("U-boot", 0x80000), ("U-boot_back", 0x80000),
    ("U-boot-Env", 0x40000), ("arkdata", 0x40000), ("kernel", 0x400000),
    ("rootfs", 0x6A00000), ("userdata", 0x600000), ("bootlogo", 0x80000),
    ("bootanimation", 0x300000), ("reversingtrack", 0x300000),
    ("Unicode", 0x40000),
]
# The unit's numbers for ubi0 (sysfs, stock 3.4, 2026-11-23).
UNIT_UBI0 = dict(pebs=848, leb=126976, vid_off=2048, data_off=4096,
                 reserved_bad=8, max_ec=4, volumes=1, vol_name="rootfs",
                 vol_rsvd=836)
# kernel-boot/build.sh:15, the zImage inside vendor-update-v20221121.zip.
STOCK_ZIMAGE_SHA256 = "04dc369f6fa30443a5c4353467cb5f8994af3a95798824e3f2815d360a46f9fc"

UBI_LAYOUT_VOL = 0x7FFFEFFF
UBI_VTBL_REC = 172
UBIFS_MAGIC = 0x06101831
UBIFS_NODE_NAMES = {0: "ino", 1: "data", 2: "dent", 3: "xent", 4: "trun",
                    5: "pad", 6: "sb", 7: "mst", 8: "ref", 9: "idx", 10: "cs",
                    11: "orph", 12: "auth", 13: "sig"}

FAILS = []


def out(msg=""):
    print(msg)


def check(ok, what):
    out("  [%s] %s" % ("ok" if ok else "FAIL", what))
    if not ok:
        FAILS.append(what)
    return ok


def sha(b):
    return hashlib.sha256(b).hexdigest()


def ubi_crc(b):
    """crc32_le(0xffffffff, b) without the final inversion (UBI and UBIFS)."""
    return (~binascii.crc32(b)) & 0xFFFFFFFF


def find_images(d):
    """{mtd number: path}; mtdN.bin preferred, else the first mtdN.*.bin."""
    res = {}
    for n in range(len(PARTS) + 1):
        c = sorted(glob.glob(os.path.join(d, "mtd%d.bin" % n)) +
                   glob.glob(os.path.join(d, "mtd%d.*.bin" % n)))
        if c:
            res[n] = c
    return res


def is_ff(b):
    return b.count(0xFF) == len(b)


def ff_stats(b):
    pages = sum(1 for i in range(0, len(b), PAGE) if is_ff(b[i:i + PAGE]))
    blocks = sum(1 for i in range(0, len(b), BLOCK) if is_ff(b[i:i + BLOCK]))
    return pages, blocks


# ---- UBI -----------------------------------------------------------------

def parse_ubi(img):
    """Returns a dict of counts and the volume -> {lnum: (sqnum, peb)} map."""
    r = dict(pebs=len(img) // BLOCK, ec_ok=0, ec_bad=0, vid_ok=0, vid_bad=0,
             vid_empty=0, ec_values=[], vid_off=set(), data_off=set(),
             image_seq=set(), version=set())
    vols = {}
    for peb in range(r["pebs"]):
        blk = img[peb * BLOCK:(peb + 1) * BLOCK]
        ec = blk[:64]
        magic, ver, _, ecnt, vido, dato, seq, _, crc = struct.unpack(">4sB3sQIII32sI", ec)
        if magic != b"UBI#" or ubi_crc(ec[:60]) != crc:
            r["ec_bad"] += 1
            continue
        r["ec_ok"] += 1
        r["ec_values"].append(ecnt)
        r["vid_off"].add(vido)
        r["data_off"].add(dato)
        r["image_seq"].add(seq)
        r["version"].add(ver)
        vid = blk[vido:vido + 64]
        if is_ff(vid):
            r["vid_empty"] += 1
            continue
        (vmagic, _, vol_type, copy_flag, compat, vol_id, lnum, _, data_size,
         used_ebs, data_pad, data_crc, _, sqnum, _, vcrc) = struct.unpack(
            ">4sBBBBII4sIIII4sQ12sI", vid)
        if vmagic != b"UBI!" or ubi_crc(vid[:60]) != vcrc:
            r["vid_bad"] += 1
            continue
        r["vid_ok"] += 1
        m = vols.setdefault(vol_id, {})
        if lnum not in m or m[lnum][0] < sqnum:
            m[lnum] = (sqnum, peb, dato)
        r.setdefault("dup", 0)
        r["lebs_seen"] = r.get("lebs_seen", 0) + 1
    return r, vols


def leb(img, vols, vol, lnum):
    _, peb, dato = vols[vol][lnum]
    return img[peb * BLOCK + dato:(peb + 1) * BLOCK]


def parse_vtbl(data):
    recs = []
    bad = 0
    for i in range(128):
        rec = data[i * UBI_VTBL_REC:(i + 1) * UBI_VTBL_REC]
        (rsvd, align, data_pad, vol_type, upd, name_len, name, flags, _,
         crc) = struct.unpack(">IIIBBH128sB23sI", rec)
        if ubi_crc(rec[:168]) != crc:
            bad += 1
            continue
        if rsvd:
            recs.append(dict(id=i, reserved_pebs=rsvd, alignment=align,
                             data_pad=data_pad, vol_type=vol_type,
                             upd_marker=upd, flags=flags,
                             name=name[:name_len].decode("ascii", "replace")))
    return recs, bad


def scan_ubifs(img, vols, vol, leb_size, skip):
    """CRC-check every UBIFS node in every mapped LEB of a volume.

    LEBs in `skip` (the LPT area, whose bit-packed nodes carry no UBIFS node
    header) are not parsed. Short runs of the padding byte 0xce up to the
    next min-I/O boundary are what UBIFS writes when fewer than 28 bytes
    remain, and are counted separately.
    """
    types = {}
    bad = unparsed = nodes = padbytes = 0
    bad_lebs = set()
    for lnum in sorted(vols[vol]):
        if lnum in skip:
            continue
        d = leb(img, vols, vol, lnum)[:leb_size]
        off = 0
        while off + 24 <= len(d):
            magic, crc, _, ln, ntype = struct.unpack_from("<IIQIB", d, off)
            if magic != UBIFS_MAGIC:
                if is_ff(d[off:]):
                    break
                end = (off + PAGE) & ~(PAGE - 1)
                if end - off < 28 and d[off:end].count(0xCE) == end - off:
                    padbytes += end - off
                    off = end
                    continue
                # Not a node and not empty space: step to the next 8 bytes.
                if not is_ff(d[off:off + 8]):
                    unparsed += 8
                    bad_lebs.add(lnum)
                off += 8
                continue
            if ln < 24 or off + ln > len(d) or ubi_crc(d[off + 8:off + ln]) != crc:
                bad += 1
                bad_lebs.add(lnum)
                off += 8
                continue
            nodes += 1
            types[ntype] = types.get(ntype, 0) + 1
            step = ln
            if ntype == 5:      # padding node: header + pad_len, then pad
                step += struct.unpack_from("<I", d, off + 24)[0]
            off += (step + 7) & ~7
    return dict(nodes=nodes, bad_crc=bad, unparsed_bytes=unparsed,
                bad_lebs=len(bad_lebs), types=types, pad_bytes=padbytes)


def check_ubi(img, unit):
    out("UBI on mtd6 (rootfs):")
    r, vols = parse_ubi(img)
    ecv = r["ec_values"]
    out("  PEBs %d, EC headers valid %d invalid %d, VID headers valid %d "
        "invalid %d, PEBs without VID header (free) %d" %
        (r["pebs"], r["ec_ok"], r["ec_bad"], r["vid_ok"], r["vid_bad"], r["vid_empty"]))
    if ecv:
        out("  erase counters: min %d max %d mean %.2f; image_seq values %d; "
            "UBI version %s" % (min(ecv), max(ecv), sum(ecv) / len(ecv),
                                len(r["image_seq"]), sorted(r["version"])))
    check(r["pebs"] == unit["pebs"], "PEB count %d equals the unit's %d" % (r["pebs"], unit["pebs"]))
    check(r["ec_bad"] == 0, "every PEB has a valid EC header (magic and CRC)")
    check(r["vid_bad"] == 0, "every non-empty VID header has a valid magic and CRC")
    check(r["vid_off"] == {unit["vid_off"]} and r["data_off"] == {unit["data_off"]},
          "vid_hdr_offset %s data_offset %s (unit: %d / %d, LEB %d)" %
          (sorted(r["vid_off"]), sorted(r["data_off"]), unit["vid_off"],
           unit["data_off"], BLOCK - unit["data_off"]))
    if ecv:
        check(max(ecv) == unit["max_ec"], "max erase counter %d equals the unit's max_ec %d" %
              (max(ecv), unit["max_ec"]))
    user = sorted(v for v in vols if v < 0x7FFFEFFF)
    out("  volumes with mapped LEBs: %s; layout volume LEBs: %d" %
        (user, len(vols.get(UBI_LAYOUT_VOL, {}))))

    lay = vols.get(UBI_LAYOUT_VOL, {})
    if not check(set(lay) == {0, 1}, "layout volume has LEB 0 and LEB 1"):
        return
    c0 = leb(img, vols, UBI_LAYOUT_VOL, 0)[:128 * UBI_VTBL_REC]
    c1 = leb(img, vols, UBI_LAYOUT_VOL, 1)[:128 * UBI_VTBL_REC]
    recs, bad = parse_vtbl(c0)
    check(bad == 0, "volume table: all 128 record CRCs valid")
    check(c0 == c1, "volume table: both copies identical")
    out("  volume table sha256 %s" % sha(c0))
    for v in recs:
        out("  volume %d: name %r type %s reserved_pebs %d alignment %d flags 0x%02x upd_marker %d" %
            (v["id"], v["name"], {1: "dynamic", 2: "static"}.get(v["vol_type"], "?"),
             v["reserved_pebs"], v["alignment"], v["flags"], v["upd_marker"]))
    check(len(recs) == unit["volumes"] and recs and recs[0]["name"] == unit["vol_name"]
          and recs[0]["reserved_pebs"] == unit["vol_rsvd"],
          "one volume %r with %d reserved PEBs, as on the unit" %
          (unit["vol_name"], unit["vol_rsvd"]))
    # 2 layout PEBs + 1 wear-levelling + 1 atomic LEB change + bad-PEB reserve
    check(unit["pebs"] - 4 - unit["reserved_bad"] == unit["vol_rsvd"],
          "PEB budget: %d - 2 layout - 1 WL - 1 atomic - %d reserved = %d" %
          (unit["pebs"], unit["reserved_bad"], unit["vol_rsvd"]))

    if 0 not in vols:
        check(False, "volume 0 has mapped LEBs")
        return
    v0 = vols[0]
    leb_size = BLOCK - unit["data_off"]
    out("  volume 0: %d mapped LEBs, highest LEB %d" % (len(v0), max(v0)))
    check(max(v0) < unit["vol_rsvd"], "every mapped LEB number is below reserved_pebs")

    out("UBIFS in volume 0:")
    sb = leb(img, vols, 0, 0)
    magic, crc, _, ln, ntype = struct.unpack_from("<IIQIB", sb, 0)
    ok = magic == UBIFS_MAGIC and ntype == 6 and ubi_crc(sb[8:ln]) == crc
    lpt = set()
    if check(ok, "superblock node in LEB 0: magic, type and CRC"):
        (key_hash, key_fmt, flags, min_io, lebsz, leb_cnt, max_leb_cnt, _,
         log_lebs, lpt_lebs, orph_lebs, jhead_cnt, fanout, lsave_cnt, fmt,
         compr) = struct.unpack_from("<2xBBIIIIIQIIIIIIIH", sb, 24)
        out("  min_io %d leb_size %d leb_cnt %d max_leb_cnt %d log_lebs %d lpt_lebs %d "
            "orph_lebs %d jheads %d fanout %d fmt_version %d compr %d flags 0x%x" %
            (min_io, lebsz, leb_cnt, max_leb_cnt, log_lebs, lpt_lebs, orph_lebs,
             jhead_cnt, fanout, fmt, compr, flags))
        check(min_io == PAGE and lebsz == leb_size,
              "UBIFS min_io %d and leb_size %d match UBI" % (min_io, lebsz))
        check(leb_cnt <= unit["vol_rsvd"], "UBIFS leb_cnt %d fits the volume" % leb_cnt)
        # Layout: LEB 0 superblock, 1-2 master, then log, then LPT, then orphans.
        lpt = set(range(3 + log_lebs, 3 + log_lebs + lpt_lebs))
    for l in (1, 2):
        if l in v0:
            m = leb(img, vols, 0, l)
            magic, crc, _, ln, ntype = struct.unpack_from("<IIQIB", m, 0)
            check(magic == UBIFS_MAGIC and ntype == 7 and ubi_crc(m[8:ln]) == crc,
                  "master node at the start of LEB %d: magic, type and CRC" % l)
    s = scan_ubifs(img, vols, 0, leb_size, lpt)
    out("  node scan over the mapped LEBs except the LPT area %s: %d nodes with valid "
        "CRC, %d with a bad CRC or length, %d short-padding bytes (0xce), %d bytes "
        "that are neither, in %d LEBs" %
        (sorted(lpt), s["nodes"], s["bad_crc"], s["pad_bytes"], s["unparsed_bytes"], s["bad_lebs"]))
    out("  nodes by type: " + ", ".join(
        "%s %d" % (UBIFS_NODE_NAMES.get(t, str(t)), n) for t, n in sorted(s["types"].items())))
    # Stock returns success on an uncorrectable page, so this scan is the
    # only end-to-end integrity check of the reference itself.
    check(s["bad_crc"] == 0 and s["unparsed_bytes"] == 0,
          "every byte of every scanned LEB is a CRC-valid UBIFS node, padding or empty space")


# ---- other partitions ---------------------------------------------------------

def check_kernel(img):
    out("kernel (mtd5):")
    magic, start, end = struct.unpack_from("<III", img, 0x24)
    if not check(magic == 0x016F2818, "ARM zImage magic at 0x24"):
        return
    size = end - start
    h = sha(img[:size])
    out("  zImage length from its header: %d; sha256 %s" % (size, h))
    check(h == STOCK_ZIMAGE_SHA256, "equals the stock zImage hash recorded in kernel-boot/build.sh")
    tail = img[size:]
    out("  after the zImage: %d bytes, %s" %
        (len(tail), "all 0xff" if is_ff(tail) else "%d non-0xff bytes" % (len(tail) - tail.count(0xFF))))


def check_env(img):
    out("U-boot-Env (mtd3):")
    stored = struct.unpack_from("<I", img, 0)[0]
    hit = [n for n in (0x1000, 0x2000, 0x4000, 0x8000, 0x10000, 0x20000, 0x40000)
           if n <= len(img) and binascii.crc32(img[4:n]) & 0xFFFFFFFF == stored]
    check(bool(hit), "environment CRC32 valid for size %s" %
          (", ".join("0x%x" % n for n in hit) if hit else "(none of 0x1000..0x40000)"))
    for n in hit[:1]:
        # A redundant copy would sit one block further.
        if len(img) >= BLOCK + n:
            c = img[BLOCK:BLOCK + n]
            out("  second block: %s" % ("identical copy" if c == img[:n] else
                                       "all 0xff" if is_ff(img[BLOCK:2 * BLOCK]) else "different content"))


def check_vendor(images, zpath):
    out("Vendor package comparison (%s):" % os.path.basename(zpath))
    z = zipfile.ZipFile(zpath)
    names = set(z.namelist())

    def member(n):
        return z.read(n) if n in names else None

    for n, mtd in (("zImage", 5), ("uboot.bin", 1), ("uboot.bin", 2)):
        m = member(n)
        if m is None or mtd not in images:
            continue
        check(images[mtd][:len(m)] == m, "mtd%d starts with %s (%d bytes, sha256 %s)" %
              (mtd, n, len(m), sha(m)))
    for n in ("Nboot.bin", "Stepldr.bin", "uboot-env.bin"):
        m = member(n)
        if m is None:
            continue
        where = []
        for mtd in sorted(images):
            if mtd == 6:
                continue
            i = images[mtd].find(m)
            while i >= 0:
                where.append("mtd%d+0x%x" % (mtd, i))
                i = images[mtd].find(m, i + 1)
        out("  %s (%d bytes, sha256 %s): found at %s" %
            (n, len(m), sha(m), ", ".join(where) if where else "nowhere as a whole"))


# ---- manifest / compare -----------------------------------------------------

def manifest(images):
    return {"block": BLOCK, "partitions": {
        "mtd%d" % n: {"name": PARTS[n][0], "size": len(b), "sha256": sha(b),
                      "blocks": [sha(b[i:i + BLOCK]) for i in range(0, len(b), BLOCK)]}
        for n, b in sorted(images.items())}}


def bitdiff(a, b):
    return bin(int.from_bytes(a, "big") ^ int.from_bytes(b, "big")).count("1")


def compare(images, other_dir):
    out("Block-by-block comparison with %s:" % other_dir)
    other = find_images(other_dir)
    for n, ref in sorted(images.items()):
        if n not in other:
            out("  mtd%d: no image in the other dump" % n)
            continue
        b = open(other[n][0], "rb").read()
        if not check(len(b) == len(ref), "mtd%d: size %d equals the reference" % (n, len(b))):
            continue
        bad = []
        for i in range(0, len(ref), BLOCK):
            if ref[i:i + BLOCK] != b[i:i + BLOCK]:
                pages = sum(1 for j in range(i, i + BLOCK, PAGE) if ref[j:j + PAGE] != b[j:j + PAGE])
                bad.append((i // BLOCK, pages, bitdiff(ref[i:i + BLOCK], b[i:i + BLOCK])))
        check(not bad, "mtd%d (%s): %d of %d blocks identical, sha256 %s" %
              (n, PARTS[n][0], len(ref) // BLOCK - len(bad), len(ref) // BLOCK, sha(b)))
        for blk, pages, bits in bad[:20]:
            out("    block %d: %d pages differ, %d bits differ" % (blk, pages, bits))
        if len(bad) > 20:
            out("    ... and %d more blocks" % (len(bad) - 20))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("refdir")
    ap.add_argument("--manifest", help="write per-block SHA-256 as JSON (keep it out of the repository)")
    ap.add_argument("--compare", metavar="DIR", help="second dump to compare block by block")
    ap.add_argument("--vendor-zip", help="vendor-update-v20221121.zip")
    a = ap.parse_args()

    files = find_images(a.refdir)
    images = {}
    out("Partition images in %s:" % a.refdir)
    for n, (name, size) in enumerate(PARTS):
        if n not in files:
            out("  mtd%-2d %-14s not present" % (n, name))
            continue
        b = open(files[n][0], "rb").read()
        images[n] = b
        ffp, ffb = ff_stats(b)
        out("  mtd%-2d %-14s %9d bytes sha256 %s; all-0xff pages %d of %d, blocks %d of %d" %
            (n, name, len(b), sha(b), ffp, len(b) // PAGE, ffb, len(b) // BLOCK))
        check(len(b) == size, "mtd%d size equals /proc/mtd (0x%x)" % (n, size))
        for extra in files[n][1:]:
            check(open(extra, "rb").read() == b, "mtd%d: %s identical to the first pass" %
                  (n, os.path.basename(extra)))

    if 1 in images and 2 in images:
        out("Boot loader copies:")
        check(images[1] == images[2], "U-boot (mtd1) equals U-boot_back (mtd2)")
    if 5 in images:
        check_kernel(images[5])
    if 3 in images:
        check_env(images[3])
    if 6 in images:
        check_ubi(images[6], UNIT_UBI0)
    out("Other superblocks:")
    for n, b in sorted(images.items()):
        kinds = []
        if b[:4] == b"hsqs":
            kinds.append("squashfs")
        if b[:4] == b"UBI#":
            kinds.append("UBI")
        if b[:3] == b"\xff\xd8\xff":
            kinds.append("JPEG")
        if is_ff(b):
            kinds.append("erased")
        out("  mtd%d: %s" % (n, ", ".join(kinds) if kinds else "no file system signature at offset 0"))
    if a.vendor_zip:
        check_vendor(images, a.vendor_zip)
    if a.manifest:
        with open(a.manifest, "w") as f:
            json.dump(manifest(images), f, indent=1)
        out("manifest written: %s" % a.manifest)
    if a.compare:
        compare(images, a.compare)

    out()
    out("RESULT: %s" % ("all checks passed" if not FAILS else "%d check(s) FAILED" % len(FAILS)))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
