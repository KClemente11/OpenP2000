#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""The P2000 U-Boot boot logo (`bootlogo` partition, mtd8): PNG -> the exact JPEG form the
vendor U-Boot 2012.10 decodes and shows, and back. Standard library only.

  make-bootlogo.py encode IN.png OUT.jpg [--quality Q] [--allow-large]
  make-bootlogo.py decode IN.jpg|mtd8-dump OUT.png
  make-bootlogo.py check IN.jpg [--png SOURCE.png] [--stock mtd8-dump|stock.jpg]
  make-bootlogo.py extract-stock mtd8-dump OUT.jpg     (the stock JPEG, pinned SHA-256)

What U-Boot does (research/boot-branding.md section 1, uboot.bin 4096889a...):
`nand read 0x0E000000 <bootlogo offset> <bootlogo_size or 512 KiB>`, require FF D8, hand the
file to the ARK hardware JPEG decoder at 0xE0200000 (output: Y plane at 0x0BE00000, CbCr at
+0x200000), wait at most 100,000 polling rounds, then show the picture unscaled on OSD2
(format 0x12, YUV) centred on the 1280x480 panel. The stock logo is a baseline JPEG, 400x240,
3 components, Y 2x2 / Cb 1x1 / Cr 1x1, two quantisation tables, the four standard Huffman
tables, no restart markers, 15,155 bytes. This tool writes exactly that structure: SOI, JFIF
APP0, 2 DQT, SOF0, 4 DHT (Annex K tables), SOS, entropy data, EOI. Nothing else (no Exif, no
ICC profile, no progressive or arithmetic coding, no DRI).

