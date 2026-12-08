#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Inside p2000-aec3-bench: run every line of matrix.txt for VARIANT (parallel), then print a table.
set -eu
variant=$1
grep -v '^#' /repo/audio/aec3-spa/bench/matrix.txt | grep . | \
    xargs -P "$(nproc)" -L 1 sh /repo/audio/aec3-spa/bench/run-inside.sh "$variant" > /dev/null
python3 -I /repo/audio/aec3-spa/bench/table.py "/b/bench/$variant" /repo/audio/aec3-spa/bench/matrix.txt /b/bench/base
