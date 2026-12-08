#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
"""Tabulate bench results. usage: table.py RESULT_DIR MATRIX [REFERENCE_DIR]
Cost = executed guest instructions minus the 'off' run (file loading, driver), relative to ns-agc2
of the reference directory (default: the same directory)."""
import re, sys

def total(d, label):
    return int(open("%s/%s.profile.txt" % (d, label)).readline().split()[1])

def quality(d, label):
    q = {}
    for line in open("%s/%s.quality.txt" % (d, label)):
        m = re.match(r"\s+(.*\S)\s+(-?[\d.]+)$", line)
        if m: q[m.group(1)] = float(m.group(2))
    return q

def main():
    d, matrix = sys.argv[1], sys.argv[2]
    ref_dir = sys.argv[3] if len(sys.argv) > 3 else d
    labels = [l.split()[0] for l in open(matrix) if l.strip() and not l.startswith("#")]
    ref = total(ref_dir, "ns-agc2") - total(ref_dir, "off")
    off = total(d, "off")
    print("%-20s %9s %7s | %6s %6s %6s | %6s %6s | %5s" % (
        "config", "Minsn/s", "rel", "ERLE", "ERLEcv", "ERLEend", "nearG", "dtG", "delay"))
    for label in labels:
        n = total(d, label) - off
        q = quality(d, label)
        print("%-20s %9.2f %7.3f | %6.1f %6.1f %6.1f | %6.1f %6.1f | %5.1f" % (
            label, n / 38.0 / 1e6, n / ref,
            q["echo-only ERLE 10-20 s (mic/out power)"], q["echo-only ERLE 2-6 s (during convergence)"],
            q["echo-only ERLE 35-38 s"], q["near-only: near-end gain (dB, LS fit)"],
            q["double-talk: near-end gain (dB, LS fit)"], q["engine delay (ms)"]))

if __name__ == "__main__":
    main()
