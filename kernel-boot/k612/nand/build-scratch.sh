#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build ark_nand_ro.ko (W=1, -Werror) and the static stock-side dump tool
# WITHOUT touching the spike's source volume or running the spike's build:
#
#   rtk proxy sh kernel-boot/k612/nand/build-scratch.sh
#
# - p2000-k612-src (the spike's kernel tree and build tree) is mounted
#   read-only and copied once into a volume of our own, p2000-k612-nand-scratch.
# - In the copy only, MTD, raw NAND, UBI and UBIFS are switched on as modules
#   (the spike config has CONFIG_MTD off), and zImage + modules are rebuilt
#   incrementally. The script prints the Image/zImage hashes before and after:
#   if they are equal, the built-in kernel did not change and the new modules
#   belong to the spike kernel that is already built.
# - Output: kernel-boot/build/k612/nand/ (ignored by Git).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
# NAND_TARGET=perf builds against the profiling variant's tree (k612/perf), which is a
# different configuration (perf events): modules must come from the tree of the kernel
# that runs. Each target has its own scratch copy and output directory.
case ${NAND_TARGET:-spike} in
spike) SRC=p2000-k612-src SCRATCH=p2000-k612-nand-scratch OUT="$HERE/../../build/k612/nand" ;;
perf) SRC=p2000-k612-perf-scratch SCRATCH=p2000-k612-nand-perf-scratch OUT="$HERE/../../build/k612/nand-perf" ;;
*) echo "NAND_TARGET is spike or perf" >&2; exit 1 ;;
esac
IMAGE=p2000-k419:0.3		# gcc 12 arm-linux-gnueabihf, as kernel-boot/k612/build.sh
STOCK_IMAGE=p2000-kmod34:0.3	# arm-linux-gnueabi, as kernel-boot/build.sh builds fbinfo
mkdir -p "$OUT"
docker volume inspect "$SRC" >/dev/null 2>&1 || { echo "run kernel-boot/k612/build.sh first ($SRC missing)" >&2; exit 1; }
# NAND_FRESH=1: copy the tree again (needed after every rebuild of the kernel it targets).
if [ "${NAND_FRESH:-0}" = 1 ]; then docker volume rm "$SCRATCH" >/dev/null 2>&1 || true; fi
docker volume create "$SCRATCH" >/dev/null
docker run --rm -v "$SRC":/orig:ro -v "$SCRATCH":/src -v "$HERE":/nand:ro -v "$OUT":/out "$IMAGE" sh -euc '
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
export KBUILD_BUILD_TIMESTAMP="2026-11-19 00:00:00 UTC" KBUILD_BUILD_USER=p2000 KBUILD_BUILD_HOST=k612-spike KBUILD_BUILD_VERSION=1
S=/src/linux-6.12.118 O=/src/out-spike
if [ ! -f /src/.copied ]; then
  rm -rf "$S" "$O"
  cp -a /orig/linux-6.12.118 /orig/out-spike /src/
  cp "$O/.config" /src/spike.config.orig
  sha256sum "$O/arch/arm/boot/Image" "$O/arch/arm/boot/zImage" > /src/before.sha
  touch /src/.copied
fi
C="$S/scripts/config --file $O/.config"
for s in MTD MTD_RAW_NAND MTD_UBI UBIFS_FS MTD_BLOCK MTD_CMDLINE_PARTS CRYPTO_LZO CRYPTO_DEFLATE CRYPTO_ZSTD; do $C --module $s; done
# UBIFS needs a crypto compressor for each of its algorithms (LZO always; zlib, zstd as configured):
# without them its init fails with "cannot initialize compressor lzo" (eighth unit session).
make -s -C "$S" O="$O" olddefconfig
make -s -C "$S" O="$O" -j"$(nproc)" zImage modules
sha256sum "$O/arch/arm/boot/Image" "$O/arch/arm/boot/zImage" > /src/after.sha
echo "built-in kernel before/after enabling the MTD modules:"; cat /src/before.sha /src/after.sha
cmp -s /src/before.sha /src/after.sha && echo "UNCHANGED: the modules fit the existing spike kernel" ||
  echo "CHANGED: the modules need the rebuilt kernel"
rm -rf "$O/arknand" && mkdir -p "$O/arknand"
cp /nand/ark_nand_ro.c /nand/Kbuild "$O/arknand/"
make -s -C "$S" O="$O" M="$O/arknand" W=1 modules 2>&1 | tee /out/w1-ark_nand_ro.log
[ -s /out/w1-ark_nand_ro.log ] && { echo "W=1 build is not silent" >&2; exit 1; }
rm -f /out/*.ko
cp "$O/arknand/ark_nand_ro.ko" "$O/drivers/mtd/mtd.ko" "$O/drivers/mtd/nand/nandcore.ko" \
   "$O/drivers/mtd/nand/raw/nand.ko" "$O/drivers/mtd/ubi/ubi.ko" "$O/fs/ubifs/ubifs.ko" \
   "$O/lib/crc16.ko" /out/
for k in crypto/lzo.ko crypto/deflate.ko crypto/zstd.ko lib/lzo/lzo_compress.ko lib/lzo/lzo_decompress.ko \
         lib/zlib_deflate/zlib_deflate.ko lib/zlib_inflate/zlib_inflate.ko lib/zstd/zstd_compress.ko \
         lib/zstd/zstd_decompress.ko lib/zstd/zstd_common.ko crypto/acompress.ko crypto/scompress.ko; do
  [ -f "$O/$k" ] && cp "$O/$k" /out/
done
grep -E "^CONFIG_(CRYPTO_LZO|CRYPTO_DEFLATE|CRYPTO_ZSTD|LZO_|ZLIB_|ZSTD_|UBIFS_FS_)" "$O/.config" > /out/ubifs-config.txt
printf "mtd.ko\nnandcore.ko\nnand.ko\nark_nand_ro.ko\n" > /out/load-order.txt
for m in /out/*.ko; do printf "%s vermagic=%s depends=%s\n" "$(basename $m)" "$(modinfo -F vermagic $m)" "$(modinfo -F depends $m)"; done
# The device tree fragment must compile inside the spike device tree.
D=/tmp/dtcheck.dts
sed "\$d" /orig/linux-6.12.118/arch/arm/boot/dts/arkmicro/ark1668-p2000-spike.dts > $D
cat /nand/ark-nand-ro.dtsi >> $D; echo "};" >> $D
cpp -nostdinc -I "$S/include" -undef -x assembler-with-cpp $D | "$O/scripts/dtc/dtc" -I dts -O dtb -o /tmp/dtcheck.dtb - &&
  "$O/scripts/dtc/dtc" -I dtb -O dts /tmp/dtcheck.dtb 2>/dev/null | grep -A3 "nand-controller@ec000000" > /out/dt-fragment-check.txt
cat /out/dt-fragment-check.txt
'
docker run --rm -v "$HERE":/nand:ro -v "$OUT":/out "$STOCK_IMAGE" sh -euc '
arm-linux-gnueabi-gcc -static -Os -march=armv7-a -Wall -Wextra -Werror -o /out/mtd_rawdump /nand/mtd_rawdump.c
arm-linux-gnueabi-strip /out/mtd_rawdump'
(cd "$OUT" && shasum -a 256 ./*.ko mtd_rawdump > SHA256SUMS && cat SHA256SUMS)