Gates for a picture (encode/check): width and height multiples of 16 (one 4:2:0 MCU), at most
400x240 pixels in total unless --allow-large (the stock logo's pixel count: the decode is
polled for a bounded time and the stock size is the one proven on the unit), file at most
64 KiB (the partition is 512 KiB; U-Boot does not check the size it writes).
"""
import hashlib
import math
import os
import struct
import sys
import zlib

STOCK_JPEG_SHA = "3220d3ccf899afbd7026d13154caa557e719a66ada520df2874e46be96538e74"
STOCK_JPEG_LEN = 0x3B33        # bootlogo_size in the stock environment
PART = 512 * 1024              # mtd8
MAX_FILE = 64 * 1024
MAX_PIXELS = 400 * 240

ZZ = [0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21,
      28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61,
      54, 47, 55, 62, 63]
QL = [16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29,
      51, 87, 80, 62, 18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120,
      101, 72, 92, 95, 98, 112, 100, 103, 99]
QC = [17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, 24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99,
      99, 99, 99, 99] + [99] * 32
# Annex K.3 tables: (bits[1..16], values)
DC_L = ([0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0], list(range(12)))
DC_C = ([0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0], list(range(12)))
AC_L = ([0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d], bytes.fromhex(
    "01020300041105122131410613516107227114328191a1082342b1c11552d1f02433627282090a161718191a25262728292a3435363738"
    "393a434445464748494a535455565758595a636465666768696a737475767778797a838485868788898a92939495969798999aa2a3a4"
    "a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3d4d5d6d7d8d9dae1e2e3e4e5e6e7e8e9eaf1f2f3f4f5f6f7f8f9fa"))
AC_C = ([0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77], bytes.fromhex(
    "000102031104052131061241510761711322328108144291a1b1c109233352f0156272d10a162434e125f11718191a262728292a35"
    "363738393a434445464748494a535455565758595a636465666768696a737475767778797a82838485868788898a9293949596979899"
    "9aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3d4d5d6d7d8d9dae2e3e4e5e6e7e8e9eaf2f3f4f5f6f7f8f9fa"))

C = [[(math.sqrt(0.5) if u == 0 else 1.0) * math.cos((2 * x + 1) * u * math.pi / 16) / 2 for x in range(8)] for u in range(8)]


def die(msg):
    raise SystemExit("make-bootlogo: " + msg)


# ---------------------------------------------------------------- PNG
def png_read(path):
    d = open(path, "rb").read()
    if d[:8] != b"\x89PNG\r\n\x1a\n":
        die("%s is not a PNG" % path)
    p, idat, w = 8, b"", 0
    while p < len(d):
        ln, t = struct.unpack(">I4s", d[p:p + 8])
        body = d[p + 8:p + 8 + ln]
        if t == b"IHDR":
            w, h, bd, ct, _, _, il = struct.unpack(">IIBBBBB", body)
            if bd != 8 or ct not in (2, 6) or il:
                die("PNG must be 8-bit RGB or RGBA, not interlaced")
            bpp = 3 if ct == 2 else 4
        elif t == b"IDAT":
            idat += body
        p += 12 + ln
    raw = zlib.decompress(idat)
    stride, out, prev = w * bpp, bytearray(), bytearray(w * bpp)
    for y in range(h):
        f = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            if f == 1: line[i] = (line[i] + a) & 255
            elif f == 2: line[i] = (line[i] + b) & 255
            elif f == 3: line[i] = (line[i] + (a + b) // 2) & 255
            elif f == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        prev = line
        if bpp == 4:     # over black: the panel around and under the logo is black
            for x in range(w):
                al = line[4 * x + 3]
                out += bytes((line[4 * x + k] * al + 127) // 255 for k in range(3))
        else:
            out += line
    return w, h, out


def png_write(path, w, h, rgb):
    raw = b"".join(b"\0" + bytes(rgb[3 * y * w:3 * (y + 1) * w]) for y in range(h))
    def ch(t, b):
        return struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b))
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) +
                           ch(b"IDAT", zlib.compress(raw, 9)) + ch(b"IEND", b""))


# ---------------------------------------------------------------- encoder
def qtable(base, q):
    """IJG quality scaling of a natural-order table; returned in zigzag order (as stored)."""
    s = 5000 // q if q < 50 else 200 - 2 * q
    nat = [min(255, max(1, (v * s + 50) // 100)) for v in base]
    return [nat[ZZ[k]] for k in range(64)]


def huff_codes(bits, vals):
    codes, code, k = {}, 0, 0
    for ln in range(1, 17):
        for _ in range(bits[ln - 1]):
            codes[vals[k]] = (code, ln); code += 1; k += 1
        code <<= 1
    return codes


class BitWriter:
    def __init__(self):
        self.out, self.acc, self.n = bytearray(), 0, 0

    def put(self, code, ln):
        self.acc = (self.acc << ln) | code; self.n += ln
        while self.n >= 8:
            self.n -= 8
            b = (self.acc >> self.n) & 255
            self.out.append(b)
            if b == 0xFF:
                self.out.append(0)
        self.acc &= (1 << self.n) - 1

    def flush(self):
        if self.n:
            self.put((1 << (8 - self.n)) - 1, 8 - self.n)


def fdct(block):
    tmp = [[sum(C[u][x] * block[y * 8 + x] for x in range(8)) for u in range(8)] for y in range(8)]
    return [sum(C[v][y] * tmp[y][u] for y in range(8)) for v in range(8) for u in range(8)]


def magnitude(v):
    n = abs(v).bit_length()
    return n, (v if v >= 0 else v + (1 << n) - 1)


def encode(w, h, rgb, quality=92):
    Y = [0.0] * (w * h); Cb = [0.0] * (w * h); Cr = [0.0] * (w * h)
    for i in range(w * h):
        r, g, b = rgb[3 * i], rgb[3 * i + 1], rgb[3 * i + 2]
        Y[i] = 0.299 * r + 0.587 * g + 0.114 * b
        Cb[i] = -0.168736 * r - 0.331264 * g + 0.5 * b + 128
        Cr[i] = 0.5 * r - 0.418688 * g - 0.081312 * b + 128
    cw, chh = w // 2, h // 2
    def sub(P):
        return [(P[2 * y * w + 2 * x] + P[2 * y * w + 2 * x + 1] + P[(2 * y + 1) * w + 2 * x] + P[(2 * y + 1) * w + 2 * x + 1]) / 4
                for y in range(chh) for x in range(cw)]
    Cb, Cr = sub(Cb), sub(Cr)
    ql, qc = qtable(QL, quality), qtable(QC, quality)
    dcl, acl, dcc, acc = huff_codes(*DC_L), huff_codes(*AC_L), huff_codes(*DC_C), huff_codes(*AC_C)
    bw, pred = BitWriter(), [0, 0, 0]

    def block(P, pw, x0, y0, q, dct, act, c):
        blk = [P[(y0 + y) * pw + x0 + x] - 128 for y in range(8) for x in range(8)]
        f = fdct(blk)
        z = [int(round(f[ZZ[k]] / q[k])) for k in range(64)]
        diff = z[0] - pred[c]; pred[c] = z[0]
        n, bits = magnitude(diff)
        bw.put(*dct[n])
        if n:
            bw.put(bits, n)
        run = 0
        for k in range(1, 64):
            if z[k] == 0:
                run += 1; continue
            while run > 15:
                bw.put(*act[0xF0]); run -= 16
            n, bits = magnitude(z[k])
            bw.put(*act[(run << 4) | n]); bw.put(bits, n); run = 0
        if run:
            bw.put(*act[0])

    for my in range(h // 16):
        for mx in range(w // 16):
            for by in range(2):
                for bx in range(2):
                    block(Y, w, mx * 16 + bx * 8, my * 16 + by * 8, ql, dcl, acl, 0)
            block(Cb, cw, mx * 8, my * 8, qc, dcc, acc, 1)
            block(Cr, cw, mx * 8, my * 8, qc, dcc, acc, 2)
    bw.flush()

    def seg(m, body):
        return b"\xff" + bytes([m]) + struct.pack(">H", len(body) + 2) + body
    out = b"\xff\xd8"
    out += seg(0xE0, b"JFIF\0" + bytes([1, 1, 0]) + struct.pack(">HH", 1, 1) + b"\0\0")
    out += seg(0xDB, b"\x00" + bytes(ql))      # quantisation tables are written in zigzag order
    out += seg(0xDB, b"\x01" + bytes(qc))
    out += seg(0xC0, bytes([8]) + struct.pack(">HH", h, w) + bytes([3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1]))
    for tc_th, (bits, vals) in ((0x00, DC_L), (0x10, AC_L), (0x01, DC_C), (0x11, AC_C)):
        out += seg(0xC4, bytes([tc_th]) + bytes(bits) + bytes(vals))
    out += seg(0xDA, bytes([3, 1, 0x00, 2, 0x11, 3, 0x11, 0, 63, 0]))
    return out + bytes(bw.out) + b"\xff\xd9"


# ---------------------------------------------------------------- parser and decoder
def parse(d):
    """Marker list [(marker, payload)] up to SOS, the scan data and the EOI offset."""
    if d[:2] != b"\xff\xd8":
        die("no JPEG SOI (FF D8): U-Boot shows nothing")
    p, segs = 2, []
    while True:
        if p + 4 > len(d) or d[p] != 0xFF:
            die("bad marker at offset %#x" % p)
        m = d[p + 1]
        ln = struct.unpack(">H", d[p + 2:p + 4])[0]
        segs.append((m, d[p + 4:p + 2 + ln]))
        p += 2 + ln
        if m == 0xDA:
            break
    q = p
    while True:
        q = d.index(b"\xff", q)
        if d[q + 1] == 0 or 0xD0 <= d[q + 1] <= 0xD7:
            q += 2; continue
        break
    if d[q:q + 2] != b"\xff\xd9":
        die("scan not followed by EOI at %#x" % q)
    return segs, d[p:q], q


def structure(segs):
    """A comparable summary of what the hardware decoder sees."""
    s = {"markers": [], "dqt": 0, "dht": [], "sof": None, "sos": None, "dri": False}
    for m, b in segs:
        s["markers"].append("FF%02X" % m)
        if m == 0xDB:
            p = 0
            while p < len(b):
                if b[p] >> 4:
                    die("16-bit quantisation table")
                s["dqt"] += 1; p += 65
        elif m == 0xC4:
            p = 0
            while p < len(b):
                n = sum(b[p + 1:p + 17])
                s["dht"].append("%02X:%d" % (b[p], n)); p += 17 + n
        elif m in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
            prec, h, w, nc = b[0], *struct.unpack(">HH", b[1:5]), b[5]
            comps = [(b[6 + 3 * i], b[7 + 3 * i] >> 4, b[7 + 3 * i] & 15, b[8 + 3 * i]) for i in range(nc)]
            s["sof"] = {"type": "FF%02X" % m, "precision": prec, "width": w, "height": h, "components": comps}
        elif m == 0xDA:
            nc = b[0]
            s["sos"] = {"components": [(b[1 + 2 * i], b[2 + 2 * i]) for i in range(nc)],
                        "spectral": (b[1 + 2 * nc], b[2 + 2 * nc]), "approx": b[3 + 2 * nc]}
        elif m == 0xDD:
            s["dri"] = True
    return s


def gates(s, size, allow_large=False):
    """Every reason U-Boot (as read from uboot.bin) or this tool's limits would refuse it."""
    bad = []
    f = s["sof"]
    if not f:
        bad.append("no frame header")
        return bad
    if f["type"] != "FFC0":
        bad.append("frame %s, not baseline SOF0 (FFC0)" % f["type"])
    if f["precision"] != 8:
        bad.append("precision %d, not 8" % f["precision"])
    if [(c[1], c[2]) for c in f["components"]] != [(2, 2), (1, 1), (1, 1)]:
        bad.append("components %s, not Y 2x2 + Cb 1x1 + Cr 1x1 (4:2:0 as the stock logo)" % f["components"])
    if f["width"] % 16 or f["height"] % 16:
        bad.append("%dx%d is not a multiple of 16 in both directions" % (f["width"], f["height"]))
    if f["width"] > 1280 or f["height"] > 480:
        bad.append("%dx%d is larger than the 1280x480 panel" % (f["width"], f["height"]))
    if f["width"] * f["height"] > MAX_PIXELS and not allow_large:
        bad.append("%d pixels, more than the stock logo's %d (decode time is bounded; --allow-large)" % (f["width"] * f["height"], MAX_PIXELS))
    if s["dri"]:
        bad.append("restart markers (DRI)")
    if s["sos"] is None or len(s["sos"]["components"]) != 3 or s["sos"]["spectral"] != (0, 63) or s["sos"]["approx"]:
        bad.append("scan is not one interleaved baseline scan of 3 components")
    if s["dqt"] != 2 or len(s["dht"]) != 4:
        bad.append("%d quantisation and %d Huffman tables, not 2 and 4 as the stock logo" % (s["dqt"], len(s["dht"])))
    if size > MAX_FILE:
        bad.append("%d bytes, over this tool's %d-byte limit (partition %d)" % (size, MAX_FILE, PART))
    return bad


