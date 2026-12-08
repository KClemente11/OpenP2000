#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Inside p2000-aec3-bench: build the compiler variants and run a reduced matrix on each.
set -eu
labels='off|aec3|ns|ns-agc2|ns-only|profile-fast|profile-aecm'
for variant in "$@"; do
    sh /repo/audio/aec3-spa/bench/build-inside.sh "$variant"
    grep -v '^#' /repo/audio/aec3-spa/bench/matrix.txt | grep -E "^($labels) " | \
        xargs -P "$(nproc)" -L 1 sh /repo/audio/aec3-spa/bench/run-inside.sh "$variant" > /dev/null
    grep -E "^($labels) " /repo/audio/aec3-spa/bench/matrix.txt > "/b/bench/$variant/matrix.txt"
    python3 -I /repo/audio/aec3-spa/bench/table.py "/b/bench/$variant" "/b/bench/$variant/matrix.txt" /b/bench/base
done
