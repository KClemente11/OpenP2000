#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build the P2000 diagnostic Linux 4.19 image (zImage + appended DTB + built-in
# initramfs) from the ArkMicro 4.19 tree (P305 project copy), pinned to one commit, for kboot.
# Output: kernel-boot/build/k419/zImage-diag (and config, dtb, verify.txt).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT="$HERE/../build/k419"
IMAGE=p2000-k419:0.3	# kernel-boot/k419/Dockerfile
VOLUME=${K419_SRC_VOLUME:-p2000-k419-src}
REPO=https://github.com/yogihybo/linux-arkmicro.git
COMMIT=fee2b89efd2ad51269e32789dc004aad5cfc3eca
mkdir -p "$OUT"
docker image inspect "$IMAGE" >/dev/null 2>&1 || docker build -q -t "$IMAGE" "$HERE"
docker volume create "$VOLUME" >/dev/null
docker run --rm -v "$VOLUME":/src -v "$HERE":/k419:ro -v "$OUT":/out \
  -e REPO="$REPO" -e COMMIT="$COMMIT" "$IMAGE" sh /k419/inner.sh
echo "zImage-diag sha256: $(shasum -a 256 "$OUT/zImage-diag" | cut -d' ' -f1)"
