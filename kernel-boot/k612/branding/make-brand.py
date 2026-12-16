#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""OpenP2000 boot branding: vector masters, previews, the boot-logo picture and the
kernel splash, with the Python standard library only (no Pillow, no Cairo).

  make-brand.py outlines --fonts DIR   regenerate the SVG masters from the Roboto
                                       TTFs (glyph outlines baked in as paths)
  make-brand.py render [--out DIR]     SVG masters -> previews/{splash,uboot}-*.png for
                                       every variant; for the selected one (DEFAULT
                                       below): bootlogo.png and bootlogo.jpg (400x240,
                                       what U-Boot shows, make-bootlogo.py's encoder) and
                                       splash.oms (1280x480, what the kernel draws)
  make-brand.py check                  render into a scratch directory and compare
                                       byte for byte with the committed files
  make-brand.py oms-to-png IN.oms OUT.png   decode a splash file (round trip)
  make-brand.py carplay-icons [--out DIR]   only carplay-icon-{120,180,256}.png (render
                                       makes them too): the ring mark on a dark square,
                                       the default picture of CarPlay's button back to
                                       the car (the LIVI fork's livi-core-proto/res/)

Sources and licences: README.md next to this file. Geometry is in px of the
400x240 boot-logo tile (U-Boot centres it at 440,120 on the 1280x480 panel; the
kernel splash puts the same tile at the same place on a black screen).
"""
import math
import os
import re
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 1280, 480            # panel
TW, TH = 400, 240           # boot-logo tile: the stock logo's size (decode time proven)
TX, TY = (W - TW) // 2, (H - TH) // 2
BG = (0, 0, 0)              # U-Boot leaves the panel black around its logo window

# theme.slint (dark): text #f3f1ed, text-secondary = text at 84 %, text-disabled
# 50 %, primary #ed6628. Pre-blended on black: the boot screens have no alpha.
TEXT = "#f3f1ed"
TEXT2 = "#cccac7"           # 0.84 * f3f1ed
ACCENT = "#ed6628"
CREDIT = "#5c5b5a"          # 0.38 * f3f1ed: quiet, still legible
WORD1, WORD2 = "Open", "P2000"     # the wordmark: WORD1 light (secondary text), WORD2 medium
VARIANTS = ("wordmark", "ring", "stacked")
DEFAULT = "ring"            # the build's choice until the user picks (README.md)
CREDIT_TEXT = "based on LIVI"


# ---------------------------------------------------------------- TrueType outlines
class Font:
    def __init__(self, path):
        d = self.d = open(path, "rb").read()
        n = struct.unpack(">H", d[4:6])[0]
        self.t = {}
        for i in range(n):
            tag, _, off, ln = struct.unpack(">4sIII", d[12 + 16 * i:28 + 16 * i])
            self.t[tag.decode()] = (off, ln)
        o = self.t["head"][0]
        self.upem = struct.unpack(">H", d[o + 18:o + 20])[0]
        self.loca_long = struct.unpack(">h", d[o + 50:o + 52])[0] == 1
        o = self.t["hhea"][0]
        self.nhm = struct.unpack(">H", d[o + 34:o + 36])[0]
        self.cmap = self._cmap()

    def _cmap(self):
        d, base = self.d, self.t["cmap"][0]
        n = struct.unpack(">H", d[base + 2:base + 4])[0]
        for i in range(n):
            pid, eid, off = struct.unpack(">HHI", d[base + 4 + 8 * i:base + 12 + 8 * i])
            o = base + off
            if pid == 3 and eid == 1 and struct.unpack(">H", d[o:o + 2])[0] == 4:
                segx2 = struct.unpack(">H", d[o + 6:o + 8])[0]
                seg = segx2 // 2
                ends = struct.unpack(">%dH" % seg, d[o + 14:o + 14 + segx2])
                p = o + 16 + segx2
                starts = struct.unpack(">%dH" % seg, d[p:p + segx2])
                deltas = struct.unpack(">%dh" % seg, d[p + segx2:p + 2 * segx2])
                ro = p + 2 * segx2
                ranges = struct.unpack(">%dH" % seg, d[ro:ro + segx2])
                m = {}
                for s in range(seg):
                    for c in range(starts[s], ends[s] + 1):
                        if c == 0xFFFF:
                            continue
                        if ranges[s] == 0:
                            g = (c + deltas[s]) & 0xFFFF
                        else:
                            a = ro + 2 * s + ranges[s] + 2 * (c - starts[s])
                            g = struct.unpack(">H", d[a:a + 2])[0]
                            g = (g + deltas[s]) & 0xFFFF if g else 0
                        m[c] = g
                return m
        raise SystemExit("font has no Unicode BMP cmap")

    def advance(self, g):
        o = self.t["hmtx"][0] + 4 * min(g, self.nhm - 1)
        return struct.unpack(">H", self.d[o:o + 2])[0]

    def _glyph_range(self, g):
        o = self.t["loca"][0]
        if self.loca_long:
            a, b = struct.unpack(">II", self.d[o + 4 * g:o + 4 * g + 8])
        else:
            a, b = (2 * x for x in struct.unpack(">HH", self.d[o + 2 * g:o + 2 * g + 4]))
        return self.t["glyf"][0] + a, b - a

    def contours(self, g):
        """[[(x, y, on), ...], ...] in font units, composites resolved (offsets only)."""
        d = self.d
        o, ln = self._glyph_range(g)
        if ln == 0:
            return []
        nc = struct.unpack(">h", d[o:o + 2])[0]
        if nc < 0:
            out, p = [], o + 10
            while True:
                flags, gi = struct.unpack(">HH", d[p:p + 4]); p += 4
                if flags & 1:
                    dx, dy = struct.unpack(">hh", d[p:p + 4]); p += 4
                else:
                    dx, dy = struct.unpack(">bb", d[p:p + 2]); p += 2
                if not flags & 2:
                    raise SystemExit("composite glyph with point matching: unsupported")
                if flags & 0xC8:
                    raise SystemExit("composite glyph with scaling: unsupported")
                for c in self.contours(gi):
                    out.append([(x + dx, y + dy, on) for x, y, on in c])
                if not flags & 0x20:
                    return out
        ends = struct.unpack(">%dH" % nc, d[o + 10:o + 10 + 2 * nc])
        npts = ends[-1] + 1
        p = o + 10 + 2 * nc
        il = struct.unpack(">H", d[p:p + 2])[0]
        p += 2 + il
        flags = []
        while len(flags) < npts:
            f = d[p]; p += 1
            flags.append(f)
            if f & 8:
                r = d[p]; p += 1
                flags.extend([f] * r)
        def coords(short, same):
            v, out = 0, []
            nonlocal p
            for f in flags[:npts]:
                if f & short:
                    dv = d[p]; p += 1
                    v += dv if f & same else -dv
                elif not f & same:
                    v += struct.unpack(">h", d[p:p + 2])[0]; p += 2
                out.append(v)
            return out
        xs = coords(2, 16)
        ys = coords(4, 32)
        res, s = [], 0
        for e in ends:
            res.append([(xs[i], ys[i], bool(flags[i] & 1)) for i in range(s, e + 1)])
            s = e + 1
        return res


def contour_path(c, sx, ox, oy):
    """TrueType contour -> SVG path commands (px, y down)."""
    pts = [(ox + x * sx, oy - y * sx, on) for x, y, on in c]
    n = len(pts)
    # start on an on-curve point (or the midpoint of two off-curve ones)
    k = next((i for i, p in enumerate(pts) if p[2]), None)
    if k is None:
        a, b = pts[0], pts[1]
        start = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
        seq = pts[1:] + pts[:1]
    else:
        start = pts[k][:2]
        seq = pts[k + 1:] + pts[:k + 1]
    out = ["M%s" % fmt(start)]
    ctrl = None
    for x, y, on in seq:
        if on:
            out.append("Q%s %s" % (fmt(ctrl), fmt((x, y))) if ctrl else "L%s" % fmt((x, y)))
            ctrl = None
        else:
            if ctrl:
                mid = ((ctrl[0] + x) / 2, (ctrl[1] + y) / 2)
                out.append("Q%s %s" % (fmt(ctrl), fmt(mid)))
            ctrl = (x, y)
    if ctrl:
        out.append("Q%s %s" % (fmt(ctrl), fmt(start)))
    out.append("Z")
    return "".join(out)


def fmt(p):
    return "%s,%s" % tuple(("%.2f" % v).rstrip("0").rstrip(".") for v in p)


def text_bbox(font, text, size, track=0.0):
    sx = size / font.upem
    x, x0, y0, x1, y1 = 0.0, 1e9, 1e9, -1e9, -1e9
    for ch in text:
        g = font.cmap[ord(ch)]
        for c in font.contours(g):
            for px, py, _ in c:
                x0, x1 = min(x0, x + px * sx), max(x1, x + px * sx)
                y0, y1 = min(y0, -py * sx), max(y1, -py * sx)
        x += font.advance(g) * sx + track
    return x0, y0, x1, y1, x - track


def text_paths(font, text, size, ox, base, track=0.0):
    sx = size / font.upem
    x, out = ox, []
    for ch in text:
        g = font.cmap[ord(ch)]
        out.extend(contour_path(c, sx, x, base) for c in font.contours(g))
        x += font.advance(g) * sx + track
    return "".join(out)


# ---------------------------------------------------------------- shapes
def arc_points(cx, cy, r, a0, a1):
    """Cubic Bezier segments of a circular arc, angles in degrees, y down, a0 -> a1."""
    segs = max(1, int(math.ceil(abs(a1 - a0) / 90.0)))
    da = math.radians(a1 - a0) / segs
    k = 4.0 / 3.0 * math.tan(da / 4)
    out = []
    a = math.radians(a0)
    for _ in range(segs):
        b = a + da
        p0 = (cx + r * math.cos(a), cy + r * math.sin(a))
        p3 = (cx + r * math.cos(b), cy + r * math.sin(b))
        p1 = (p0[0] - k * r * math.sin(a), p0[1] + k * r * math.cos(a))
        p2 = (p3[0] + k * r * math.sin(b), p3[1] - k * r * math.cos(b))
        out.append((p0, p1, p2, p3))
        a = b
    return out


def ring_arc(cx, cy, r, w, a0, a1):
    """A stroke of width w along the arc a0 -> a1 with round caps, as one closed path."""
    ro, ri = r + w / 2, r - w / 2
    outer = arc_points(cx, cy, ro, a0, a1)
    inner = arc_points(cx, cy, ri, a1, a0)
    e1 = (cx + r * math.cos(math.radians(a1)), cy + r * math.sin(math.radians(a1)))
    e0 = (cx + r * math.cos(math.radians(a0)), cy + r * math.sin(math.radians(a0)))
    d = ["M%s" % fmt(outer[0][0])]
    d += ["C%s %s %s" % (fmt(p1), fmt(p2), fmt(p3)) for _, p1, p2, p3 in outer]
    d += ["C%s %s %s" % (fmt(p1), fmt(p2), fmt(p3)) for _, p1, p2, p3 in arc_points(e1[0], e1[1], w / 2, a1, a1 + 180)]
    d += ["C%s %s %s" % (fmt(p1), fmt(p2), fmt(p3)) for _, p1, p2, p3 in inner]
    d += ["C%s %s %s" % (fmt(p1), fmt(p2), fmt(p3)) for _, p1, p2, p3 in arc_points(e0[0], e0[1], w / 2, a0 + 180, a0 + 360)]
    d.append("Z")
    return "".join(d)


def circle(cx, cy, r):
    segs = arc_points(cx, cy, r, 0, 360)
    return "M%s" % fmt(segs[0][0]) + "".join("C%s %s %s" % (fmt(a), fmt(b), fmt(c)) for _, a, b, c in segs) + "Z"


def round_rect(x, y, w, h, r):
    d = ["M%s" % fmt((x + r, y)), "L%s" % fmt((x + w - r, y))]
    for (cx, cy, a) in ((x + w - r, y + r, -90), (x + w - r, y + h - r, 0), (x + r, y + h - r, 90), (x + r, y + r, 180)):
        for _, p1, p2, p3 in arc_points(cx, cy, r, a, a + 90):
            d.append("C%s %s %s" % (fmt(p1), fmt(p2), fmt(p3)))
        nxt = {-90: (x + w, y + h - r), 0: (x + r, y + h), 90: (x, y + r), 180: None}[a]
        if nxt:
            d.append("L%s" % fmt(nxt))
    d.append("Z")
    return "".join(d)


# ---------------------------------------------------------------- the designs
def design(variant, fonts):
    """[(path d, fill)] in tile px (400x240), centred on the tile."""
    light, medium = fonts[300], fonts[500]
    items = []

    def word(size, x, base, track):
        """WORD1 light + WORD2 medium; returns (paths, width of WORD2, x of WORD2)."""
        bo = text_bbox(light, WORD1, size, track)
        xm = x + bo[4] + track
        items.append((text_paths(light, WORD1, size, x, base, track), TEXT2))
        items.append((text_paths(medium, WORD2, size, xm, base, track), TEXT))
        bm = text_bbox(medium, WORD2, size, track)
        return xm + bm[0], bm[2] - bm[0]

    if variant == "wordmark":
        size, track = 65, 0.5          # "OpenP2000" 339 px wide in the 400 px tile
        bo = text_bbox(light, WORD1, size, track)
        bm = text_bbox(medium, WORD2, size, track)
        width = bo[4] + track + bm[2]
        cap = -bm[1]                    # cap height above the baseline
        bar_gap, bar_h = 16, 6
        total_h = cap + bar_gap + bar_h
        x = (TW - width) / 2 - bo[0] / 2
        base = (TH - total_h) / 2 + cap
        mx, mw = word(size, x, base, track)
        items.append((round_rect(mx, base + bar_gap, mw, bar_h, bar_h / 2), ACCENT))
    elif variant == "ring":
        size, track = 52, 0.4          # ring + "OpenP2000": 353 px in the 400 px tile
        bo = text_bbox(light, WORD1, size, track)
        bm = text_bbox(medium, WORD2, size, track)
        tw = bo[4] + track + bm[2]
        cap = -bm[1]
        r, w, gap = 27, 8, 64
        sym = 2 * r + w
        space = 20
        total = sym + space + tw
        x0 = (TW - total) / 2
        cy = TH / 2
        cx = x0 + sym / 2
        # open ring: the gap is centred at the upper right (-45 deg, y down)
        items.append((ring_arc(cx, cy, r, w, -45 + gap / 2, 315 - gap / 2), ACCENT))
        items.append((circle(cx + r * math.cos(math.radians(-45)), cy + r * math.sin(math.radians(-45)), w * 0.62), TEXT))
        word(size, x0 + sym + space, cy + cap / 2, track)
    elif variant == "stacked":
        size, track = 44, 1.2
        bo = text_bbox(light, WORD1, size, track)
        bm = text_bbox(medium, WORD2, size, track)
        tw = bo[4] + track + bm[2]
        cap = -bm[1]
        r, w, gap = 34, 10, 64
        sym = 2 * r + w
        space = 26
        total_h = sym + space + cap
        top = (TH - total_h) / 2
        cx, cy = TW / 2, top + sym / 2
        items.append((ring_arc(cx, cy, r, w, -45 + gap / 2, 315 - gap / 2), ACCENT))
        items.append((circle(cx + r * math.cos(math.radians(-45)), cy + r * math.sin(math.radians(-45)), w * 0.62), TEXT))
        word(size, (TW - tw) / 2, top + sym + space + cap, track)
    else:
        raise SystemExit("unknown variant " + variant)
    return items


def credit(fonts):
    size = 17
    f = fonts[400]
    b = text_bbox(f, CREDIT_TEXT, size, 0.6)
    x = (W - b[4]) / 2
    return [(text_paths(f, CREDIT_TEXT, size, x, H - 28, 0.6), CREDIT)]


# ---------------------------------------------------------------- SVG in and out
def svg(width, height, items, bg=None, comment=""):
    out = ['<?xml version="1.0" encoding="UTF-8"?>',
           "<!-- %s -->" % comment if comment else "",
           '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">' % (width, height, width, height)]
    if bg:
        out.append('<rect width="%d" height="%d" fill="%s"/>' % (width, height, bg))
    for d, fill in items:
        out.append('<path fill="%s" d="%s"/>' % (fill, d))
    out.append("</svg>")
    return "\n".join(l for l in out if l) + "\n"


def svg_read(path):
    s = open(path).read()
    m = re.search(r'<svg[^>]*width="(\d+)"[^>]*height="(\d+)"', s)
    w, h = int(m.group(1)), int(m.group(2))
    bg = re.search(r'<rect width="\d+" height="\d+" fill="(#[0-9a-f]{6})"/>', s)
    items = re.findall(r'<path fill="(#[0-9a-f]{6})" d="([^"]+)"/>', s)
    return w, h, (bg.group(1) if bg else None), [(d, f) for f, d in items]


def path_polys(d, dx=0.0, dy=0.0):
    toks = re.findall(r"[MLQCZ]|-?\d+(?:\.\d+)?", d)
    polys, cur, pos, i = [], [], (0.0, 0.0), 0
    def num():
        nonlocal i
        v = float(toks[i]); i += 1
        return v
    while i < len(toks):
        c = toks[i]; i += 1
        if c == "M":
            if len(cur) > 2:
                polys.append(cur)
            pos = (num() + dx, num() + dy); cur = [pos]
        elif c == "L":
            pos = (num() + dx, num() + dy); cur.append(pos)
        elif c == "Q":
            c1 = (num() + dx, num() + dy); p = (num() + dx, num() + dy)
            n = max(2, int(math.hypot(p[0] - pos[0], p[1] - pos[1]) / 1.0) + 1)
            for k in range(1, n + 1):
                t = k / n
                cur.append(((1 - t) ** 2 * pos[0] + 2 * (1 - t) * t * c1[0] + t * t * p[0],
                            (1 - t) ** 2 * pos[1] + 2 * (1 - t) * t * c1[1] + t * t * p[1]))
            pos = p
        elif c == "C":
            c1 = (num() + dx, num() + dy); c2 = (num() + dx, num() + dy); p = (num() + dx, num() + dy)
            n = max(3, int((math.hypot(c1[0] - pos[0], c1[1] - pos[1]) + math.hypot(c2[0] - c1[0], c2[1] - c1[1]) +
                           math.hypot(p[0] - c2[0], p[1] - c2[1])) / 1.0) + 1)
            for k in range(1, n + 1):
                t = k / n; u = 1 - t
                cur.append((u ** 3 * pos[0] + 3 * u * u * t * c1[0] + 3 * u * t * t * c2[0] + t ** 3 * p[0],
                            u ** 3 * pos[1] + 3 * u * u * t * c1[1] + 3 * u * t * t * c2[1] + t ** 3 * p[1]))
            pos = p
        elif c == "Z":
            if len(cur) > 2:
                polys.append(cur)
            cur = []
    if len(cur) > 2:
        polys.append(cur)
    return polys


# ---------------------------------------------------------------- rasteriser
def coverage(polys, w, h):
    """Exact-area anti-aliased coverage (signed area accumulation, nonzero-ish clamp)."""
    acc = [0.0] * (w * h + w + 2)
    for poly in polys:
        n = len(poly)
        for j in range(n):
            x0, y0 = poly[j]
            x1, y1 = poly[(j + 1) % n]
            if y0 == y1:
                continue
            if y0 < y1:
                dr = 1.0
            else:
                dr = -1.0
                x0, y0, x1, y1 = x1, y1, x0, y0
            dxdy = (x1 - x0) / (y1 - y0)
            x = x0
            if y0 < 0:
                x -= y0 * dxdy
            for y in range(max(0, int(y0)), min(h, int(math.ceil(y1)))):
                ls = y * w
                dy = min(y + 1.0, y1) - max(float(y), y0)
                xn = x + dxdy * dy
                d = dy * dr
                xa, xb = (x, xn) if x < xn else (xn, x)
                xaf = math.floor(xa); xai = int(xaf)
                xbc = math.ceil(xb); xbi = int(xbc)
                if xbi <= xai + 1:
                    xmf = 0.5 * (x + xn) - xaf
                    acc[ls + xai] += d - d * xmf
                    acc[ls + xai + 1] += d * xmf
                else:
                    s = 1.0 / (xb - xa)
                    x0f = xa - xaf
                    a0 = 0.5 * s * (1.0 - x0f) ** 2
                    x1f = xb - xbc + 1.0
                    am = 0.5 * s * x1f * x1f
                    acc[ls + xai] += d * a0
                    if xbi == xai + 2:
                        acc[ls + xai + 1] += d * (1.0 - a0 - am)
                    else:
                        a1 = s * (1.5 - x0f)
                        acc[ls + xai + 1] += d * (a1 - a0)
                        for xi in range(xai + 2, xbi - 1):
                            acc[ls + xi] += d * s
                        a2 = a1 + (xbi - xai - 3) * s
                        acc[ls + xbi - 1] += d * (1.0 - a2 - am)
                    acc[ls + xbi] += d * am
                x = xn
    cov = bytearray(w * h)
    for y in range(h):
        s, ls = 0.0, y * w
        for xx in range(w):
            s += acc[ls + xx]
            a = abs(s)
            cov[ls + xx] = 255 if a >= 1.0 else int(a * 255 + 0.5)
    return cov


def hexrgb(c):
    return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))


def render_svg(path, w=None, h=None, ox=0, oy=0, canvas=None, bg=None):
    sw, sh, sbg, items = svg_read(path)
    if canvas is None:
        w, h = sw, sh
        b = hexrgb(sbg) if sbg else (bg or BG)
        canvas = bytearray(bytes(b) * (w * h))
    for d, fill in items:
        polys = path_polys(d, ox, oy)
        xs = [p[0] for q in polys for p in q]; ys = [p[1] for q in polys for p in q]
        bx0, by0 = max(0, int(min(xs)) - 1), max(0, int(min(ys)) - 1)
        bx1, by1 = min(w, int(math.ceil(max(xs))) + 2), min(h, int(math.ceil(max(ys))) + 2)
        bw, bh = bx1 - bx0, by1 - by0
        cov = coverage([[(x - bx0, y - by0) for x, y in q] for q in polys], bw, bh)
        fr, fg, fb = hexrgb(fill)
        for yy in range(bh):
            row = (by0 + yy) * w + bx0
            for xx in range(bw):
                a = cov[yy * bw + xx]
                if not a:
                    continue
                o = 3 * (row + xx)
                if a == 255:
                    canvas[o:o + 3] = bytes((fr, fg, fb))
                else:
                    canvas[o] = (fr * a + canvas[o] * (255 - a) + 127) // 255
                    canvas[o + 1] = (fg * a + canvas[o + 1] * (255 - a) + 127) // 255
                    canvas[o + 2] = (fb * a + canvas[o + 2] * (255 - a) + 127) // 255
    return canvas


# ---------------------------------------------------------------- PNG, OMS
def png_write(path, w, h, rgb):
    raw = b"".join(b"\0" + bytes(rgb[3 * y * w:3 * (y + 1) * w]) for y in range(h))
    def ch(t, b):
        return struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b))
    data = (b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) +
            ch(b"IDAT", zlib.compress(raw, 9)) + ch(b"IEND", b""))
    open(path, "wb").write(data)


def png_write_rgba(path, w, h, rgb):
    """RGBA (colour type 6), every pixel opaque: CarPlay masks the icon's corners itself."""
    raw = b"".join(b"\0" + b"".join(bytes(rgb[3 * (y * w + x):3 * (y * w + x) + 3]) + b"\xff" for x in range(w))
                   for y in range(h))
    def ch(t, b):
        return struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b))
    data = (b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) +
            ch(b"IDAT", zlib.compress(raw, 9)) + ch(b"IEND", b""))
    open(path, "wb").write(data)


