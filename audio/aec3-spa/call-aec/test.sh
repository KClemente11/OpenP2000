#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Offline check of the helper and the client config against PipeWire 1.4.2 (armhf, qemu-user).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
rtk proxy docker build -q -t p2000-aec3-pwtest:0.1 -f "$here/Dockerfile.pwtest" "$here"
rtk proxy docker run --rm --network none -v "$here/../build:/b:ro" -v "$here:/c:ro" \
    p2000-aec3-pwtest:0.1 timeout 300 sh /c/test-inside.sh
