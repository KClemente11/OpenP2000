#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Inside p2000-aec3-bench: run one configuration under qemu-arm with the instruction
# profile, then score the output.   run-inside.sh VARIANT LABEL [key=value ...]
# /b = audio/aec3-spa/build (signals in /b/smoke, results in /b/bench).
set -eu
variant=$1; label=$2; shift 2
dir=/output/bench/$variant
res=/b/bench/$variant
mkdir -p "$res"
/opt/qemu/bin/qemu-arm -cpu cortex-a7 -plugin /output/bench/insn-profile.so,out="$res/$label.prof" \
    "$dir/aec-bench" /b/smoke/far.f32 /b/smoke/mic.f32 "$res/$label.f32" "$@" > "$res/$label.run.txt"
python3 -I /repo/audio/aec3-spa/bench/symbolize.py "$dir/aec-bench.nm" "$res/$label.prof" --top 25 > "$res/$label.profile.txt"
python3 -I /repo/audio/aec3-spa/analyze.py /b/smoke "$res/$label.f32" "$label" > "$res/$label.quality.txt"
rm -f "$res/$label.prof" "$res/$label.f32"
head -1 "$res/$label.profile.txt" | sed "s|^|$variant/$label |"