# CarPlay's button back to the car: the ring alone (the ring variant's proportions:
# radius 27, stroke 8, gap 64 deg at the upper right, the light dot in the gap), its outer
# edge at half the icon's width, on a square with the same dark vertical gradient as LIVI's
# own tile had (top #262629 to bottom #0c0c0d). The phone rounds the corners.
CARPLAY_ICON_SIZES = (120, 180, 256)
ICON_TOP, ICON_BOTTOM = (38, 38, 41), (12, 12, 13)


def carplay_icon(size):
    canvas = bytearray()
    for y in range(size):
        t = (y + 0.5) / size
        c = bytes(int(a + (b - a) * t + 0.5) for a, b in zip(ICON_TOP, ICON_BOTTOM))
        canvas += c * size
    r = size * 0.25 / (1 + 4 / 27)     # outer radius r + w/2 = a quarter of the side
    w = r * 8 / 27
    cx = cy = size / 2
    items = [(ring_arc(cx, cy, r, w, -45 + 32, 315 - 32), ACCENT),
             (circle(cx + r * math.cos(math.radians(-45)), cy + r * math.sin(math.radians(-45)), w * 0.62), TEXT)]
    for d, fill in items:
        cov = coverage(path_polys(d), size, size)
        fr, fg, fb = hexrgb(fill)
        for i, a in enumerate(cov):
            if a:
                o = 3 * i
                canvas[o] = (fr * a + canvas[o] * (255 - a) + 127) // 255
                canvas[o + 1] = (fg * a + canvas[o + 1] * (255 - a) + 127) // 255
                canvas[o + 2] = (fb * a + canvas[o + 2] * (255 - a) + 127) // 255
    return canvas


