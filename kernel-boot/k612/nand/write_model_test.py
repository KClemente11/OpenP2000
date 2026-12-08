#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Host model of the write path's on-flash format (research/persistent-state.md).

  write_model_test.py OOBFILTER DUMP [DUMP ...]
  write_model_test.py --blocktest-oob "HEX" DUMP [DUMP ...]
      (on-unit rehearsal, research/persistent-state.md section 7 step 3: the
      OOB of page 0 that "p2000-statefs blocktest" printed, against the model's
      code for the tool's pattern; the dumps only fit the model's offset)

DUMP: mtd_rawdump files of partitions stock or U-Boot programmed on the unit
(nand-raw-20261124: mtd1 U-Boot, mtd3 U-Boot-Env, mtd4 arkdata, mtd5 kernel,
mtd11 Unicode; mtd0 is in the boot ROM's format and is skipped).
OOBFILTER: the host build of nand/wguard-test.c ("oob" mode), i.e. the
driver's own ark_wg_oob_ecc, extracted from ark_nand_ro.c.

For every programmed page of every dump:
  1. the 7-bit BCH encoder model (generator of GF(2^14), primitive 0x4443,
     t = 7, data bits LSB first, parity stored LSB first with a fixed offset,
     as decode_rawdump.py identified the code) computes the 13 code bytes of
     each 1024-byte step from the page's data;
  2. the model's 16-byte "encoder output" per step (13 code bytes, then the
     3 tail bytes the hardware spills, taken as ff ff ff) goes through the
     driver's OOB assembly with an all-ff caller OOB, as UBI writes;
  3. the result must equal the 64 OOB bytes on the flash, byte for byte.
Erased pages must read as all ff in data and OOB (the driver never needs to
program them; an all-ff page programmed would give all-ff OOB, checked too).

What this proves: the format the driver assembles is the format already on
the unit's flash, given an encoder that outputs the stock code bytes in the
stock read-out order. What it cannot prove: that the ARK encoder, driven by
the driver's register sequence, outputs exactly those bytes. That is only
shown on the unit (the driver reads every programmed page back through the
hardware decoder; research/persistent-state.md section 7, step 3).
Output: counts and hashes only. Exit 0 if every check holds. Standard library.
"""
import hashlib
import importlib.util
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("decode_rawdump", os.path.join(HERE, "decode_rawdump.py"))
dr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dr)

STEP, ECC_BYTES, PARITY = 1024, 13, 98
HYP = (1, 0, 1, 0, 0)  # data LSB first, no swap, ECC LSB first, in order, 6 pad bits after the parity
G = dr.bch_generator(0x4443, 14, 7)
TABLE, DG = dr.rem_table(G)
FAILS = []
# Pages not in the normal format: the first page of the U-Boot partition differs from the
# model in 38 of 104 bits in both steps (written by the updater's "uboot" step; the boot
# chain reads it, stock's read path never checks ECC). They are reported, not used.
OTHER_FORMAT = {("mtd1.rawdump", 0)}


def check(ok, what):
    print("%s %s" % ("ok" if ok else "FAIL", what))
    if not ok:
        FAILS.append(what)


def parity_raw(data):
    """D(x) * x^98 mod g for a 1024-byte step, in the hypothesis' bit order."""
    d = data.translate(dr.BITREV)
    return dr.pmod(int.from_bytes(d, "big") << PARITY, G)


def stored_bits(ecc):
    """The 104 stored bits as an integer in codeword order (ECC LSB first, in order)."""
    return int.from_bytes(ecc.translate(dr.BITREV), "big")


class Encoder:
    """The 13 code bytes as the controller stores them: parity XOR a constant K, then 6 pad bits."""

    def __init__(self, k_parity, pad):
        self.k, self.pad = k_parity, pad

    def code(self, data):
        v = ((parity_raw(data) ^ self.k) << 6) | self.pad
        return v.to_bytes(ECC_BYTES, "big").translate(dr.BITREV)


def pattern(page, n=2048):
    """p2000-statefs.c pattern(): xorshift32 seeded with 0x9e3779b9 * (page + 1)."""
    x = (0x9e3779b9 * (page + 1)) & 0xffffffff
    out = bytearray(n)
    for i in range(n):
        x ^= (x << 13) & 0xffffffff
        x ^= x >> 17
        x ^= (x << 5) & 0xffffffff
        out[i] = x & 0xff
    return bytes(out)


def fit(paths):
    for path in paths:
        h, recs = dr.read_dump(path)
        for page, flags, data, raw, oob in recs:
            if data != b"\xff" * 2048 and (os.path.basename(path), page) not in OTHER_FORMAT:
                s0 = stored_bits(oob[3:16])
                return Encoder(parity_raw(data[:STEP]) ^ (s0 >> 6), s0 & 0x3f)
    sys.exit("no programmed page to fit the model on")


def blocktest_oob(hexstr, paths):
    oob = bytes.fromhex(hexstr.replace(" ", ""))
    if len(oob) != 64:
        sys.exit("the OOB must be 64 bytes of hex")
    enc = fit(paths)
    data = pattern(0)
    want = bytearray(b"\xff" * 64)
    for s in range(2):
        want[3 + 13 * s:16 + 13 * s] = enc.code(data[s * STEP:(s + 1) * STEP])
    check(oob[3:29] == bytes(want[3:29]), "blocktest page 0: the unit's hardware code bytes (OOB 3..28) = the stock code of the pattern")
    check(oob[:3] == b"\xff" * 3 and oob[29:] == b"\xff" * 35, "blocktest page 0: OOB 0..2 and 29..63 are ff, as on every stock page")
    print("RESULT %s" % ("PASS" if not FAILS else "FAIL: " + "; ".join(FAILS)))
    return 1 if FAILS else 0