class BitReader:
    def __init__(self, data):
        self.d, self.p, self.acc, self.n = data, 0, 0, 0

    def bit(self):
        if not self.n:
            b = self.d[self.p]; self.p += 1
            if b == 0xFF:
                self.p += 1          # stuffed zero
            self.acc, self.n = b, 8
        self.n -= 1
        return (self.acc >> self.n) & 1

    def bits(self, n):
        v = 0
        for _ in range(n):
            v = (v << 1) | self.bit()
        return v


def decode(d):
    segs, scan, _ = parse(d)
    s = structure(segs)
    f = s["sof"]
    if not f or f["type"] != "FFC0" or s["dri"]:
        die("only baseline JPEG without restart markers is decoded here")
    qt, ht = {}, {}
    for m, b in segs:
        if m == 0xDB:
            p = 0
            while p < len(b):
                qt[b[p] & 15] = list(b[p + 1:p + 65]); p += 65
        elif m == 0xC4:
            p = 0
            while p < len(b):
                bits = list(b[p + 1:p + 17]); n = sum(bits)
                codes = huff_codes(bits, list(b[p + 17:p + 17 + n]))
                ht[b[p]] = {(ln, c): v for v, (c, ln) in codes.items()}; p += 17 + n
    w, h = f["width"], f["height"]
    comps = f["components"]
    hmax = max(c[1] for c in comps); vmax = max(c[2] for c in comps)
    mcux, mcuy = -(-w // (8 * hmax)), -(-h // (8 * vmax))
    planes = {c[0]: [0.0] * (mcux * c[1] * 8 * mcuy * c[2] * 8) for c in comps}
    sel = dict(s["sos"]["components"])
    br, pred = BitReader(scan), {c[0]: 0 for c in comps}

    def huff(t):
        c, ln = 0, 0
        while True:
            c = (c << 1) | br.bit(); ln += 1
            v = t.get((ln, c))
            if v is not None:
                return v
            if ln > 16:
                die("bad Huffman code")

    def ext(v, n):
        return v if v >= 1 << (n - 1) else v - (1 << n) + 1

    for my in range(mcuy):
        for mx in range(mcux):
            for cid, hs, vs, tq in comps:
                pw = mcux * hs * 8
                dct, act, q = ht[sel[cid] >> 4], ht[0x10 | (sel[cid] & 15)], qt[tq]
                for by in range(vs):
                    for bx in range(hs):
                        z = [0] * 64
                        n = huff(dct)
                        pred[cid] += ext(br.bits(n), n) if n else 0
                        z[0] = pred[cid] * q[0]
                        k = 1
                        while k < 64:
                            rs = huff(act)
                            r, n = rs >> 4, rs & 15
                            if n == 0:
                                if r != 15:
                                    break
                                k += 16; continue
                            k += r
                            z[ZZ[k]] = ext(br.bits(n), n) * q[k]
                            k += 1
                        tmp = [[sum(C[u][x] * z[v * 8 + u] for u in range(8)) for x in range(8)] for v in range(8)]
                        x0, y0 = (mx * hs + bx) * 8, (my * vs + by) * 8
                        P = planes[cid]
                        for y in range(8):
                            row = (y0 + y) * pw + x0
                            for x in range(8):
                                P[row + x] = sum(C[v][y] * tmp[v][x] for v in range(8)) + 128
    out = bytearray(3 * w * h)
    (yid, yh, yv, _), (bid, bh, bv, _), (rid, rh, rv, _) = comps
    def sample(cid, hs, vs, x, y):
        pw = mcux * hs * 8
        return planes[cid][(y * vs // vmax) * pw + x * hs // hmax]
    for y in range(h):
        for x in range(w):
            Yv = sample(yid, yh, yv, x, y)
            cb = sample(bid, bh, bv, x, y) - 128
            cr = sample(rid, rh, rv, x, y) - 128
            o = 3 * (y * w + x)
            out[o] = max(0, min(255, int(round(Yv + 1.402 * cr))))
            out[o + 1] = max(0, min(255, int(round(Yv - 0.344136 * cb - 0.714136 * cr))))
            out[o + 2] = max(0, min(255, int(round(Yv + 1.772 * cb))))
    return w, h, out


def psnr(a, b):
    se = sum((x - y) ** 2 for x, y in zip(a, b)) / len(a)
    return 99.0 if se == 0 else 10 * math.log10(255 * 255 / se)


def jpeg_from(path):
    """A JPEG file, or the bootlogo partition dump: the bytes up to and including EOI."""
    d = open(path, "rb").read()
    if len(d) == PART and d[:2] == b"\xff\xd8":
        _, _, eoi = parse(d)
        return d[:eoi + 2]
    return d


def summary(s, size):
    f = s["sof"]
    return ("%dx%d %s, comps %s, %d DQT, DHT %s, %s, %d bytes" %
            (f["width"], f["height"], f["type"], ",".join("%d:%dx%d/q%d" % c for c in f["components"]),
             s["dqt"], " ".join(s["dht"]), "DRI" if s["dri"] else "no DRI", size))


def main(a):
    allow = "--allow-large" in a
    a = [x for x in a if x != "--allow-large"]
    if len(a) >= 4 and a[1] == "encode":
        q = 92
        if "--quality" in a:
            q = int(a[a.index("--quality") + 1])
        w, h, rgb = png_read(a[2])
        if w % 16 or h % 16:
            die("%s is %dx%d; width and height must be multiples of 16" % (a[2], w, h))
        if w * h > MAX_PIXELS and not allow:
            die("%s has %d pixels, more than the stock logo's %d (--allow-large)" % (a[2], w * h, MAX_PIXELS))
        j = encode(w, h, rgb, q)
        bad = gates(structure(parse(j)[0]), len(j), allow)
        if bad:
            die("; ".join(bad))
        open(a[3], "wb").write(j)
        print("%s: %s, sha256 %s" % (a[3], summary(structure(parse(j)[0]), len(j)), hashlib.sha256(j).hexdigest()))
    elif len(a) == 4 and a[1] == "decode":
        w, h, rgb = decode(jpeg_from(a[2]))
        png_write(a[3], w, h, rgb)
        print("%s: %dx%d" % (a[3], w, h))
    elif len(a) == 4 and a[1] == "extract-stock":
        j = jpeg_from(a[2])
        if len(j) != STOCK_JPEG_LEN or hashlib.sha256(j).hexdigest() != STOCK_JPEG_SHA:
            die("%s does not hold the stock logo (%d bytes, sha256 %s; pinned %d, %s)" %
                (a[2], len(j), hashlib.sha256(j).hexdigest(), STOCK_JPEG_LEN, STOCK_JPEG_SHA))
        open(a[3], "wb").write(j)
        print("%s: the stock logo, %d bytes (= stock bootlogo_size %#x), sha256 %s" % (a[3], len(j), len(j), STOCK_JPEG_SHA))
    elif len(a) >= 3 and a[1] == "check":
        j = open(a[2], "rb").read()
        segs, _, eoi = parse(j)
        s = structure(segs)
        fails = gates(s, len(j), allow)
        if eoi + 2 != len(j):
            fails.append("%d bytes after EOI" % (len(j) - eoi - 2))
        print("file:  " + summary(s, len(j)))
        w, h, rgb = decode(j)
        if "--png" in a:
            pw, ph, src = png_read(a[a.index("--png") + 1])
            if (pw, ph) != (w, h):
                fails.append("decoded size %dx%d differs from the PNG's %dx%d" % (w, h, pw, ph))
            else:
                p = psnr(rgb, src)
                print("round trip: PSNR %.1f dB against %s" % (p, a[a.index("--png") + 1]))
                if p < 30:
                    fails.append("round trip PSNR %.1f dB < 30" % p)
        if "--stock" in a:
            sj = jpeg_from(a[a.index("--stock") + 1])
            ss = structure(parse(sj)[0])
            print("stock: " + summary(ss, len(sj)))
            same = {k: (s[k] == ss[k]) for k in ("dqt", "dht", "dri")}
            same["sampling"] = [(c[1], c[2], c[3]) for c in s["sof"]["components"]] == [(c[1], c[2], c[3]) for c in ss["sof"]["components"]]
            same["frame"] = s["sof"]["type"] == ss["sof"]["type"] and s["sof"]["precision"] == ss["sof"]["precision"]
            same["scan"] = s["sos"] == ss["sos"]
            same["pixels <= stock"] = s["sof"]["width"] * s["sof"]["height"] <= ss["sof"]["width"] * ss["sof"]["height"]
            for k, v in same.items():
                print("  %-16s %s" % (k, "same as stock" if v else "DIFFERS"))
                if not v and not (k == "pixels <= stock" and allow):
                    fails.append("%s differs from the stock logo" % k)
            extra = [m for m in s["markers"] if m not in ss["markers"]]
            if extra:
                fails.append("markers the stock logo does not have: %s" % extra)
        for f in fails:
            print("FAIL " + f)
        print("CHECK PASSED" if not fails else "CHECK FAILED")
        return 1 if fails else 0
    else:
        print(__doc__.strip())
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
