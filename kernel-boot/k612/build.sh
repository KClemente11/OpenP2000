#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build the P2000 Linux 6.12 spike image (zImage + appended DTB + built-in
# initramfs) for kboot, from the pinned kernel.org 6.12 LTS release plus the
# minimal ARK1668 support in k612/src. Output: kernel-boot/build/k612/.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT="$HERE/../build/k612"
IMAGE=p2000-k419:0.3	# same cross toolchain image as the 4.19 work (gcc 12, bookworm)
VOLUME=${K612_SRC_VOLUME:-p2000-k612-src}	# release/build-release.sh uses volumes of its own
VERSION=6.12.118
SHA256=08308460320e852ac0745b2be3c7ae1cd81bdad713506ed7d817ba1ec9e1a5a5	# kernel.org sha256sums.asc
mkdir -p "$OUT/dl"
# Small external inputs, fetched once with curl (git.kernel.org refuses
# scripted HTTP clients without a browser-like client); inner.sh checks hashes.
[ -f "$OUT/dl/rtw8821c_fw-20261019.bin" ] || curl -fsS -o "$OUT/dl/rtw8821c_fw-20261019.bin" \
  "https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/rtw88/rtw8821c_fw.bin?h=20261019"
[ -f "$OUT/dl/rtl8761b_fw-20261019.bin" ] || curl -fsS -o "$OUT/dl/rtl8761b_fw-20261019.bin" \
  "https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/rtl_bt/rtl8761b_fw.bin?h=20261019"
[ -f "$OUT/dl/rtl8761b_config-20261019.bin" ] || curl -fsS -o "$OUT/dl/rtl8761b_config-20261019.bin" \
  "https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/rtl_bt/rtl8761b_config.bin?h=20261019"
[ -f "$OUT/dl/wireless-regdb-2026.09.03.tar.xz" ] || curl -fsS -o "$OUT/dl/wireless-regdb-2026.09.03.tar.xz" \
  "https://mirrors.edge.kernel.org/pub/software/network/wireless-regdb/wireless-regdb-2026.09.03.tar.xz"
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "build.sh: build $IMAGE first (kernel-boot/k419/build.sh)" >&2; exit 1; }
docker volume create "$VOLUME" >/dev/null
# The ARK LCD driver comes from the P305 project's 4.19 tree (the k419 source volume).
docker volume inspect "${K419_SRC_VOLUME:-p2000-k419-src}" >/dev/null 2>&1 || { echo "build.sh: run kernel-boot/k419/build.sh first (P305 project source volume)" >&2; exit 1; }
docker run --rm -v "$VOLUME":/src -v "${K419_SRC_VOLUME:-p2000-k419-src}":/src419:ro -v "$HERE":/k612:ro -v "$HERE/../k419":/k419:ro -v "$OUT":/out \
  -e VERSION="$VERSION" -e SHA256="$SHA256" "$IMAGE" sh /k612/inner.sh
echo "zImage-spike sha256: $(shasum -a 256 "$OUT/zImage-spike" | cut -d' ' -f1)"