def main():
    if len(sys.argv) >= 4 and sys.argv[1] == "--blocktest-oob":
        return blocktest_oob(sys.argv[2], sys.argv[3:])
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    filt = sys.argv[1]
    pages = []  # (dump, page, data, oob)
    for path in sys.argv[2:]:
        h, recs = dr.read_dump(path)
        check(h["trailer_ok"] and h["writesize"] == 2048 and h["oobsize"] == 64,
              "%s: complete dump, 2048+64 (%d pages, %s)" % (os.path.basename(path), len(recs), h["dev"]))
        for page, flags, data, raw, oob in recs:
            pages.append((os.path.basename(path), page, data, raw, oob))
    erased = [p for p in pages if p[2] == b"\xff" * 2048]
    other = [p for p in pages if (p[0], p[1]) in OTHER_FORMAT]
    prog = [p for p in pages if p[2] != b"\xff" * 2048 and (p[0], p[1]) not in OTHER_FORMAT]
    for name, page, data, raw, oob in other:
        print("not used (other format, see OTHER_FORMAT): %s page %d" % (name, page))
    check(all(p[4] == b"\xff" * 64 for p in erased), "%d erased pages: OOB all ff" % len(erased))
    check(all(p[2] == p[3] for p in prog), "%d programmed pages: raw data = ECC-read data (no bit flip to undo)" % len(prog))

    # Fit the stored-parity offset and the pad bits on the first programmed step,
    # then require every other step of every dump to agree.
    d0, e0 = prog[0][2][:STEP], prog[0][4][3:3 + ECC_BYTES]
    s0 = stored_bits(e0)
    enc = Encoder(parity_raw(d0) ^ (s0 >> 6), s0 & 0x3f)
    check(True, "fitted offset K = 0x%025x, pad bits 0x%02x (from %s page %d step 0)" %
          (enc.k, enc.pad, prog[0][0], prog[0][1]))
    allff = enc.code(b"\xff" * STEP)
    check(allff == b"\xff" * ECC_BYTES, "model: an all-ff step encodes to 13 bytes of ff (erased pages are codewords)")

    # Build the filter input: caller OOB all ff (UBI gives none), model output + ff ff ff spill.
    recs, want = bytearray(), []
    bad_steps = 0
    for name, page, data, raw, oob in prog + erased[:8]:
        codes = []
        for s in range(2):
            c = enc.code(data[s * STEP:(s + 1) * STEP])
            if c != oob[3 + 13 * s:16 + 13 * s]:
                bad_steps += 1
            codes.append(c + b"\xff\xff\xff")
        recs += b"\xff" * 64 + codes[0] + codes[1]
        want.append(oob)
    check(bad_steps == 0, "model code bytes = stored code bytes in all %d steps of %d programmed pages (%d differ)" %
          (2 * len(prog), len(prog), bad_steps))
    per = {}
    for name, page, data, raw, oob in prog:
        n = sum(1 for s in range(2) if enc.code(data[s * STEP:(s + 1) * STEP]) != oob[3 + 13 * s:16 + 13 * s])
        per[name] = per.get(name, 0) + n
    print("steps that differ per dump: %s" % ", ".join("%s %d" % kv for kv in sorted(per.items())))
    for name, page, data, raw, oob in prog:
        for s in range(2):
            c, st = enc.code(data[s * STEP:(s + 1) * STEP]), oob[3 + 13 * s:16 + 13 * s]
            if c != st:
                bits = sum(bin(a ^ b).count("1") for a, b in zip(c, st))
                print("  differs: %s page %d step %d: %d of 104 stored bits; data %s" %
                      (name, page, s, bits, "all 00" if data[s * STEP:(s + 1) * STEP] == bytes(STEP) else "programmed"))
    r = subprocess.run([filt, "oob"], input=bytes(recs), capture_output=True)
    got = [r.stdout[i:i + 64] for i in range(0, len(r.stdout), 64)]
    check(r.returncode == 0 and len(got) == len(want), "driver OOB assembly ran on %d pages" % len(want))
    diff = sum(1 for a, b in zip(got, want) if a != b)
    check(diff == 0, "driver OOB = flash OOB byte for byte (all 64 bytes) in %d of %d pages (%d differ)" %
          (len(want) - diff, len(want), diff))
    by = {}
    for name, page, data, raw, oob in prog:
        by[name] = by.get(name, 0) + 1
    print("programmed pages per dump: %s" % ", ".join("%s %d" % kv for kv in sorted(by.items())))
    print("sha256 of the assembled OOB stream: %s" % hashlib.sha256(r.stdout).hexdigest())
    # Negative controls: the comparison must catch a wrong layout.
    shifted = bytearray(recs)
    for i in range(0, len(shifted), 96):
        shifted[i + 64:i + 96] = shifted[i + 65:i + 96] + b"\xff"
    r2 = subprocess.run([filt, "oob"], input=bytes(shifted), capture_output=True)
    got2 = [r2.stdout[i:i + 64] for i in range(0, len(r2.stdout), 64)]
    check(sum(1 for a, b in zip(got2, want[:len(prog)]) if a != b) == len(prog),
          "negative control: encoder bytes one position off -> every programmed page differs")
    print("RESULT %s" % ("PASS" if not FAILS else "FAIL: " + "; ".join(FAILS)))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
