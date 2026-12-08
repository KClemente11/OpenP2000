#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build kboot.ko for the unit's vendor Linux 3.4.0 and verify it against the
# vendor modules and the vendor kernel's exported symbols before accepting it.
#
#   rtk proxy sh kernel-boot/build.sh
#
# Output: kernel-boot/build/kboot.ko (+ kboot.ko.sha256, verify.txt).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(git -C "$HERE" rev-parse --show-toplevel)
MAIN=$(dirname "$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir)")
IMAGE=p2000-kmod34:0.3
VOLUME=p2000-kmod34-tree
VENDOR_ZIP_SHA256=f0f6700927c5093ca5f4b3e51faed481118562459ed19e359a83caa7588a2adc
VENDOR_ZIMAGE_SHA256=04dc369f6fa30443a5c4353467cb5f8994af3a95798824e3f2815d360a46f9fc

# kboot.ko is loaded into the vendor's running 3.4 kernel, so it is checked against that
# kernel's exported symbols. The vendor update package is not part of this repository: the
# user supplies a copy (P2000_STOCK_ZIP; an untracked local copy under firmware/original/system/
# is also found).
VENDOR_ZIP=${P2000_STOCK_ZIP:-}
if [ -z "$VENDOR_ZIP" ]; then
  for d in "$REPO" "$MAIN"; do
    [ -f "$d/firmware/original/system/vendor-update-v20221121.zip" ] && { VENDOR_ZIP="$d/firmware/original/system/vendor-update-v20221121.zip"; break; }
  done
fi
[ -n "$VENDOR_ZIP" ] && [ -f "$VENDOR_ZIP" ] || { echo "vendor-update-v20221121.zip not found: set P2000_STOCK_ZIP=/path/to/your copy (kboot.ko is verified against the vendor kernel in it)" >&2; exit 1; }
[ "$(shasum -a 256 "$VENDOR_ZIP" | cut -d' ' -f1)" = "$VENDOR_ZIP_SHA256" ] || { echo "vendor archive hash mismatch" >&2; exit 1; }

OUT="$HERE/build"
rm -rf "$OUT"; mkdir -p "$OUT/vendor"
unzip -p "$VENDOR_ZIP" zImage > "$OUT/vendor/zImage"
[ "$(shasum -a 256 "$OUT/vendor/zImage" | cut -d' ' -f1)" = "$VENDOR_ZIMAGE_SHA256" ] || { echo "vendor zImage hash mismatch" >&2; exit 1; }
cp -R "$HERE/src" "$OUT/src"
cp -R "$HERE/tools" "$OUT/tools"

docker build -q -t "$IMAGE" "$HERE" >/dev/null
docker volume create "$VOLUME" >/dev/null

docker run --rm -v "$VOLUME":/k -v "$OUT":/out "$IMAGE" sh -euc '
M="make -s ARCH=arm CROSS_COMPILE=arm-linux-gnueabi-"
if [ ! -f /k/linux/.kboot-prepared ]; then
  rm -rf /k/linux; cp -a /opt/linux-3.4 /k/linux; cd /k/linux
  # gcc 12 is newer than 3.4 knows: reuse its gcc4 compiler header.
  cp include/linux/compiler-gcc4.h include/linux/compiler-gcc12.h
  $M vexpress_defconfig >/dev/null
  # Match the vendor kernel: UP, no preemption, unload, no modversions,
  # runtime p2v patching, 2G/2G split (PAGE_OFFSET 0x80000000), unwind tables.
  ./scripts/config --disable SMP --enable PREEMPT_NONE --disable PREEMPT \
    --enable MODULES --enable MODULE_UNLOAD --disable MODVERSIONS --disable MODULE_FORCE_UNLOAD \
    --enable ARM_PATCH_PHYS_VIRT --enable VMSPLIT_2G --disable VMSPLIT_3G --enable ARM_UNWIND \
    --enable AEABI --enable KALLSYMS --disable FUNCTION_TRACER --disable FTRACE \
    --disable TRACEPOINTS --enable BUG --disable UNUSED_SYMBOLS
  yes "" | $M oldconfig >/dev/null 2>&1 || true
  $M HOSTCFLAGS="-fcommon -w" modules_prepare >/dev/null 2>&1
  touch .kboot-prepared
fi
cd /out/src
$M -C /k/linux M=/out/src modules 2>&1 | grep -v -E "ilog2_NaN|log2.h|^ *\||^ *[0-9]+ \||Clock skew|clock skew|^In file included|from " || true
cp kboot.ko /out/kboot.ko

# Vendor kernel: decompress the LZO payload and list its exported symbols.
off=$(python3 -c "import sys;d=open(\"/out/vendor/zImage\",\"rb\").read();m=b\"\\x89LZO\\x00\\r\\n\\x1a\\n\";i=d.find(m);i=d.find(m,i+1) if d.find(m,i+1)>0 else i;print(i)")
tail -c +$((off+1)) /out/vendor/zImage | lzop -dc > /out/vendor/Image 2>/dev/null || true
grep -q "Linux version 3.4.0" /out/vendor/Image

R=/out/verify.txt; : > $R
size=$(arm-linux-gnueabi-readelf -S -W /out/kboot.ko | awk "/ .gnu.linkonce.this_module /{print \$6}")
echo "this_module_size=$size" >> $R
arm-linux-gnueabi-readelf -r /out/kboot.ko | sed -n "/rel.gnu.linkonce.this_module/,/^\$/p" | awk "/init_module|cleanup_module/{print \$5\"=\"\$1}" >> $R
arm-linux-gnueabi-readelf -p .modinfo /out/kboot.ko | sed -n "s/.*\\(vermagic=.*\\)/\\1/p" >> $R
arm-linux-gnueabi-nm -u /out/kboot.ko | awk "{print \$2}" | sort > /out/undefined.txt
missing=0
# Exported names live NUL-separated in __ksymtab_strings; match whole strings.
tr "\\000" "\\n" < /out/vendor/Image | sort -u > /out/vendor/strings.txt
for s in $(cat /out/undefined.txt); do
  grep -q -x "$s" /out/vendor/strings.txt || { echo "missing_export=$s" >> $R; missing=1; }
done
echo "undefined=$(tr "\\n" " " < /out/undefined.txt)" >> $R
# Relocation types the vendor 3.4 ARM module loader (apply_relocate) handles.
arm-linux-gnueabi-readelf -r /out/kboot.ko | awk "/^[0-9a-f]+ +[0-9a-f]+ +R_ARM_/{print \$3}" | sort -u > /out/reltypes.txt
echo "relocation_types=$(tr "\\n" " " < /out/reltypes.txt)" >> $R
for t in $(cat /out/reltypes.txt); do
  case $t in R_ARM_NONE|R_ARM_ABS32|R_ARM_PC24|R_ARM_CALL|R_ARM_JUMP24|R_ARM_PREL31|R_ARM_MOVW_ABS_NC|R_ARM_MOVT_ABS) ;;
  *) echo "unsupported_relocation=$t" >> $R; missing=1 ;; esac
done
cat $R
grep -q "^this_module_size=000148$" $R
grep -q "^init_module=000000bc$" $R
grep -q "^cleanup_module=00000140$" $R
grep -q "^vermagic=3.4.0 mod_unload ARMv7 p2v8 $" $R
[ $missing = 0 ]
echo VERIFIED >> $R
arm-linux-gnueabi-gcc -static -Os -march=armv7-a -o /out/fbinfo /out/tools/fbinfo.c
arm-linux-gnueabi-strip /out/fbinfo
'
shasum -a 256 "$OUT/kboot.ko" | tee "$OUT/kboot.ko.sha256"
