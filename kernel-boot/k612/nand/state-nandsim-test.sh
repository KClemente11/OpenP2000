#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# state-nandsim-test.sh - offline test of the flash state (research/persistent-state.md)
# under QEMU with the kernel's NAND simulator in place of the ARK controller:
#
#   rtk proxy sh kernel-boot/k612/nand/state-nandsim-test.sh [CYCLES]
#
# Test kernel: the same 6.12.118 sources (p2000-k612-src, read-only; built in
# a volume of its own), qemu "virt", Cortex-A15; MTD + cmdline partitions,
# UBI and UBIFS (LZO) BUILT IN as on the unit, nandsim as a MODULE so that
# each scenario starts from a fresh chip. nandsim has the unit chip's ID
# (01 f1 80 1d: 128 MiB, 2048+64, 128 KiB blocks) and the unit's partition
# table as ark_nand_ro registers it: every stock partition read-only,
# p2000-state (0x7c60000, 25 blocks) writable, stock-bbt read-only, plus
# test-only writable aliases (all of the chip before p2000-state: "fill",
# stock-bbt: "bbtfill", and p2000-state itself: "inject") through which the
# test plants data, as something else would have.
#
# What runs is the unit's code: nand/p2000-statefs (built with nolibc as in
# the initramfs), install/nand-root.sh's state_flash_up and state_restore,
# install/p2000-state flash-sync-once. Scenarios (one QEMU boot):
#   fresh      first use: check=empty, up formats + creates the volume, UBIFS
#              created at mount, binds and copy; "reboots" (umount, detach,
#              up again): kept, every file back; p2000-state.tar refused then
#   foreign    one page of other data in p2000-state: check=foreign, up refuses,
#              the partition is unchanged and nothing was erased
#   otherubi   a UBI image with another volume ("rootfs") in p2000-state: refused
#   blank      an erase-counter header alone in one block (an interrupted first
#              format): blank-ubi, that block erased, then formatted
#   novol      layout volume without a volume (cut before mkvol): ours-novol, created
#   cut-ubifs  CYCLES power cuts emulated by UBIFS (debugfs tst_recovery: a
#              random write of the journal, index, LPT, log or master area is
#              cut short with garbage or ff) under a BlueZ-like writer (small
#              files written to a temporary name and renamed, -o sync), each
#              followed by detach, re-attach, recovery mount, UBIFS self-checks
#              (chk_gen, chk_index, chk_fs) and a check that every write that
#              had returned is there and every file is whole
#   cut-ubi    the same with UBI's power-cut emulation (EC/VID header writes)
#   badblock   a factory-bad block and a block whose erase fails after 3
#              erases inside p2000-state: UBI uses its 2 reserved PEBs, marks
#              the failing block bad; no marker or change anywhere else
# In every scenario all other partitions are filled with random data first
# and must hash the same at the end, with no bad block anywhere but in
# p2000-state. Differences to the unit [I]: nandsim's software ECC and its
# driver, not ark_nand_ro (the ARK write path is tested by nand/write-path-test.sh
# on the host and only on the unit for real); nandsim allows sub-page
# writes, so the VID header offset 2048 is passed (P2000_STATEFS_VID), which
# the ARK driver's NO_SUBPAGE_WRITE gives by itself; power cuts are emulated
# by UBI/UBIFS themselves (a cut inside a NAND program, which leaves a page
# half-programmed, is modelled by UBIFS's corrupted writes, not by the chip).
# Images: p2000-k419:0.3 (compiler, BusyBox armel), p2000-emulation:0.1
# (qemu-system-arm, ubinize, mkfs.ubifs). Output: kernel-boot/build/k612/nand-state/.
# Touches no unit.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
K612=$(cd "$HERE/.." && pwd)
OUT=$K612/../build/k612/nand-state
SRC=p2000-k612-src
SCRATCH=p2000-k612-statesim-scratch
CYCLES=${1:-6}
mkdir -p "$OUT"
rm -rf "$OUT/work" && mkdir -p "$OUT/work"
docker volume create "$SCRATCH" > /dev/null

