#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build the H.264 decode test pack for the 4.19 diagnostic image:
#   build/k419/h264/p2000-h264test      harness, linked against the unit's glibc 2.27
#   build/k419/h264/lib/...             the unit's loader, libc and libdl
#   build/k419/h264/usr/lib/libmfc.so   the unit's Hantro decoder library
#   build/k419/h264/clip.h264           a 10 s 1280x480 30 fps H.264 test clip
#   build/k419/h264/clip.crc            CRC-32 of each picture of a software decode
#   build/k419/h264/MANIFEST.sha256
# The stock files come from an extracted vendor rootfs that the user supplies
# (STOCK_ROOTFS, or an untracked local firmware/extracted tree); it is not part
# of this repository. Nothing here is sent anywhere.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT="$HERE/../../build/k419/h264"
TOP=$(git -C "$HERE" rev-parse --show-toplevel)
MAIN=$(git -C "$HERE" worktree list --porcelain | sed -n '1s/^worktree //p')
STOCK=${STOCK_ROOTFS:-}
for c in "$TOP" "$MAIN"; do
  [ -n "$STOCK" ] && break
  [ -f "$c/firmware/extracted/rootfs/1659688843/rootfs/usr/lib/libmfc.so" ] && STOCK="$c/firmware/extracted/rootfs/1659688843/rootfs"
done
[ -n "$STOCK" ] || { echo "set STOCK_ROOTFS to the extracted vendor rootfs" >&2; exit 1; }
rm -rf "$OUT" && mkdir -p "$OUT/lib" "$OUT/usr/lib"
cp "$STOCK/lib/ld-2.27.so" "$OUT/lib/ld-linux-armhf.so.3" && chmod 755 "$OUT/lib/ld-linux-armhf.so.3"
cp "$STOCK/lib/libc-2.27.so" "$OUT/lib/libc.so.6"
cp "$STOCK/lib/libdl-2.27.so" "$OUT/lib/libdl.so.2"
cp "$STOCK/usr/lib/libmfc.so" "$OUT/usr/lib/libmfc.so"
docker run --rm -v "$HERE/..":/k419:ro -v "$OUT":/out p2000-k419:0.2 sh -ec '
  mkdir -p /tmp/old && cp /out/lib/libc.so.6 /tmp/old/libc.so && cp /out/lib/libdl.so.2 /tmp/old/libdl.so
  arm-linux-gnueabihf-gcc -O2 -Wall -Werror -o /out/p2000-h264test /k419/tools/h264test.c \
    -nodefaultlibs -L/tmp/old -Wl,-rpath-link,/tmp/old -Wl,--dynamic-linker=/lib/ld-linux-armhf.so.3 -lc -ldl -lgcc
  arm-linux-gnueabihf-strip /out/p2000-h264test
  v=$(arm-linux-gnueabihf-readelf -V /out/p2000-h264test | grep -o "GLIBC_[0-9.]*" | sort -uV | tail -1)
  echo "highest glibc symbol version: $v"
  case "$v" in GLIBC_2.2[0-7]|GLIBC_2.1*|GLIBC_2.[0-9]) ;; *) echo "needs newer glibc than the unit has" >&2; exit 1;; esac'
ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=1280x480:rate=30:duration=10" \
  -c:v libx264 -profile:v baseline -level 3.1 -bf 0 -g 30 -pix_fmt yuv420p -b:v 3M -f h264 "$OUT/clip.h264"
# Reference for "p2000-h264test ... crc": a CRC-32 of every picture of a
# software decode (H.264 decoding is bit-exact), as NV12 like the hx170 output.
ffmpeg -loglevel error -i "$OUT/clip.h264" -f rawvideo -pix_fmt nv12 - | python3 -c '
import sys, zlib
n = 1280 * 480 * 3 // 2
i = 0
while True:
    f = sys.stdin.buffer.read(n)
    if len(f) < n:
        break
    print("crc %d %08x" % (i, zlib.crc32(f)))
    i += 1' > "$OUT/clip.crc"
(cd "$OUT" && find . -type f ! -name MANIFEST.sha256 | sort | xargs shasum -a 256 > MANIFEST.sha256)
cat "$OUT/MANIFEST.sha256"
