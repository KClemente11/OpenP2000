#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build the PROFILING variant of the 6.12 spike and a static perf for the unit,
# WITHOUT touching the spike's build:
#
#   rtk proxy sh kernel-boot/k612/perf/build.sh
#
# - The spike's source volume (p2000-k612-src: kernel tree + build tree) is
#   mounted read-only and copied into a volume of our own,
#   p2000-k612-perf-scratch, but only if it still holds the spike image named
#   by BASE below (zImage + appended DTB). The default build
#   (kernel-boot/k612/build.sh) and its output kernel-boot/build/k612/ are
#   never written.
# - In the copy only, the spike's exact .config gets PERF_EVENTS, the ARM PMU
#   driver (HW_PERF_EVENTS, ARMv7 PMU) and KALLSYMS_ALL; zImage, DTBs, every
#   module and the out-of-tree modules are rebuilt, and the variant's own
#   module groups are embedded in its initramfs (second pass, as the
#   spike's). Modules of the default spike must NOT be loaded into this
#   kernel (same vermagic string, different struct layouts): it gets its own
#   module groups, same names and order.
# - zImage-spike-perf-pmu: the same kernel with an opt-in device tree that
#   adds the Cortex-A5 PMU without an interrupt (counting only; perf/*.dts).
# - perf (tools/perf of the same 6.12.118 tree): static armhf, no libelf,
#   libtraceevent, python, perl, slang, libunwind, libdw, libbpf or zlib.
# - Output: kernel-boot/build/k612/perf/ (ignored by Git), checked by
#   P2000_VARIANT=perf kernel-boot/k612/verify.sh (verify.txt there).
# See kernel-boot/k612/research/profiling-perf.md.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
K612=$(cd "$HERE/.." && pwd)
SPIKE_OUT="$K612/../build/k612"
OUT="$SPIKE_OUT/perf"
IMAGE=p2000-k419:0.3		# gcc 12 arm-linux-gnueabihf, as kernel-boot/k612/build.sh
SRC=p2000-k612-src
SCRATCH=p2000-k612-perf-scratch
# The spike image (zImage + ark1668-p2000-spike.dtb) the variant is derived from:
# 2026-11-24 night, ADCR0 writable at run time (before: 8eed3a46c99bd685bf74b755c8a6a6b71586950214a30bb2e3ff3b09677a45be,
# /lib listed before /lib/p2000 in the initramfs (the autostart's
# helper scripts were dropped at unpack; before: 8d2d06c29053ff31a0e9f3e45116f4f5c1d60450df624864a6e161c80a99c0cf,
# the autostart and the module groups in the initramfs,
# research/autostart.md; before that: e637868c31061b214e34b636bb60ecd56acea9ebb6d351b2d4a0263191d35c72,
# squashfs LZ4/zstd and the quiet init, and cc78ade4f20a172840be7647986735f0e4ec6df61d9defd02bb7829fdc75d38c).
BASE=b3d597c332c8463e8ccb603ec94d8e79c3cfadbaaabf1167b709de07094c2524
docker volume inspect "$SRC" >/dev/null 2>&1 || { echo "run kernel-boot/k612/build.sh first ($SRC missing)" >&2; exit 1; }
[ "$(shasum -a 256 "$SPIKE_OUT/zImage-spike" | cut -d' ' -f1)" = "$BASE" ] ||
  { echo "kernel-boot/build/k612/zImage-spike is not $BASE; update BASE deliberately" >&2; exit 1; }
grep -q '^VERIFIED$' "$SPIKE_OUT/verify.txt" || { echo "kernel-boot/build/k612/verify.txt is not VERIFIED" >&2; exit 1; }
mkdir -p "$OUT"
docker volume create "$SCRATCH" >/dev/null
docker run --rm -v "$SRC":/orig:ro -v "$SCRATCH":/src -v "$K612":/k612:ro -v "$SPIKE_OUT":/spike:ro -v "$OUT":/out \
  -e BASE="$BASE" "$IMAGE" sh /k612/perf/inner.sh
echo "default zImage-spike sha256 (unchanged): $(shasum -a 256 "$SPIKE_OUT/zImage-spike" | cut -d' ' -f1)"
(cd "$OUT" && shasum -a 256 zImage-spike-perf zImage-spike-perf-i2cgpio2 zImage-spike-perf-pmu vmlinux perf perf.unstripped > SHA256SUMS && cat SHA256SUMS)
ls -l "$OUT/zImage-spike-perf" "$SPIKE_OUT/zImage-spike" "$OUT/perf"
tail -n 1 "$OUT/verify.txt"
