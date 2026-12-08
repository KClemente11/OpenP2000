#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# addon-nandsim-test.sh - offline test of the addon partition (research/ota-updates.md,
# option A3, "Implementation (offline)") under QEMU with the kernel's NAND simulator:
#
#   rtk proxy sh kernel-boot/k612/ota/addon-nandsim-test.sh [CUTS]
#
# Test kernel: 6.12.118 (p2000-k612-src, read-only; built in a volume of its own),
# qemu "virt", Cortex-A15; nandsim BUILT IN with the unit chip's ID (01 f1 80 1d)
# and ark_nand_ro's table WITH the split: mtd0-mtd5 stock, mtd6 rootfs 688 blocks,
# mtd7-mtd11 stock (all read-only), mtd12 p2000-state, mtd13 stock-bbt (read-only),
# mtd14 p2000-addon (the last 160 blocks of the stock rootfs range); test-only
# writable aliases plant data as U-Boot or another writer would. UBI and UBIFS are
# MODULES so that a "reboot" (everything unmounted, rmmod, insmod ubi mtd=rootfs
# block=0,rootfs as the kernel command line does) keeps the simulated chip.
#
# What runs is the unit's code: ota/p2000-ota (nolibc build, as in the initramfs),
# install/nand-root.sh's nand_root_up with the proposed one-line hook applied to a
# copy, install/addon-root.sh, nand/p2000-statefs. Packages from ota/make-package.py
# with a throwaway key made in the build container's /tmp (only the public key and
# the packages leave it). Scenarios: see ota/addon-guest.sh. In the guest the
# p2000-addon and p2000-state MTDs are writeable as after addon_write=1 and
# state_write=1 (nandsim has no switch; the switch itself and the page-level
# guard are host-tested in nand/write-path-test.sh). Differences to the unit [I]:
# nandsim's driver and software ECC; sub-page writes (VID header offset 2048
# passed explicitly); power cuts emulated by UBI (EC/VID header writes) and by
# stopping the volume update (P2000_OTA_CUT), not inside a NAND page program.
# Images: p2000-k419:0.3, p2000-emulation:0.1. Output:
# kernel-boot/build/k612/ota/nandsim/ (ignored). Touches no unit.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
K612=$(cd "$HERE/.." && pwd)
OUT=$K612/../build/k612/ota/nandsim
SRC=p2000-k612-src
SCRATCH=p2000-k612-addonsim-scratch
CUTS=${1:-6}
mkdir -p "$OUT"
rm -rf "$OUT/work" && mkdir -p "$OUT/work"
docker volume create "$SCRATCH" > /dev/null

# ---- 1. test kernel, tools, trees, packages (p2000-k419) -----------------------------
docker run --rm -v "$SRC":/orig:ro -v "$SCRATCH":/q -v "$K612":/k612:ro -v "$OUT/work":/w p2000-k419:0.3 sh -euc '
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
export KBUILD_BUILD_TIMESTAMP="2026-11-19 00:00:00 UTC" KBUILD_BUILD_USER=p2000 KBUILD_BUILD_HOST=k612-addonsim
S=/orig/linux-6.12.118 O=/q/out
mkdir -p $O
make -s -C $S O=$O allnoconfig
C="$S/scripts/config --file $O/.config"
for s in ARCH_MULTI_V7 ARCH_VIRT AEABI MMU PRINTK PRINTK_TIME TTY SERIAL_AMBA_PL011 SERIAL_AMBA_PL011_CONSOLE BLK_DEV_INITRD RD_GZIP \
         DEVTMPFS PROC_FS SYSFS TMPFS SHMEM BINFMT_ELF BINFMT_SCRIPT MULTIUSER FUTEX FILE_LOCKING POSIX_TIMERS BLOCK MODULES MODULE_UNLOAD \
         DEBUG_FS DEBUG_FS_ALLOW_ALL HIGH_RES_TIMERS UNIX98_PTYS \
         MTD MTD_CMDLINE_PARTS MTD_RAW_NAND MTD_NAND_NANDSIM MTD_UBI_BLOCK \
         MISC_FILESYSTEMS SQUASHFS SQUASHFS_ZSTD SQUASHFS_FILE_CACHE SQUASHFS_DECOMP_SINGLE OVERLAY_FS; do $C --enable $s; done
