#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# qemu-user (docker --platform linux/arm/v7, Debian trixie armhf, the stick root's
# userland) smoke test of the built plugin through the SPA ABI: synthetic echo, scored
# for echo reduction, for every profile. The three stage selections of the proven
# profile must reproduce the outputs of the first plugin version bit for bit when those
# are present (build/smoke/reference-v1/). Emulator wall time is not a CPU measurement.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
build="$here/build"
mkdir -p "$build/smoke"
python3 -I "$here/gen_signals.py" "$build/smoke"
run() {  # label library key=value...
    label=$1; lib=$2; shift 2
    rtk proxy docker run --rm --platform linux/arm/v7 --network none -v "$build:/b:ro" \
        -v "$build/smoke:/s" debian:trixie-slim \
        /b/spa-aec-smoke "/b/$lib" /s/far.f32 /s/mic.f32 "/s/out-$label.f32" "$@"
    python3 -I "$here/analyze.py" "$build/smoke" "$build/smoke/out-$label.f32" "$label $*" | tee "$build/smoke/result-$label.txt"
}
for post in none ns ns-agc2; do
    run "$post" libspa-aec-p2000.so "p2000.post=$post"
    ref="$build/smoke/reference-v1/out-$post.f32"
    if [ -f "$ref" ]; then
        cmp "$ref" "$build/smoke/out-$post.f32" && echo "  identical to the first plugin version: $post"
    fi
done
run fast libspa-aec-p2000.so p2000.profile=fast
run aecm libspa-aec-p2000.so p2000.profile=aecm
if [ -f "$build/libspa-aec-p2000.unsafe-math.so" ]; then
    run fast-unsafe-math libspa-aec-p2000.unsafe-math.so p2000.profile=fast
    run ns-agc2-unsafe-math libspa-aec-p2000.unsafe-math.so p2000.post=ns-agc2
fi
