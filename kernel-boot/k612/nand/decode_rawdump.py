#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Check a raw+OOB NAND dump (mtd_rawdump) against the ECC model of the note.

  decode_rawdump.py DUMP [--ref mtdN.bin] [--max-steps N]
  decode_rawdump.py DUMP --compare OTHERDUMP   (stock dump against a 6.12 dump)
  decode_rawdump.py --selftest

Model under test (kernel-boot/k612/research/nand-driver-port.md):
  page 2048 + OOB 64; two 1024-byte ECC steps; 13 ECC bytes per step at OOB
  3..15 and 16..28; OOB 0..1 bad-block marker; OOB 32..63 free; the code is
  a 7-bit BCH (98 parity bits) over the 1024 data bytes of the step.

What is checked, in this order:
  1. geometry and the kernel's own ECC layout (ECCGETLAYOUT) in the header;
  2. the data read with ECC equals the reference image (--ref), if given;
  3. raw data against corrected data: bit flips per step (a 7-bit code never
     corrects more than 7);
  4. model-free: two steps with the same data carry the same 13 ECC bytes;
  5. the code itself. The generator polynomial is not assumed: for each of
     32 bit/byte orderings the GF(2) GCD of codeword differences is taken.
     A cyclic code shows up as a common divisor g(x) of degree 98; a wrong
     layout or ordering gives degree 0. g is then compared with the BCH
     generator for m=14, t=7 over every primitive polynomial dividing it,
     and every step is checked against it;
  6. what the code says about an erased (all 0xff) step.