$C --module MTD_UBI
for s in MTD_UBI_FASTMAP MTD_UBI_GLUEBI MTD_OF_PARTS; do $C --disable $s; done
$C --enable MTD_PARTITIONED_MASTER	# test only: nandsim exposes its erase counter only on a registered master
make -s -C $S O=$O olddefconfig
for s in CRYPTO CRYPTO_LZO LZO_COMPRESS LZO_DECOMPRESS CRC16; do $C --enable $s; done
$C --module UBIFS_FS
$C --enable UBIFS_FS_ADVANCED_COMPR; $C --enable UBIFS_FS_LZO
for s in UBIFS_FS_ZLIB UBIFS_FS_ZSTD UBIFS_FS_XATTR UBIFS_FS_AUTHENTICATION UBIFS_ATIME_SUPPORT; do $C --disable $s; done
make -s -C $S O=$O olddefconfig
make -s -C $S O=$O olddefconfig
for s in MTD MTD_RAW_NAND MTD_NAND_NANDSIM MTD_CMDLINE_PARTS MTD_PARTITIONED_MASTER MTD_UBI_BLOCK SQUASHFS_ZSTD OVERLAY_FS DEBUG_FS ARCH_VIRT DEVTMPFS; do
  grep -q "^CONFIG_$s=y" $O/.config || { echo "test kernel: CONFIG_$s not set" >&2; exit 1; }
done
grep -q "^CONFIG_MTD_UBI=m" $O/.config && grep -q "^CONFIG_UBIFS_FS=m" $O/.config || { echo "test kernel: UBI/UBIFS not modules" >&2; exit 1; }
! grep -q "^CONFIG_MTD_UBI_FASTMAP=y" $O/.config
make -s -C $S O=$O -j$(nproc) zImage modules > /w/kbuild.log 2>&1 || { tail -30 /w/kbuild.log >&2; exit 1; }
cp $O/arch/arm/boot/zImage /w/zImage; cp $O/drivers/mtd/ubi/ubi.ko /w/ubi.ko; cp $O/fs/ubifs/ubifs.ko /w/ubifs.ko; cp $O/.config /w/config
NL=$S/tools/include/nolibc
F="-Os -static -nostdlib -fno-asynchronous-unwind-tables -fno-ident -ffunction-sections -fdata-sections -Wl,--gc-sections -Wall -Wextra -Werror"
arm-linux-gnueabihf-gcc $F -I /k612/ota/nolibc-shim -I $NL -include $NL/nolibc.h -DP2000_NOLIBC -o /w/p2000-ota \
  /k612/ota/p2000-ota.c /k612/ota/monocypher/monocypher.c /k612/ota/monocypher/monocypher-ed25519.c -lgcc
