#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# ota-host-test.sh - host tests of the addon package format and its verifier
# (research/ota-updates.md, "Implementation (offline)"):
#
#   rtk proxy sh kernel-boot/k612/ota/ota-host-test.sh
#
# In the build image p2000-k419:0.3 (gcc, python3, openssl, mksquashfs 4.5):
#   1. p2000-ota built for the host (glibc, -Wall -Wextra -Werror) and for the
#      unit (ARM, static, the kernel's nolibc, as the initramfs gets it): the
#      size of the unit's binary is printed;
#   2. ota_host_test.py: throwaway Ed25519 keys made in the container's /tmp
#      (never a real signing key), make-package.py builds and refusals, and
#      p2000-ota verify on the good package and every bad one (signature,
#      manifest, payload, truncation, extra entries, compressor, xattrs,
#      downgrade, minimum root, kernel and module ids, size, paths, syntax).
# Output: kernel-boot/build/k612/ota/host-test.txt (ignored). Touches no unit.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$HERE/../../build/k612/ota
mkdir -p "$OUT"
docker run --rm -v p2000-k612-src:/s:ro -v "$HERE":/ota:ro -v "$OUT":/out p2000-k419:0.3 sh -euc '
cd /tmp
gcc -std=gnu11 -O2 -Wall -Wextra -Werror -o p2000-ota-host /ota/p2000-ota.c /ota/monocypher/monocypher.c /ota/monocypher/monocypher-ed25519.c
NL=/s/linux-6.12.118/tools/include/nolibc
arm-linux-gnueabihf-gcc -Os -static -nostdlib -fno-asynchronous-unwind-tables -fno-ident -ffunction-sections -fdata-sections \
  -Wl,--gc-sections -Wall -Wextra -Werror -I /ota/nolibc-shim -I $NL -include $NL/nolibc.h -DP2000_NOLIBC \
  -o /out/p2000-ota /ota/p2000-ota.c /ota/monocypher/monocypher.c /ota/monocypher/monocypher-ed25519.c -lgcc
arm-linux-gnueabihf-strip /out/p2000-ota
set +e
{
  echo "== p2000-ota for the unit: $(wc -c < /out/p2000-ota) bytes, static ARM ($(sha256sum /out/p2000-ota | cut -c1-16))"
  python3 -I /ota/ota_host_test.py /tmp/p2000-ota-host /ota/make-package.py /tmp/w
} > /out/host-test.txt 2>&1; rc=$?
rm -rf /tmp/w
cat /out/host-test.txt
exit $rc'
