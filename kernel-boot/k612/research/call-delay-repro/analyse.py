#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# analyse.py OUTDIR TAG...: downlink and uplink click delays of call_delay_repro runs.
# Downlink: click k (pushed at push_t0 + k s) found in the ark_dac.monitor recording.
# Uplink: click arrivals at the receiver, against the steady 1 s spacing of the click source.
import array, math, re, statistics, sys

def clicks_in(raw_path, rate=48000):
    a = array.array('h'); a.frombytes(open(raw_path, 'rb').read())
    left = a[0::2]
    out, quiet, n, blk = [], 0, 0, 48
    thr = 1.0e6
    while n + 1300 < len(left):
        e = sum(v * v for v in left[n:n + blk]) / blk
        if e > thr and quiet >= rate // 5:
            win = left[n:n + 1200]
            best = max(range(8), key=lambda k: goertzel(win, 500 + 250 * k, rate))
            out.append((n * 1000.0 / rate, best))
            quiet = 0; n += 1300; continue
        quiet = quiet + blk if e <= thr else 0
        n += blk
    return out

def goertzel(x, f, rate):
    w = 2 * math.pi * f / rate; c = 2 * math.cos(w); s1 = s2 = 0.0
    for v in x:
        s0 = v + c * s1 - s2; s2 = s1; s1 = s0
    return s1 * s1 + s2 * s2 - c * s1 * s2

def unwrap(times_idx, t_of_k0, guess_delay=0.0):
    # times_idx: [(t_ms, idx)]: absolute k with k%8 == idx nearest to the time, allowing 0..7 s of delay
    res = []
    for t, idx in times_idx:
        approx = (t - t_of_k0) / 1000.0
        cands = [k for k in range(int(approx) - 8, int(approx) + 2) if k % 8 == idx and -0.5 <= approx - k < 7.5]
        if cands:
            k = max(cands)
            res.append((k, t - t_of_k0 - 1000.0 * k))
    return res

def summary(name, pairs, stall, wall):
    # pairs (k, delay); wall(k, delay) -> wall ms of that click's arrival; stall (start, end) wall ms
    if not pairs:
        print(f"  {name}: no clicks"); return
    pre = [d for k, d in pairs if stall is None or wall(k, d) < stall[0]] or [pairs[0][1]]
    first = statistics.median(pre[:8])
    rel = [(k, d - first) for k, d in pairs]
    before = [d - first for k, d in pairs if stall is None or wall(k, d) < stall[0]]
    after = [d - first for k, d in pairs if stall is not None and wall(k, d) > stall[1] + 3000]
    last5 = [d for k, d in rel][-5:]
    print(f"  {name}: {len(pairs)} clicks; extra delay vs before the stall (ms): before stall median "
          f"{statistics.median(before) if before else float('nan'):.0f}; "
          f">3 s after the stall median {statistics.median(after) if after else float('nan'):.0f}; last 5 {[round(x) for x in last5]}")
    print(f"    per click (k: ms) " + " ".join(f"{k}:{d:.0f}" for k, d in rel))

def rtp_receiver(d, tag, rate=16000):
    # A receiver that plays each packet at a fixed offset from its RTP timestamp and never drops:
    # a late packet pushes the offset (its delay) up for good. Offset = arrival - ts/rate.
    rows = [tuple(int(x) for x in m) for m in re.findall(r'^pkt (\d+) (\d+) (\d+)', open(f"{d}/{tag}.rx.txt").read(), re.M)]
    if not rows: return
    ts0 = rows[0][2]
    offs = [a - ((ts - ts0) % 2**32) * 1000.0 / rate for a, _, ts in rows]
    base = min(offs[:100])
    seq_gaps = sum(((rows[i][1] - rows[i-1][1]) % 65536) - 1 for i in range(1, len(rows)))
    print(f"  uplink RTP: a receiver that plays by RTP timestamp ends {max(offs) - base:.0f} ms behind its start"
          f" (last packet {offs[-1] - base:.0f} ms); {seq_gaps} packets shown lost by sequence gaps")

def bursts(d, tag):
    # uplink packets per 200 ms window around the largest burst; a steady uplink sends 10
    rx = open(f"{d}/{tag}.rx.txt").read()
    at = [int(x) for x in re.findall(r'^pkt (\d+)', rx, re.M)]
    if not at: return
    w = {}
    for a in at: w[a // 200] = w.get(a // 200, 0) + 1
    top = max(w, key=w.get)
    print(f"  uplink packets: {len(at)}; largest 200 ms window holds {w[top]} packets (steady 10) at {top*200} ms;"
          f" windows with >15: {sum(1 for v in w.values() if v > 15)}")

for tag in sys.argv[2:]:
    d = sys.argv[1]
    meta = dict(l.split()[:2] for l in open(f"{d}/{tag}.meta") if len(l.split()) >= 2 and l.split()[0] in ('rec_start', 'stall_start', 'stall_end'))
    err = open(f"{d}/{tag}.err").read()
    t0 = int(re.search(r'push t0 (\d+)', err).group(1))
    rec0 = int(meta['rec_start'])
    stall = None
    if 'stall_start' in meta:
        stall = (int(meta['stall_start']), int(meta['stall_end']))
    print(f"== {tag}  stall {stall and ((stall[0]-t0)/1000, (stall[1]-stall[0]))} (s after push start, ms long)")
    dl = [(rec0 + t, i) for t, i in clicks_in(f"{d}/{tag}.raw")]
    dlp = unwrap(dl, t0)
    if dlp:
        print(f"  downlink absolute delay of the first click {dlp[0][1]:.0f} ms (includes parec start offset)")
    summary("downlink", dlp, stall, lambda k, d: t0 + 1000 * k + d)
    rxw = re.search(r'first packet wall (\d+)', open(f"{d}/{tag}.rx.err").read())
    rx = [(float(m.group(2)) + int(rxw.group(1)), int(m.group(1))) for m in re.finditer(r'click (\d) arrival_ms (\d+)', open(f"{d}/{tag}.rx.txt").read())] if rxw else []
    if rx:
        # the click source runs on its own; align by the first click's index
        t_k0 = rx[0][0] - 1000.0 * rx[0][1]
        up = unwrap(rx, t_k0)
        summary("uplink", up, stall, lambda k, dd: t_k0 + 1000 * k + dd)
    for l in err.splitlines():
        if re.search(r'late|dropped|lost|cpu|built', l):
            print("   ", l)
    bursts(d, tag)
    rtp_receiver(d, tag)