def carplay_icons(out):
    made = []
    for n in CARPLAY_ICON_SIZES:
        f = "carplay-icon-%d.png" % n
        png_write_rgba(os.path.join(out, f), n, n, carplay_icon(n)); made.append(f)
    return made


def quantise(rgb, n=256):
    """At most n colours: the n most frequent stay exact (background and fills), every
    other (anti-aliased edge) pixel takes the nearest of them. In place; deterministic."""
    count = {}
    for i in range(0, len(rgb), 3):
        p = bytes(rgb[i:i + 3]); count[p] = count.get(p, 0) + 1
    if len(count) <= n:
        return rgb
    keep = sorted(count, key=lambda p: (-count[p], p))[:n]
    near = {}
    for p in count:
        if p not in near:
            near[p] = min(keep, key=lambda q: ((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2, q))
    for i in range(0, len(rgb), 3):
        rgb[i:i + 3] = near[bytes(rgb[i:i + 3])]
    return rgb


def oms_encode(w, h, rgb):
    """OMS1: the kernel splash format (src/ark1668-coldboot.c, coldboot_splash()).

    'OMS1', u16 width, u16 height, u16 colours, u16 0, colours x u32 0xAARRGGBB (LE),
    then runs to the end: one palette index byte and a LEB128 run length (>= 1),
    in raster order, covering exactly width x height pixels."""
    px = [bytes(rgb[i:i + 3]) for i in range(0, len(rgb), 3)]
    pal, idx = [], {}
    for p in px:
        if p not in idx:
            idx[p] = len(pal); pal.append(p)
    if len(pal) > 256:
        raise SystemExit("splash has %d colours; the format allows 256" % len(pal))
    out = bytearray(b"OMS1" + struct.pack("<HHHH", w, h, len(pal), 0))
    for p in pal:
        out += struct.pack("<I", 0xFF000000 | p[0] << 16 | p[1] << 8 | p[2])
    i, n = 0, len(px)
    while i < n:
        j = i + 1
        while j < n and px[j] == px[i]:
            j += 1
        out.append(idx[px[i]])
        r = j - i
        while True:
            b = r & 0x7F; r >>= 7
            out.append(b | (0x80 if r else 0))
            if not r:
                break
        i = j
    return bytes(out)


def oms_decode(data):
    if data[:4] != b"OMS1":
        raise SystemExit("not an OMS1 file")
    w, h, nc, z = struct.unpack("<HHHH", data[4:12])
    if not (0 < nc <= 256) or z:
        raise SystemExit("bad OMS1 header")
    pal = [struct.unpack("<I", data[12 + 4 * k:16 + 4 * k])[0] for k in range(nc)]
    p, out, total = 12 + 4 * nc, bytearray(), w * h
    done = 0
    while p < len(data):
        k = data[p]; p += 1
        if k >= nc:
            raise SystemExit("bad palette index")
        r, sh = 0, 0
        while True:
            b = data[p]; p += 1
            r |= (b & 0x7F) << sh; sh += 7
            if not b & 0x80:
                break
        if not r or done + r > total:
            raise SystemExit("bad run")
        c = pal[k]
        out += bytes(((c >> 16) & 255, (c >> 8) & 255, c & 255)) * r
        done += r
    if done != total:
        raise SystemExit("short OMS1 stream")
    return w, h, out


# ---------------------------------------------------------------- commands
# The artwork (not this tool) is under either GPL version, so that the kernel's
# GPL-2.0 device tree can carry the splash: see README.md, "Licences".
SPDX_ART = "; SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-or-later (the design; Copyright (C) 2026 Yoni Gozman)"


def cmd_outlines(fontdir):
    fonts = {wgt: Font(os.path.join(fontdir, "Roboto-%d.ttf" % wgt)) for wgt in (300, 400, 500)}
    os.makedirs(os.path.join(HERE, "src"), exist_ok=True)
    note = ("OpenP2000 boot mark, variant %s; generated by make-brand.py outlines from Roboto "
            "(OFL-1.1, glyph outlines as paths); 400x240 boot-logo tile, background #000000")
    for v in VARIANTS:
        open(os.path.join(HERE, "src", "openp2000-%s.svg" % v), "w").write(svg(TW, TH, design(v, fonts), comment=(note % v) + SPDX_ART))
    open(os.path.join(HERE, "src", "credit.svg"), "w").write(svg(W, H, credit(fonts), comment=(
        "kernel splash credit line '%s' (LIVI NOTICE), Roboto 400 outlines (OFL-1.1); 1280x480 panel coordinates" % CREDIT_TEXT) + SPDX_ART))
    print("wrote src/openp2000-{%s}.svg and src/credit.svg" % ",".join(VARIANTS))


def bootlogo_module():
    import importlib.util
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("make_bootlogo", os.path.join(HERE, "make-bootlogo.py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def render_all(out, variant=DEFAULT):
    """previews/ for every variant; bootlogo.png/.jpg and splash.oms for the selected one."""
    os.makedirs(os.path.join(out, "previews"), exist_ok=True)
    made = []
    for v in VARIANTS:
        src = os.path.join(HERE, "src", "openp2000-%s.svg" % v)
        tile = render_svg(src)
        canvas = bytearray(bytes(BG) * (W * H))
        render_svg(src, W, H, TX, TY, canvas)
        render_svg(os.path.join(HERE, "src", "credit.svg"), W, H, 0, 0, canvas)
        quantise(canvas)
        png_write(os.path.join(out, "previews", "splash-%s.png" % v), W, H, canvas); made.append("previews/splash-%s.png" % v)
        # what U-Boot shows: the tile alone on black (no credit line)
        ub = bytearray(bytes(BG) * (W * H))
        for y in range(TH):
            ub[3 * ((TY + y) * W + TX):3 * ((TY + y) * W + TX + TW)] = tile[3 * y * TW:3 * (y + 1) * TW]
        png_write(os.path.join(out, "previews", "uboot-%s.png" % v), W, H, ub); made.append("previews/uboot-%s.png" % v)
        if v == variant:
            png_write(os.path.join(out, "bootlogo.png"), TW, TH, tile); made.append("bootlogo.png")
            jpg = bootlogo_module().encode(TW, TH, tile)
            open(os.path.join(out, "bootlogo.jpg"), "wb").write(jpg); made.append("bootlogo.jpg")
            oms = oms_encode(W, H, canvas)
            open(os.path.join(out, "splash.oms"), "wb").write(oms); made.append("splash.oms")
            print("%s (selected): splash.oms %d bytes, bootlogo.jpg %d bytes" % (v, len(oms), len(jpg)))
    made += carplay_icons(out)
    return made


def main(argv):
    if len(argv) >= 2 and argv[1] == "outlines":
        if len(argv) != 4 or argv[2] != "--fonts":
            raise SystemExit("usage: make-brand.py outlines --fonts DIR")
        cmd_outlines(argv[3])
    elif len(argv) >= 2 and argv[1] == "render":
        out = argv[3] if len(argv) == 4 and argv[2] == "--out" else HERE
        render_all(out)
    elif len(argv) == 2 and argv[1] == "check":
        import tempfile
        with tempfile.TemporaryDirectory() as t:
            bad = 0
            for f in render_all(t):
                a, b = os.path.join(t, f), os.path.join(HERE, f)
                same = os.path.exists(b) and open(a, "rb").read() == open(b, "rb").read()
                print("%s %s" % ("ok  " if same else "DIFF", f)); bad += not same
            # the splash decodes to the selected variant's preview, pixel for pixel
            w, h, px = oms_decode(open(os.path.join(HERE, "splash.oms"), "rb").read())
            png_write(os.path.join(t, "rt.png"), w, h, px)
            same = open(os.path.join(t, "rt.png"), "rb").read() == open(os.path.join(HERE, "previews", "splash-%s.png" % DEFAULT), "rb").read()
            print("%s splash.oms decodes to previews/splash-%s.png" % ("ok  " if same else "DIFF", DEFAULT)); bad += not same
        print("CHECK PASSED" if not bad else "CHECK FAILED (%d)" % bad)
        return 1 if bad else 0
    elif len(argv) >= 2 and argv[1] == "carplay-icons":
        out = argv[3] if len(argv) == 4 and argv[2] == "--out" else HERE
        for f in carplay_icons(out):
            print("wrote %s (%d bytes)" % (f, os.path.getsize(os.path.join(out, f))))
    elif len(argv) == 4 and argv[1] == "oms-to-png":
        w, h, px = oms_decode(open(argv[2], "rb").read())
        png_write(argv[3], w, h, px)
    else:
        print(__doc__.strip())
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