arm-linux-gnueabihf-gcc $F -I $NL -include $NL/nolibc.h -DP2000_NOLIBC -o /w/p2000-statefs /k612/nand/p2000-statefs.c -lgcc
arm-linux-gnueabihf-strip /w/p2000-ota /w/p2000-statefs
cp /opt/busybox-armel/bin/busybox /w/busybox
# the hook, applied to a COPY of nand-root.sh (the line proposed for the real file)
python3 -I - <<PY
s = open("/k612/install/nand-root.sh").read()
anchor = "\t\tnand_why=\"overlay FAILED\"; say \"NAND root not used: \$nand_why\"; return 1\n\tfi\n"
assert s.count(anchor) == 1, "nand-root.sh: the overlay block changed; the hook anchor is gone"
hook = "\t[ -f /lib/p2000/addon-root.sh ] && . /lib/p2000/addon-root.sh && addon_root_up\n"
open("/w/nand-root-hooked.sh", "w").write(s.replace(anchor, anchor + hook))
open("/w/hook.txt", "w").write(hook)
PY
# roots and addon trees; a throwaway key in /tmp (never written to /w)
KID=$(printf "addon nandsim kernel" | sha256sum | cut -c1-64); echo $KID > /w/kernel-id
T=/tmp/t; rm -rf $T; mkdir -p $T
openssl genpkey -algorithm ed25519 -out $T/key.pem 2> /dev/null
openssl genpkey -algorithm ed25519 -out $T/other.pem 2> /dev/null
PUB=$(python3 -I /k612/ota/make-package.py pubkey --key $T/key.pem)
mkroot() {	# mkroot NAME WITHKEY
  R=$T/$1; mkdir -p $R/etc/openp2000 $R/opt/openp2000 $R/usr/share/openp2000 $R/usr/lib/p2000-kmod/$KID $R/dev $R/proc $R/sys $R/run $R/tmp
  echo "p2000 NAND root: addon nandsim ($1)" > $R/etc/p2000-root
  echo $KID > $R/usr/lib/p2000-kmod/$KID/p2000-kernel-id
  echo 100 > $R/etc/openp2000/ota-version
  [ "$2" = 1 ] && echo $PUB > $R/etc/openp2000/ota-pubkey.ed25519
  echo "root ui" > $R/opt/openp2000/openp2000-ui; echo "only in the root" > $R/opt/openp2000/only-root
  echo "root theme" > $R/usr/share/openp2000/theme
  mksquashfs $R /w/$1.sqsh -comp zstd -b 65536 -noappend -no-progress -all-root -no-xattrs -mkfs-time 0 -all-time 0 > /dev/null
}
mkroot root 1; mkroot root-nokey 0
pkg() {	# pkg VERSION [make-package options]
  v=$1; shift
  A=$T/tree-$v; mkdir -p $A/opt/openp2000 $A/usr/share/openp2000
  echo "addon ui $v" > $A/opt/openp2000/openp2000-ui; echo "new in addon $v" > $A/opt/openp2000/new-file
  echo "addon theme $v" > $A/usr/share/openp2000/theme
  head -c 3000000 /dev/urandom > $A/opt/openp2000/blob
  python3 -I /k612/ota/make-package.py build --key $T/key.pem --tree $A --version $v --kernel-id $KID --build "nandsim $v" --out /w/addon-$v.pkg "$@" > /dev/null
}
for v in 101 102 103 104 105; do pkg $v; done
pkg 100
cp /w/addon-100.pkg /w/addon-100-plain.pkg
pkg 100 --allow-downgrade; mv /w/addon-100.pkg /w/addon-100-downgrade.pkg; mv /w/addon-100-plain.pkg /w/addon-100.pkg
python3 -I /k612/ota/make-package.py build --key $T/other.pem --tree $T/tree-101 --version 106 --kernel-id $KID --out /w/addon-badsig.pkg > /dev/null
python3 -I /k612/ota/make-package.py build --key $T/key.pem --tree $T/tree-101 --version 107 \
  --kernel-id $(printf other | sha256sum | cut -c1-64) --out /w/addon-wrongkernel.pkg > /dev/null
for v in 101 102 103 104 105; do sha512sum $T/tree-$v/opt/openp2000/blob | cut -c1-128 > /w/blob-$v.sha; done
rm -rf $T
'

# ---- 2. UBI images of the roots (p2000-emulation: ubinize) -----------------------------
docker run --rm --entrypoint sh -v "$OUT/work":/w p2000-emulation:0.1 -euc '
cd /w
for r in root root-nokey; do
  printf "[rootfs]\nmode=ubi\nimage=%s.sqsh\nvol_id=0\nvol_type=static\nvol_name=rootfs\nvol_flags=skip-check\n" $r > $r.ini
  /usr/sbin/ubinize -o $r.ubi -p 131072 -m 2048 -s 2048 -O 2048 $r.ini
done'