# ---- 1. test kernel, the tool (p2000-k419) -------------------------------------------
docker run --rm -v "$SRC":/orig:ro -v "$SCRATCH":/q -v "$K612":/k612:ro -v "$OUT/work":/w p2000-k419:0.3 sh -euc '
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
export KBUILD_BUILD_TIMESTAMP="2026-11-19 00:00:00 UTC" KBUILD_BUILD_USER=p2000 KBUILD_BUILD_HOST=k612-statesim
S=/orig/linux-6.12.118 O=/q/out
mkdir -p $O
make -s -C $S O=$O allnoconfig
C="$S/scripts/config --file $O/.config"
for s in ARCH_MULTI_V7 ARCH_VIRT AEABI MMU PRINTK PRINTK_TIME TTY SERIAL_AMBA_PL011 SERIAL_AMBA_PL011_CONSOLE BLK_DEV_INITRD RD_GZIP \
         DEVTMPFS PROC_FS SYSFS TMPFS SHMEM BINFMT_ELF BINFMT_SCRIPT MULTIUSER FUTEX FILE_LOCKING POSIX_TIMERS BLOCK MODULES MODULE_UNLOAD \
         DEBUG_FS DEBUG_FS_ALLOW_ALL HIGH_RES_TIMERS UNIX98_PTYS \
         MTD MTD_CMDLINE_PARTS MTD_RAW_NAND MTD_UBI MISC_FILESYSTEMS CRYPTO CRYPTO_LZO LZO_COMPRESS LZO_DECOMPRESS CRC16 UBIFS_FS; do
  $C --enable $s
done
$C --module MTD_NAND_NANDSIM
for s in MTD_UBI_FASTMAP MTD_UBI_GLUEBI MTD_OF_PARTS MTD_PARTITIONED_MASTER MTD_UBI_BLOCK; do $C --disable $s; done
make -s -C $S O=$O olddefconfig
$C --enable UBIFS_FS_ADVANCED_COMPR; $C --enable UBIFS_FS_LZO
for s in UBIFS_FS_ZLIB UBIFS_FS_ZSTD UBIFS_FS_XATTR UBIFS_FS_AUTHENTICATION UBIFS_ATIME_SUPPORT; do $C --disable $s; done
make -s -C $S O=$O olddefconfig
for s in MTD MTD_RAW_NAND MTD_CMDLINE_PARTS MTD_UBI UBIFS_FS UBIFS_FS_LZO DEBUG_FS ARCH_VIRT DEVTMPFS; do
  grep -q "^CONFIG_$s=y" $O/.config || { echo "test kernel: CONFIG_$s not built in" >&2; exit 1; }
done
grep -q "^CONFIG_MTD_NAND_NANDSIM=m" $O/.config && ! grep -q "^CONFIG_MTD_UBI_FASTMAP=y" $O/.config &&
  ! grep -q "^CONFIG_MTD_PARTITIONED_MASTER=y" $O/.config || { echo "test kernel: nandsim/fastmap/master not as wanted" >&2; exit 1; }
make -s -C $S O=$O -j$(nproc) zImage modules > /w/kbuild.log 2>&1 || { tail -30 /w/kbuild.log >&2; exit 1; }
cp $O/arch/arm/boot/zImage /w/zImage; cp $O/drivers/mtd/nand/raw/nandsim.ko /w/nandsim.ko; cp $O/.config /w/config
grep "^CONFIG_MTD_UBI_BEB_LIMIT=" $O/.config > /w/beb-limit.txt
NL=$S/tools/include/nolibc
arm-linux-gnueabihf-gcc -Os -static -nostdlib -fno-asynchronous-unwind-tables -fno-ident -Wall -Wextra -Werror \
  -I $NL -include $NL/nolibc.h -DP2000_NOLIBC -o /w/p2000-statefs /k612/nand/p2000-statefs.c -lgcc