Output is counts and polynomials only, no flash content. Exit status 0 if
the model holds, 1 if it does not, 2 if the dump cannot be judged.
Standard library only.
"""
import argparse
import hashlib
import os
import random
import struct
import sys
import tempfile

PAGE, OOB, BLOCK = 2048, 64, 131072
STEP, ECC_BYTES, ECC_OFF, STRENGTH = 1024, 13, 3, 7
PARITY_BITS = 98
BITREV = bytes(int("{:08b}".format(i)[::-1], 2) for i in range(256))
F_BLOCK_BAD, F_ECC_ERR, F_RAW_ERR, F_OOB_ERR = 1, 2, 4, 8

FAILS = []


def out(msg=""):
    print(msg)


def check(ok, what):
    out("  [%s] %s" % ("ok" if ok else "FAIL", what))
    if not ok:
        FAILS.append(what)
    return ok


# ---- GF(2) polynomials as Python integers ------------------------------------

def pmod(a, b):
    db = b.bit_length()
    while a.bit_length() >= db:
        a ^= b << (a.bit_length() - db)
    return a


def pgcd(a, b):
    while b:
        a, b = b, pmod(a, b)
    return a


def pmul(a, b):
    r = 0
    while b:
        if b & 1:
            r ^= a
        a <<= 1
        b >>= 1
    return r


def strip_x(a):
    """Remove the factor x^k."""
    return a >> ((a & -a).bit_length() - 1) if a else 0


def rem_table(g):
    dg = g.bit_length() - 1
    return [pmod(t << dg, g) for t in range(256)], dg


def rem_bytes(data, table, dg):
    """Remainder of the polynomial whose coefficients are the bits of data,
    most significant bit of the first byte first."""
    mask = (1 << dg) - 1
    r = 0
    for b in data:
        r = (r << 8) | b
        r = (r & mask) ^ table[r >> dg]
    return r


def bch_generator(prim, m, t):
    """Generator of the binary BCH code with roots alpha^1..alpha^2t."""
    n = (1 << m) - 1
    exp = [0] * (2 * n)
    x = 1
    for i in range(n):
        exp[i] = x
        x <<= 1
        if x >> m:
            x ^= prim
    exp[n:] = exp[:n]
    log = {exp[i]: i for i in range(n)}
    g = 1
    done = set()
    for i in range(1, 2 * t + 1):
        if i in done:
            continue
        cls = []
        j = i
        while j not in cls:
            cls.append(j)
            j = (j * 2) % n
        done.update(cls)
        poly = [1]                      # low degree first, GF(2^m) coefficients
        for j in cls:
            new = [0] * (len(poly) + 1)
            for k, c in enumerate(poly):
                if c:
                    new[k] ^= exp[log[c] + j]
                new[k + 1] ^= c
            poly = new
        if any(c > 1 for c in poly):
            return None                 # prim was not primitive
        g = pmul(g, sum(c << k for k, c in enumerate(poly)))
    return g


def is_primitive(p, m):
    n = (1 << m) - 1
    factors = [q for q in range(2, 200) if n % q == 0 and all(q % r for r in range(2, q))]

    def xpow(e):
        r, base = 1, 2
        while e:
            if e & 1:
                r = pmod(pmul(r, base), p)
            base = pmod(pmul(base, base), p)
            e >>= 1
        return r
    return xpow(n) == 1 and all(xpow(n // q) != 1 for q in factors)


def identify(g):
    """Describe g: which BCH code, if any."""
    dg = g.bit_length() - 1
    out("  g(x) degree %d, hex 0x%x" % (dg, g))
    res = dict(m14=False, bch=None)
    res["m14"] = pmod((1 << 16383) | 1, g) == 0
    out("  g(x) divides x^16383 + 1 (cyclic code of length 2^14 - 1): %s" %
        ("yes" if res["m14"] else "no"))
    if not res["m14"]:
        return res
    factors = [p for p in range((1 << 14) | 1, 1 << 15, 2) if pmod(g, p) == 0]
    out("  degree-14 factors of g: %d" % len(factors))
    for p in factors:
        if not is_primitive(p, 14):
            continue
        for t in range(1, 9):
            if bch_generator(p, 14, t) == g:
                res["bch"] = (p, t)
                out("  g equals the BCH generator for GF(2^14) with primitive polynomial "
                    "0x%x, t = %d (%d parity bits)" % (p, t, dg))
                return res
    out("  g is not a narrow-sense BCH generator over any primitive factor (t = 1..8)")
    return res


# ---- bit/byte order hypotheses ----------------------------------------------

def hypotheses():
    for data_lsb in (0, 1):
        for data_swap in (0, 1):
            for ecc_lsb in (0, 1):
                for ecc_rev in (0, 1):
                    for pad_high in (0, 1):
                        yield (data_lsb, data_swap, ecc_lsb, ecc_rev, pad_high)


def describe(h):
    return ("data bits %s-first%s; ECC bytes %s, bits %s-first; the 6 unused bits %s" %
            ("LSB" if h[0] else "MSB", ", bytes swapped within 32-bit words" if h[1] else "",
             "in reverse order" if h[3] else "in order", "LSB" if h[2] else "MSB",
             "lead the 98 parity bits" if h[4] else "follow the 98 parity bits"))


def codeword_bytes(data, ecc, h):
    """The codeword as bytes, first transmitted bit = MSB of byte 0."""
    data_lsb, data_swap, ecc_lsb, ecc_rev, pad_high = h
    if data_swap:
        d = bytearray(len(data))
        d[0::4], d[1::4], d[2::4], d[3::4] = data[3::4], data[2::4], data[1::4], data[0::4]
        data = bytes(d)
    if data_lsb:
        data = data.translate(BITREV)
    if ecc_rev:
        ecc = ecc[::-1]
    if ecc_lsb:
        ecc = ecc.translate(BITREV)
    if not pad_high:
        return data + ecc
    v = (int.from_bytes(data, "big") << PARITY_BITS) | (
        int.from_bytes(ecc, "big") & ((1 << PARITY_BITS) - 1))
    return v.to_bytes(len(data) + len(ecc), "big")


def discover(steps):
    """steps: list of (data, ecc). Returns [(degree, g, hypothesis)], best first."""
    found = []
    for h in hypotheses():
        cws = [int.from_bytes(codeword_bytes(d, e, h), "big") for d, e in steps]
        g = 0
        for c in cws[1:]:
            diff = strip_x(c ^ cws[0])
            if not diff:
                continue
            g = pgcd(g, diff) if g else diff
            if g.bit_length() - 1 < 14:
                break
        if g and 14 <= g.bit_length() - 1 <= 8 * ECC_BYTES:
            found.append((g.bit_length() - 1, g, h))
    found.sort(key=lambda f: (f[0] != PARITY_BITS, -f[0]))
    return found


# ---- dump parsing --------------------------------------------------------------

def read_dump(path):
    f = open(path, "rb")
    hdr = f.read(512)
    if hdr[:8] != b"ARKRAW1\0":
        sys.exit("%s: not an mtd_rawdump file" % path)
    v = struct.unpack_from("<16I", hdr, 8)
    h = dict(hdr_len=v[0], version=v[1], writesize=v[2], oobsize=v[3], erasesize=v[4],
             size=v[5], type=v[6], flags=v[7], first=v[8], count=v[9], reclen=v[10],
             have_stats=v[11], stats0=v[12:16])
    h["have_layout"], h["eccbytes"], h["oobavail"] = struct.unpack_from("<3I", hdr, 72)
    h["oobfree"] = [struct.unpack_from("<2I", hdr, 84 + 8 * i) for i in range(8)]
    h["eccpos"] = list(hdr[148:148 + 64])
    h["dev"] = hdr[212:276].split(b"\0")[0].decode("ascii", "replace")
    recs = []
    ws, oob = h["writesize"], h["oobsize"]
    while True:
        r = f.read(h["reclen"])
        if r[:4] != b"PAGE" or len(r) != h["reclen"]:
            trailer = r
            break
        page, flags = struct.unpack_from("<II", r, 4)
        recs.append((page, flags, r[16:16 + ws], r[16 + ws:16 + 2 * ws],
                     r[16 + 2 * ws:16 + 2 * ws + oob]))
    h["trailer_ok"] = trailer[:6] == b"ARKEND"
    if h["trailer_ok"]:
        (h["written"], h["errors"], _, c, fl, bb, bbt) = struct.unpack_from("<7I", trailer, 8)
        h["stats1"] = (c, fl, bb, bbt)
    return h, recs


def popcount(b):
    return bin(int.from_bytes(b, "big")).count("1")


def analyse(path, ref=None, max_steps=0):
    h, recs = read_dump(path)
    out("Dump %s: device %s, pages %d..%d (%d records), page %d OOB %d block %d" %
        (os.path.basename(path), h["dev"], h["first"], h["first"] + h["count"] - 1,
         len(recs), h["writesize"], h["oobsize"], h["erasesize"]))
    check(h["trailer_ok"] and len(recs) == h["count"], "dump complete (trailer present, record count matches)")
    if not check((h["writesize"], h["oobsize"], h["erasesize"]) == (PAGE, OOB, BLOCK),
                 "geometry is 2048 / 64 / 131072"):
        return 2
    if h["have_layout"]:
        want = list(range(ECC_OFF, ECC_OFF + 2 * ECC_BYTES))
        check(h["eccbytes"] == 2 * ECC_BYTES and h["eccpos"][:2 * ECC_BYTES] == want,
              "kernel ECC layout: %d ECC bytes at OOB %d..%d (model: 26 at 3..28)" %
              (h["eccbytes"], min(h["eccpos"][:h["eccbytes"]] or [0]),
               max(h["eccpos"][:h["eccbytes"]] or [0])))
        check(tuple(h["oobfree"][0]) == (32, 32), "kernel free OOB region: offset %d length %d "
              "(model: 32, 32)" % tuple(h["oobfree"][0]))
    else:
        out("  kernel ECC layout not available (ECCGETLAYOUT failed)")
    if h["have_stats"] and h["trailer_ok"]:
        out("  kernel ECC counters before/after: corrected %d/%d failed %d/%d "
            "(stock never updates them: its read ignores the decoder verdict)" %
            (h["stats0"][0], h["stats1"][0], h["stats0"][1], h["stats1"][1]))
    rerr = sum(1 for r in recs if r[1] & (F_ECC_ERR | F_RAW_ERR | F_OOB_ERR))
    check(rerr == 0, "no read errors recorded by the dump tool (%d pages)" % rerr)
    out("  pages in blocks the kernel reports bad: %d" % sum(1 for r in recs if r[1] & F_BLOCK_BAD))

    if ref:
        refimg = open(ref, "rb").read()
        bad = sum(1 for page, _, ecc, _, _ in recs
                  if refimg[page * PAGE:(page + 1) * PAGE] != ecc)
        check(bad == 0, "data read with ECC equals the reference image (%d of %d pages differ)" %
              (bad, len(recs)))

    # Raw read plausibility and bit flips.
    ident = sum(1 for _, _, ecc, raw, _ in recs if ecc == raw)
    flips_hist = {}
    erased_pages = erased_dirty = 0
    marker_bad = b2 = spill_nonff = free_nonff = 0
    spill_values = set()
    for _, flags, ecc, raw, oob in recs:
        if raw.count(0xFF) == PAGE:
            erased_pages += 1
            if oob.count(0xFF) != OOB:
                erased_dirty += 1
        if oob[:2] != b"\xff\xff" and not flags & F_BLOCK_BAD:
            marker_bad += 1
        b2 += oob[2] != 0xFF
        if oob[29:32] != b"\xff\xff\xff":
            spill_nonff += 1
        spill_values.add(oob[29:32])
        if oob[32:].count(0xFF) != 32:
            free_nonff += 1
        for s in range(PAGE // STEP):
            a, b = ecc[s * STEP:(s + 1) * STEP], raw[s * STEP:(s + 1) * STEP]
            if a != b:
                n = popcount(bytes(x ^ y for x, y in zip(a, b)))
                flips_hist[n] = flips_hist.get(n, 0) + 1
    out("Raw data against data read with ECC:")
    out("  identical pages %d of %d; steps with bit flips by count: %s" %
        (ident, len(recs), ", ".join("%d bit(s): %d" % kv for kv in sorted(flips_hist.items())) or "none"))
    many = sum(n for k, n in flips_hist.items() if k > STRENGTH)
    check(many == 0, "no step differs from its corrected data in more than %d bits (%d do)" %
          (STRENGTH, many))
    check(ident * 10 >= len(recs) * 9 or not recs,
          "raw read returns the same page as the ECC read in at least 90% of the pages "
          "(otherwise the stock raw path does not return the data area)")
    out("OOB bytes outside the ECC area:")
    out("  marker bytes 0..1 not ff ff in a block the kernel calls good: %d pages" % marker_bad)
    out("  byte 2 not ff: %d pages; bytes 29..31 not ff ff ff: %d pages (%d distinct values); "
        "bytes 32..63 not all ff: %d pages" % (b2, spill_nonff, len(spill_values), free_nonff))
    out("  pages with all-ff data: %d, of which %d have a non-ff OOB byte" %
        (erased_pages, erased_dirty))

    # Steps: (corrected data, stored ECC bytes, raw data).
    steps = []
    for _, flags, ecc, raw, oob in recs:
        if flags & (F_ECC_ERR | F_RAW_ERR | F_OOB_ERR):
            continue
        for s in range(PAGE // STEP):
            steps.append((ecc[s * STEP:(s + 1) * STEP],
                          oob[ECC_OFF + s * ECC_BYTES:ECC_OFF + (s + 1) * ECC_BYTES],
                          raw[s * STEP:(s + 1) * STEP]))
    programmed = [s for s in steps if not (s[2].count(0xFF) == STEP and s[1].count(0xFF) == ECC_BYTES)]
    erased = len(steps) - len(programmed)
    out("ECC steps: %d, of which %d erased (data and ECC bytes all ff), %d programmed" %
        (len(steps), erased, len(programmed)))

    # Model-free: equal data, equal ECC.
    seen = {}
    conflicts = groups = 0
    for d, e, _ in programmed:
        k = hashlib.sha1(d).digest()
        if k in seen:
            groups += 1
            if seen[k] != e:
                conflicts += 1
        else:
            seen[k] = e
    out("Model-free check: %d steps repeat the data of an earlier step" % groups)
    check(conflicts * 50 <= max(groups, 1),
          "steps with equal data carry equal ECC bytes (%d of %d differ; a few are ECC-byte bit flips)" %
          (conflicts, groups))

    distinct = list({hashlib.sha1(d).digest(): (d, e) for d, e, _ in programmed}.values())
    if len(distinct) < 8:
        out("  fewer than 8 distinct programmed steps: the code cannot be judged from this dump")
        return 2 if not FAILS else 1

    out("Code search (GF(2) GCD of codeword differences, 32 orderings, %d steps):" %
        min(len(distinct), 24))
    found = discover(distinct[:24])
    if not found and len(distinct) > 24:        # an ECC-byte bit flip in the sample?
        found = discover(distinct[24:48])
    if not check(bool(found), "a common generator polynomial exists for some ordering"):
        out("  no ordering gives a cyclic code: ECC bytes are not at OOB 3..28, the step is not "
            "1024 bytes, or the code is not what the note assumes")
        return 1
    for dg, g, hy in found[:4]:
        out("  candidate: degree %d with %s" % (dg, describe(hy)))
    dg, g, hy = found[0]
    check(dg == PARITY_BITS, "generator degree is %d (7-bit BCH over GF(2^14): 98)" % dg)
    res = identify(g)
    check(res["bch"] is not None and res["bch"][1] == STRENGTH,
          "the code is a BCH code correcting %d bits per 1024 bytes" % STRENGTH)

    table, tdg = rem_table(g)
    sample = programmed
    if max_steps and len(sample) > max_steps:
        k = len(sample) // max_steps
        sample = sample[::k][:max_steps]
    rems = [rem_bytes(codeword_bytes(d, e, hy), table, tdg) for d, e, _ in sample]
    common = max(set(rems[:200]), key=rems[:200].count)
    badsteps = sum(1 for r in rems if r != common)
    out("Every step against g (%d of %d programmed steps):" % (len(sample), len(programmed)))
    out("  remainder of a valid codeword: %s" %
        ("0 (linear code)" if common == 0 else "constant 0x%x (parity stored with a fixed offset)" % common))
    check(badsteps * 100 <= len(sample),
          "corrected data + stored ECC bytes form a codeword in at least 99%% of the steps "
          "(%d of %d do not: bit flips in ECC bytes, or pages stock could not correct)" %
          (badsteps, len(sample)))
    rawbad = sum(1 for (d, e, raw), r in zip(sample, rems) if raw != d and r == common)
    out("  steps whose raw data needed correction and whose corrected form is a codeword: %d" % rawbad)

    ones = rem_bytes(codeword_bytes(b"\xff" * STEP, b"\xff" * ECC_BYTES, hy), table, tdg)
    out("Erased step (1024 + 13 bytes of ff) under this code: %s" %
        ("a valid codeword: the hardware decoder should report it clean"
         if ones == common else
         "NOT a codeword: expect the hardware decoder to report erased pages as errors; "
         "the driver's erased-page check is required"))
    return 1 if FAILS else 0


def compare_dumps(a_path, b_path):
    """Record-by-record comparison of two dumps of the same pages, e.g. one
    taken under stock 3.4 and one through the 6.12 driver."""
    ha, ra = read_dump(a_path)
    hb, rb = read_dump(b_path)
    out("Comparing %s (%d pages from %d) with %s (%d pages from %d):" %
        (os.path.basename(a_path), len(ra), ha["first"], os.path.basename(b_path), len(rb), hb["first"]))
    b = {r[0]: r for r in rb}
    common = [(r, b[r[0]]) for r in ra if r[0] in b]
    check(bool(common) and len(common) == len(ra) == len(rb), "both dumps hold the same %d pages" % len(common))
    ecc = sum(1 for x, y in common if x[2] != y[2])
    oob = sum(1 for x, y in common if x[4] != y[4])
    oobecc = sum(1 for x, y in common if x[4][ECC_OFF:ECC_OFF + 2 * ECC_BYTES] != y[4][ECC_OFF:ECC_OFF + 2 * ECC_BYTES])
    rawpages = rawbits = 0
    for x, y in common:
        if x[3] != y[3]:
            rawpages += 1
            rawbits += popcount(bytes(p ^ q for p, q in zip(x[3], y[3])))
    badflag = sum(1 for x, y in common if (x[1] ^ y[1]) & F_BLOCK_BAD)
    check(ecc == 0, "data read with ECC identical (%d pages differ)" % ecc)
    check(oob == 0, "OOB identical, all 64 bytes (%d pages differ, %d of them inside the ECC bytes)" % (oob, oobecc))
    check(rawbits <= len(common) // 50,
          "raw data identical up to read noise (%d pages differ by %d bits in total)" % (rawpages, rawbits))
    check(badflag == 0, "bad-block verdict identical (%d pages differ)" % badflag)
    return 1 if FAILS else 0


# ---- self-test -----------------------------------------------------------------

def synth_dump(path, hy, ecc_off=ECC_OFF, pages=208, seed=1, offset=0):
    """A dump made with a known BCH code, ordering hy, some flips, erased pages."""
    rnd = random.Random(seed)
    g = bch_generator(0x4443, 14, 7)        # the kernel lib/bch.c default for m=14

    def ecc_for(data):
        d = codeword_bytes(data, b"\0" * ECC_BYTES, (hy[0], hy[1], 0, 0, 0))[:STEP]
        par = pmod(int.from_bytes(d, "big") << PARITY_BITS, g) ^ offset
        v = par if hy[4] else par << 6
        e = v.to_bytes(ECC_BYTES, "big")
        if hy[2]:
            e = e.translate(BITREV)
        if hy[3]:
            e = e[::-1]
        return e

    hdr = bytearray(512)
    hdr[:8] = b"ARKRAW1\0"
    reclen = 16 + 2 * PAGE + OOB
    struct.pack_into("<11I", hdr, 8, 512, 1, PAGE, OOB, BLOCK, pages * PAGE, 4, 0, 0, pages, reclen)
    struct.pack_into("<3I", hdr, 72, 1, 26, 32)
    struct.pack_into("<2I", hdr, 84, 32, 32)
    hdr[148:148 + 26] = bytes(range(3, 29))
    with open(path, "wb") as f:
        f.write(hdr)
        for p in range(pages):
            oob = bytearray(b"\xff" * OOB)
            if p % 8 == 7:
                data = b"\xff" * PAGE                    # erased
            else:
                data = bytes(rnd.getrandbits(8) for _ in range(PAGE))
                if p % 8 == 3:
                    data = data[:STEP] + b"\0" * STEP
                for s in range(2):
                    oob[ecc_off + 13 * s:ecc_off + 13 * (s + 1)] = ecc_for(data[s * STEP:(s + 1) * STEP])
            raw = bytearray(data)
            if p % 16 == 1:                              # 3 flips in step 0
                for _ in range(3):
                    raw[rnd.randrange(STEP)] ^= 1 << rnd.randrange(8)
            if p == 5:
                oob[ecc_off + 2] ^= 0x10                 # one flip in ECC bytes
            f.write(b"PAGE" + struct.pack("<3I", p, 0, 0) + data + bytes(raw) + bytes(oob))
        f.write(b"ARKEND\0\0" + struct.pack("<7I", pages, 0, 0, 0, 0, 0, 0) + b"\0" * 28)
    return g


def selftest():
    global FAILS
    tmp = tempfile.mkdtemp()
    ok = True
    cases = [((1, 0, 1, 0, 0), ECC_OFF, 0, 0), ((0, 0, 0, 0, 1), ECC_OFF, 0, 0),
             ((1, 1, 0, 1, 0), ECC_OFF, 0x155, 0), ((1, 0, 1, 0, 0), ECC_OFF + 1, 0, 1),
             ((0, 0, 1, 1, 1), ECC_OFF - 1, 0, 1)]
    for i, (hy, off, offset, want) in enumerate(cases):
        FAILS = []
        p = os.path.join(tmp, "t%d.rawdump" % i)
        synth_dump(p, hy, ecc_off=off, offset=offset)
        out("=== self-test %d: ordering %s, ECC at OOB %d, parity offset 0x%x: expect %s ===" %
            (i, hy, off, offset, "FAIL" if want else "pass"))
        rc = analyse(p)
        good = rc == want
        out("=== self-test %d: exit %d, %s ===\n" % (i, rc, "as expected" if good else "UNEXPECTED"))
        ok &= good
        os.unlink(p)
    os.rmdir(tmp)
    out("SELFTEST: %s" % ("passed" if ok else "FAILED"))
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dump", nargs="?")
    ap.add_argument("--ref", help="corrected reference image of the same partition (mtdN.bin)")
    ap.add_argument("--max-steps", type=int, default=20000,
                    help="check at most this many steps against g (0: all; default 20000)")
    ap.add_argument("--compare", metavar="OTHERDUMP", help="second dump of the same pages")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if not a.dump:
        ap.error("DUMP or --selftest required")
    if a.compare:
        rc = compare_dumps(a.dump, a.compare)
        out()
        out("RESULT: %s" % ("dumps agree" if rc == 0 else "DUMPS DIFFER: %s" % "; ".join(FAILS)))
        return rc
    rc = analyse(a.dump, a.ref, a.max_steps)
    out()
    out("RESULT: %s" % ("the model holds" if rc == 0 else
                        "MODEL NOT CONFIRMED: %s" % "; ".join(FAILS) if rc == 1 else
                        "dump cannot be judged"))
    return rc


if __name__ == "__main__":
    sys.exit(main())