# ---- 3. initramfs ------------------------------------------------------------------------
docker run --rm -v "$OUT/work":/w -v "$K612":/k612:ro p2000-k419:0.3 sh -euc '
cd /w
head -c 1048576 /dev/urandom > fill.bin
rm -rf ir && mkdir -p ir/bin ir/lib/p2000 ir/etc ir/proc ir/sys ir/dev ir/tmp ir/mnt ir/run ir/r ir/newroot ir/img
cp busybox ir/bin/busybox && chmod 755 ir/bin/busybox
cp p2000-ota p2000-statefs ir/bin/ && chmod 755 ir/bin/p2000-ota ir/bin/p2000-statefs
cp nand-root-hooked.sh ir/lib/p2000/nand-root.sh; cp /k612/install/addon-root.sh ir/lib/p2000/addon-root.sh
cp kernel-id ir/etc/p2000-kernel-id
cp ubi.ko ubifs.ko root.ubi root-nokey.ubi fill.bin addon-*.pkg blob-*.sha ir/img/
cp /k612/ota/addon-guest.sh ir/addon-guest.sh
cat > ir/init <<"INIT"
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t devtmpfs devtmpfs /dev
mount -t debugfs debugfs /sys/kernel/debug; mkdir -p /dev/pts && mount -t devpts devpts /dev/pts
. /addon-guest.sh
poweroff -f
INIT
chmod 755 ir/init
(cd ir && find . | sort | cpio -o -H newc 2>/dev/null) | gzip -9 > initramfs.cpio.gz
ls -l p2000-ota addon-101.pkg root.ubi | sed "s/^/size: /"
'

# ---- 4. the boot -----------------------------------------------------------------------------
# ark_nand_ro's table with the split, then the test-only writable aliases:
# fill (mtd0-mtd5), rootfill (mtd6), fill2 (mtd7-mtd11), bbtfill (mtd13), addon-rw and
# state-rw (p2000-addon and p2000-state as after their switches). The master MTD is
# registered too (MTD_PARTITIONED_MASTER, for nandsim's erase counter): every number +1.
P="128k(S-Loader)ro,512k(U-boot)ro,512k(U-boot_back)ro,256k(U-boot-Env)ro,256k(arkdata)ro,4m(kernel)ro"
P="$P,0x5600000(rootfs)ro,6m@0x6fa0000(userdata)ro,512k(bootlogo)ro,3m(bootanimation)ro,3m(reversingtrack)ro,256k(Unicode)ro"
P="$P,0x320000(p2000-state)ro,0x80000(stock-bbt)ro,0x1400000@0x5ba0000(p2000-addon)ro"
P="$P,0x5a0000@0(fill),0x5600000@0x5a0000(rootfill),0xcc0000@0x6fa0000(fill2),0x80000@0x7f80000(bbtfill)"
P="$P,0x1400000@0x5ba0000(addon-rw),0x320000@0x7c60000(state-rw)"
: > "$OUT/results.txt"
for mode in main nokey; do
  docker run --rm --entrypoint sh -v "$OUT/work":/w p2000-emulation:0.1 -c "timeout 5400 qemu-system-arm -M virt -cpu cortex-a15 -m 512 -nographic -no-reboot -nic none \
    -kernel /w/zImage -initrd /w/initramfs.cpio.gz \
    -append '\"mtdparts=NAND 128MiB 3,3V 8-bit:$P\" console=ttyAMA0 nandsim.id_bytes=0x01,0xf1,0x80,0x1d p2000cuts=$CUTS p2000mode=$mode'" > "$OUT/boot-$mode.log" 2>&1 || true
  grep '^RESULT' "$OUT/boot-$mode.log" | tr -d '\r' >> "$OUT/results.txt"
done
cat "$OUT/results.txt"
cp "$OUT/work/hook.txt" "$OUT/hook.txt"
n=$(grep -c ' FAIL' "$OUT/results.txt" || true)
[ "$(grep -c '^RESULT all done' "$OUT/results.txt")" = 2 ] || { echo "RESULT host: a guest did not finish (see $OUT/boot-*.log)"; exit 1; }
echo "RESULT host: $(grep -c ' ok' "$OUT/results.txt") ok, $n FAIL; logs $OUT/boot-main.log, boot-nokey.log"
[ "$n" = 0 ]