arm-linux-gnueabihf-strip /w/p2000-statefs
cp /opt/busybox-armel/bin/busybox /w/busybox
# test data made on the host side: an erase-counter header page alone (interrupted
# first format), 1 MiB of random filler, one page of foreign data
python3 -I - <<PY
import struct, zlib, os
def ubicrc(b): return zlib.crc32(b) ^ 0xffffffff
h = b"UBI#" + bytes([1, 0, 0, 0]) + struct.pack(">QIII", 1, 2048, 4096, 0x5eed1234) + bytes(32)
h += struct.pack(">I", ubicrc(h))
open("/w/ec-only.page", "wb").write(h + b"\xff" * (2048 - 64))
open("/w/fill.bin", "wb").write(os.urandom(1 << 20))
open("/w/foreign.page", "wb").write(os.urandom(2048))
PY
'
# ---- 2. another UBI image (p2000-emulation: mtd-utils) ---------------------------------
docker run --rm --entrypoint sh -v "$OUT/work":/w p2000-emulation:0.1 -euc '
cd /w && rm -rf t && mkdir -p t/etc && echo other > t/etc/issue
/usr/sbin/mkfs.ubifs -r t -m 2048 -e 126976 -c 64 -x lzo -o other.ubifs
printf "[rootfs]\nmode=ubi\nimage=other.ubifs\nvol_id=0\nvol_type=dynamic\nvol_name=rootfs\nvol_size=2MiB\n" > other.ini
/usr/sbin/ubinize -o other.ubi -p 131072 -m 2048 -s 2048 -O 2048 other.ini
rm -rf t'

# ---- 3. initramfs (p2000-k419) ------------------------------------------------------------
docker run --rm -v "$OUT/work":/w -v "$K612":/k612:ro p2000-k419:0.3 sh -euc '
cd /w
rm -rf ir && mkdir -p ir/bin ir/lib/p2000 ir/proc ir/sys ir/dev ir/tmp ir/mnt ir/run ir/r ir/newroot ir/img
cp busybox ir/bin/busybox && chmod 755 ir/bin/busybox
cp p2000-statefs ir/bin/p2000-statefs && chmod 755 ir/bin/p2000-statefs
cp /k612/install/p2000-state ir/bin/p2000-state && chmod 755 ir/bin/p2000-state
cp /k612/install/nand-root.sh /k612/install/stick-hygiene.sh ir/lib/p2000/
cp nandsim.ko ec-only.page fill.bin foreign.page other.ubi ir/img/
cp /k612/nand/state-guest.sh ir/state-guest.sh
cat > ir/init <<"INIT"
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t devtmpfs devtmpfs /dev
mount -t debugfs debugfs /sys/kernel/debug
. /state-guest.sh
poweroff -f
INIT
chmod 755 ir/init
(cd ir && find . | sort | cpio -o -H newc 2>/dev/null) | gzip -9 > initramfs.cpio.gz
'

# ---- 4. the boot (p2000-emulation: qemu-system-arm) ----------------------------------------
# ark_nand_ro's table: mtd0-mtd11 stock (read-only), mtd12 p2000-state (writable),
# mtd13 stock-bbt (read-only); then the test's writable aliases mtd14 fill, mtd15 inject,
# mtd16 bbtfill.
P="128k(S-Loader)ro,512k(U-boot)ro,512k(U-boot_back)ro,256k(U-boot-Env)ro,256k(arkdata)ro,4m(kernel)ro"
P="$P,0x6a00000(rootfs)ro,6m(userdata)ro,512k(bootlogo)ro,3m(bootanimation)ro,3m(reversingtrack)ro,256k(Unicode)ro"
P="$P,0x320000(p2000-state),0x80000(stock-bbt)ro,0x7c60000@0(fill),0x320000@0x7c60000(inject),0x80000@0x7f80000(bbtfill)"
docker run --rm --entrypoint sh -v "$OUT/work":/w p2000-emulation:0.1 -c "timeout 5400 qemu-system-arm -M virt -cpu cortex-a15 -m 512 -nographic -no-reboot -nic none \
  -kernel /w/zImage -initrd /w/initramfs.cpio.gz \
  -append '\"mtdparts=NAND 128MiB 3,3V 8-bit:$P\" console=ttyAMA0 p2000cycles=$CYCLES'" > "$OUT/boot.log" 2>&1 || true
grep '^RESULT' "$OUT/boot.log" | tr -d '\r' > "$OUT/results.txt"
cat "$OUT/results.txt"
n=$(grep -c ' FAIL' "$OUT/results.txt" || true)
grep -q '^RESULT all done' "$OUT/results.txt" || { echo "RESULT host: the guest did not finish (see $OUT/boot.log)"; exit 1; }
echo "RESULT host: $(grep -c ' ok' "$OUT/results.txt") ok, $n FAIL; log $OUT/boot.log"
[ "$n" = 0 ]
