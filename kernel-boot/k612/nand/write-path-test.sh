#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# write-path-test.sh - host tests of ark_nand_ro.c's write path that need no
# controller (research/persistent-state.md section 6.1):
#
#   rtk proxy sh kernel-boot/k612/nand/write-path-test.sh [RAWDUMP_DIR]
#
# 1. The write guard and the OOB assembly: the block between ARK-WGUARD-BEGIN
#    and ARK-WGUARD-END of ark_nand_ro.c, extracted unchanged, compiled with
#    gcc -Wall -Wextra -Werror into wguard-test.c and run (selftest).
# 2. The on-flash format: write_model_test.py with every programmed page of
#    the stock raw dumps (default .local/nand-raw-20261124: mtd1 mtd3 mtd4
#    mtd5 mtd11), the BCH encoder model and the driver's OOB assembly.
# Runs in the build image p2000-k419:0.3 (gcc, python3). Output and log:
# kernel-boot/build/k612/nand-state/write-path-test.txt (ignored). The dumps
# hold no secrets (U-Boot, its environment, arkdata, kernel, Unicode); only
# counts and hashes are printed.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
WT=$(cd "$HERE/../../.." && pwd)
DUMPS=${1:-$WT/.local/nand-raw-20261124}
OUT=$HERE/../../build/k612/nand-state
mkdir -p "$OUT"
for f in mtd1 mtd3 mtd4 mtd5 mtd11; do [ -f "$DUMPS/$f.rawdump" ] || { echo "missing $DUMPS/$f.rawdump" >&2; exit 1; }; done
docker run --rm -v "$HERE":/nand:ro -v "$DUMPS":/dumps:ro -v "$OUT":/out p2000-k419:0.3 sh -euc '
cd /tmp
n=$(grep -c "ARK-WGUARD-\(BEGIN\|END\)" /nand/ark_nand_ro.c)
[ "$n" = 2 ] || { echo "ark_nand_ro.c: the guard markers are missing" >&2; exit 1; }
sed -n "/ARK-WGUARD-BEGIN/,/ARK-WGUARD-END/p" /nand/ark_nand_ro.c > wguard.inc
cp /nand/wguard-test.c .
gcc -std=gnu11 -O2 -Wall -Wextra -Werror -Wno-unused-function -o wguard-test wguard-test.c
set +e
{
  echo "== write guard: $(wc -l < wguard.inc) lines extracted from ark_nand_ro.c (sha256 $(sha256sum wguard.inc | cut -c1-16))"
  ./wguard-test selftest || echo "RESULT guard FAIL"
  echo "== on-flash format (stock raw dumps)"
  python3 -I /nand/write_model_test.py ./wguard-test /dumps/mtd5.rawdump /dumps/mtd1.rawdump /dumps/mtd3.rawdump /dumps/mtd4.rawdump \
    /dumps/mtd11.rawdump
} > /out/write-path-test.txt 2>&1; rc=$?
cat /out/write-path-test.txt
exit $rc'
