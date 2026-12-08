#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Cost measurement of the engine configurations (README.md section 5). Needs docker, and
# build.sh + smoke-test.sh to have run once (prepared sources in build/src, signals in
# build/smoke). Network is used only to build the image (qemu source, apt).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
spa=$(dirname "$here")
repo=$(rtk proxy git -C "$here" rev-parse --show-toplevel)
rtk proxy docker build -q -t p2000-aec3-bench:0.2 -f "$spa/Dockerfile.bench" "$spa"
mkdir -p "$spa/build/bench"
rtk proxy docker run --rm --network none -v "$repo:/repo:ro" -v "$spa/build/src:/output" -v "$spa/build:/b" \
    p2000-aec3-bench:0.2 sh -c '
        for v in base noassert; do
            sh /repo/audio/aec3-spa/bench/build-inside.sh $v
            sh /repo/audio/aec3-spa/bench/matrix-inside.sh $v > /b/bench/table-$v.txt
        done
        sh /repo/audio/aec3-spa/bench/variants-inside.sh vfpv4 unsafe lto > /b/bench/variants.txt'
cat "$spa/build/bench/table-base.txt"
