#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# nandsim-test.sh - offline test of the NAND-root path under QEMU, with the
# kernel's NAND simulator in place of the ARK controller:
#
#   rtk proxy sh kernel-boot/k612/install/nandsim-test.sh
#
# What it exercises, in a 6.12.118 kernel built from the spike's source with
# the NAND variant's MTD/UBI/ubiblock/squashfs options (qemu "virt" machine,
# Cortex-A15, ARMv7 like the unit):
#   - nandsim with the unit chip's ID bytes (01 f1 80 1d: 128 MiB, 2048+64,
#     128 KiB blocks) and the unit's 13 partitions, every one READ-ONLY (the
#     cmdline parser's "ro" = MTD_WRITEABLE masked, as ark_nand_ro masks it),
#     plus one writable alias of the rootfs range (mtd13, "rootfs-writer")
#     through which the test writes the UBI image as U-Boot's updater would;
#   - UBI attaching the read-only mtd6 with ubi.mtd=rootfs and ubiblock from
#     ubi.block=0,rootfs (UBI is a module here so that it can attach after the
#     image is written; the variant has it built in, same code and parameters);
#   - install/nand-root.sh's nand_root_up itself (sysfs checks, squashfs mount
#     from /dev/ubiblock0_0, RAM overlay at /newroot);
#   - that nothing was written: SHA-256 of all of mtd6 before attach and after
#     detach, nandsim's erase counters before and after, and refused writes
#     (ubiblock, /dev/mtd6, ubirename);
#   - the refusals: stock-like UBIFS (dynamic volume), missing LEBs, a data CRC
#     error (image without skip-check), an erased partition (no UBI);
#   - the cold-start carry from the flash (install/flash-carry.sh, research/
#     cold-start-credentials.md): a SYNTHETIC userdata (UBI volume "userdata",
#     autoresize, UBIFS LZO, made here with random fake keys, credential, seed
#     and passphrase, never real ones) in mtd7 and a stock-like UBIFS root in
#     mtd6; UBI attaches both read-only (mtd=rootfs mtd=userdata,..,1 as the
#     kernel's command line), UBIFS is mounted -o ro by flash-carry.sh itself.
#     Three states of userdata, each prepared on a scratch range and copied
#     raw into mtd7: "flash" (attached read-write = auto-resized, mounted -o
#     sync, unmounted cleanly, as after a stock shutdown), "flash-dirty"
#     (written after the last commit, copied while still mounted = a power
#     cut: an UNCLEAN journal), and "flash-fresh" (the image as ubinize made
#     it, never attached read-write: UBIFS refuses it, too few LEBs, and the
#     carry must fail without any write). Checked: what lands in /carry and its modes, recovery needed /
#     deferred with the journal replayed in RAM, a write and a read-write
#     remount refused, mtd6 and mtd7 byte for byte unchanged, no erase, and no
#     fake secret anywhere in the console log.
#   - OUR root image in mtd6 (research/stick-free-install.md): a static volume
#     whose squashfs carries the fake stock files in usr/share/p2000-stock/
#     (root-only, SHA256SUMS), userdata as in "flash". "own": no stick: the
#     NAND root is mounted from ubiblock0_0 and the carry is built from
#     userdata (UBIFS -o ro) and the NAND root's copy (no UBIFS mount of mtd6).
#     "own-stick": a stick with the OLD full root (p2000-root.sqsh, no copy):
#     the NAND root wins and the carry is the same. "own-stick-off": the same
#     stick with p2000-nand-root.off: the stick root is used (a stub copies
#     the old tree to /r/ro; no loop device in this kernel), and the carry is
#     refused because that root has no copy. Same no-write checks. The image
#     also has /etc/openp2000/mcu-ready.enable (rootfs-nand/build.sh MCU_READY=1):
#     the install autostart's MCU ready step (lib mode, send stubbed) must be
#     enabled by the root with our root in use, and off with the old stick root.
# Differences to the unit [I]: nandsim allows sub-page writes, so UBI is told
# the VID header offset 2048 (the ARK driver sets NO_SUBPAGE_WRITE, which gives
# 2048 by itself); nandsim's software ECC instead of the ARK BCH; UBI as a module.
# Uses docker images p2000-k419:0.3 (compiler, mksquashfs, BusyBox armel) and
# p2000-emulation:0.1 (qemu-system-arm, ubinize, mkfs.ubifs). Output and logs:
# kernel-boot/build/k612/install/nandsim/ (ignored). Touches no unit.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
K612=$(cd "$HERE/.." && pwd)
OUT=$K612/../build/k612/install/nandsim
SRC=p2000-k612-src
SCRATCH=p2000-k612-nandsim-scratch
mkdir -p "$OUT"
rm -rf "$OUT/work" && mkdir -p "$OUT/work"
docker volume create "$SCRATCH" > /dev/null

# ---- 1. test kernel, payload squashfs images (p2000-k419) ------------------------
docker run --rm -v "$SRC":/orig:ro -v "$SCRATCH":/q -v "$K612":/k612:ro -v "$OUT/work":/w p2000-k419:0.3 sh -euc '
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
export KBUILD_BUILD_TIMESTAMP="2026-11-19 00:00:00 UTC" KBUILD_BUILD_USER=p2000 KBUILD_BUILD_HOST=k612-nandsim
S=/orig/linux-6.12.118 O=/q/out
mkdir -p $O
make -s -C $S O=$O allnoconfig
C="$S/scripts/config --file $O/.config"
for s in ARCH_MULTI_V7 ARCH_VIRT AEABI MMU PRINTK PRINTK_TIME TTY SERIAL_AMBA_PL011 SERIAL_AMBA_PL011_CONSOLE BLK_DEV_INITRD RD_GZIP \
         DEVTMPFS PROC_FS SYSFS TMPFS SHMEM BINFMT_ELF BINFMT_SCRIPT MULTIUSER FUTEX FILE_LOCKING POSIX_TIMERS BLOCK MODULES MODULE_UNLOAD \
         DEBUG_FS DEBUG_FS_ALLOW_ALL HIGH_RES_TIMERS UNIX98_PTYS \
         MTD MTD_CMDLINE_PARTS MTD_PARTITIONED_MASTER MTD_RAW_NAND MTD_NAND_NANDSIM MTD_UBI_BLOCK \
         MISC_FILESYSTEMS SQUASHFS SQUASHFS_ZSTD SQUASHFS_LZ4 SQUASHFS_XZ SQUASHFS_FILE_CACHE SQUASHFS_DECOMP_SINGLE OVERLAY_FS; do $C --enable $s; done
$C --module MTD_UBI
for s in MTD_UBI_FASTMAP MTD_UBI_GLUEBI MTD_OF_PARTS; do $C --disable $s; done
make -s -C $S O=$O olddefconfig
# UBIFS as the NAND variant has it (LZO only, no xattr), a module like UBI; its libraries built in.
for s in CRYPTO CRYPTO_LZO LZO_COMPRESS LZO_DECOMPRESS CRC16; do $C --enable $s; done
$C --module UBIFS_FS
$C --enable UBIFS_FS_ADVANCED_COMPR; $C --enable UBIFS_FS_LZO
for s in UBIFS_FS_ZLIB UBIFS_FS_ZSTD UBIFS_FS_XATTR UBIFS_FS_AUTHENTICATION UBIFS_ATIME_SUPPORT; do $C --disable $s; done
make -s -C $S O=$O olddefconfig
make -s -C $S O=$O olddefconfig
grep -q "^CONFIG_UBIFS_FS=m" $O/.config && grep -q "^CONFIG_UBIFS_FS_LZO=y" $O/.config && ! grep -q "^CONFIG_UBIFS_FS_ZLIB=y" $O/.config ||
  { echo "test kernel: UBIFS not as the variant (module, LZO only)" >&2; exit 1; }
for s in MTD MTD_RAW_NAND MTD_NAND_NANDSIM MTD_CMDLINE_PARTS MTD_PARTITIONED_MASTER MTD_UBI_BLOCK SQUASHFS_ZSTD SQUASHFS_LZ4 OVERLAY_FS ARCH_VIRT SERIAL_AMBA_PL011_CONSOLE DEVTMPFS; do
  grep -q "^CONFIG_$s=y" $O/.config || { echo "test kernel: CONFIG_$s not set" >&2; exit 1; }
done
grep -q "^CONFIG_MTD_UBI=m" $O/.config || { echo "test kernel: UBI not a module" >&2; exit 1; }
! grep -q "^CONFIG_MTD_UBI_FASTMAP=y" $O/.config
make -s -C $S O=$O -j$(nproc) zImage modules > /w/kbuild.log 2>&1 || { tail -30 /w/kbuild.log >&2; exit 1; }
cp $O/arch/arm/boot/zImage /w/zImage; cp $O/drivers/mtd/ubi/ubi.ko /w/ubi.ko; cp $O/fs/ubifs/ubifs.ko /w/ubifs.ko; cp $O/.config /w/config
# Payload: a root-like tree (with /etc/p2000-root) and 6 MiB of data across many LEBs.
P=/tmp/p; rm -rf $P; mkdir -p $P/etc $P/dev $P/proc $P/sys $P/run $P/tmp $P/payload $P/usr/lib/p2000-kmod/kid/bt
echo "p2000 NAND root: nandsim test" > $P/etc/p2000-root
dd if=/dev/urandom of=$P/payload/big bs=1M count=6 2>/dev/null
echo kid > $P/usr/lib/p2000-kmod/kid/p2000-kernel-id
sha256sum $P/payload/big | cut -c1-64 > /w/big.sha
for c in zstd lz4; do
  mksquashfs $P /w/root-$c.sqsh -comp $c -b 131072 -noappend -no-progress -all-root -no-xattrs -mkfs-time 0 -all-time 0 > /dev/null
  sha256sum /w/root-$c.sqsh | cut -c1-64 > /w/root-$c.sha
done
# A UBIFS source tree like the stock root (for mkfs.ubifs in step 2), with what
# flash-carry.sh reads from it; and a userdata tree like the /data of the unit.
# FAKE material, random at every run: never real keys (and they look nothing like them).
rnd() { od -An -N12 -tx1 /dev/urandom | tr -d " \n"; }
HK="FAKE-NANDSIM-HOSTKEY-$(rnd)"; CRED="FAKE-NANDSIM-CRED-$(rnd)"; CRED2="FAKE-NANDSIM-CRED2-$(rnd)"
PASS="fakepass$(rnd)"; OKEY="FAKE-NANDSIM-OWNERKEY-$(rnd)"; IKEY="FAKE-NANDSIM-IMAGEKEY-$(rnd)"; SEED="FAKE-NANDSIM-SEED-$(rnd)"
printf "%s\n" "$HK" "$CRED" "$CRED2" "$PASS" "$OKEY" "$IKEY" "$SEED" > /w/fake-secrets.txt
rm -rf /w/ubifs-tree /w/ud-tree /w/expect
mkdir -p /w/ubifs-tree/etc/hostapd /w/ubifs-tree/etc/p2000-ssh /w/ubifs-tree/usr/sbin && echo stock-like > /w/ubifs-tree/etc/issue
{ printf "\177ELF"; head -c 200000 /dev/urandom; } > /w/ubifs-tree/usr/sbin/dropbear; chmod 755 /w/ubifs-tree/usr/sbin/dropbear
printf "%s\n" "# stock-like template" ctrl_interface=/var/run/hostapd ssid=carplay_wifi hw_mode=g channel=11 interface=wlan0 driver=nl80211 \
  auth_algs=1 wpa=2 "wpa_passphrase=$PASS" wpa_key_mgmt=WPA-PSK rsn_pairwise=CCMP > /w/ubifs-tree/etc/hostapd/hostapd.conf
printf "%s\n" "start 192.168.43.20" "interface wlan0" "lease_file /data/udhcpd.leases" > /w/ubifs-tree/etc/udhcpd.conf
printf "ssh-ed25519 %s image\n" "$IKEY" > /w/ubifs-tree/etc/p2000-ssh/authorized_keys
mkdir -p /w/ud-tree/p2000-ssh/owner-keys && : > /w/ud-tree/msndatadef && chmod 700 /w/ud-tree/p2000-ssh /w/ud-tree/p2000-ssh/owner-keys
printf "%s\n" "$HK" > /w/ud-tree/p2000-ssh/dropbear_ed25519_host_key
printf "%s" "$CRED" > /w/ud-tree/p2000-ssh/owner.credential
printf "ssh-ed25519 %s owner\n" "$OKEY" > /w/ud-tree/p2000-ssh/owner-keys/authorized_keys
for f in seed seed.in-use seed.next; do printf "%s\n" "$SEED" > /w/ud-tree/p2000-ssh/$f; done
chmod 600 /w/ud-tree/p2000-ssh/*; chmod 700 /w/ud-tree/p2000-ssh/owner-keys; chmod 600 /w/ud-tree/p2000-ssh/owner-keys/authorized_keys
# what /carry must hold (compared with cmp in the guest, never printed)
mkdir -p /w/expect && cp /w/ud-tree/p2000-ssh/dropbear_ed25519_host_key /w/expect/hostkey && printf "%s" "$CRED" > /w/expect/cred
printf "%s" "$CRED2" > /w/expect/cred2 && cp /w/ubifs-tree/usr/sbin/dropbear /w/expect/dropbear && cp /w/ubifs-tree/etc/udhcpd.conf /w/expect/udhcpd.conf
printf "ssh-ed25519 %s owner\nssh-ed25519 %s image\n" "$OKEY" "$IKEY" > /w/expect/authorized_keys; printf "%s\n" "$PASS" > /w/expect/pass
# OUR root image (squashfs, as rootfs-nand/build.sh makes it): the marker and the copy of
# the (fake) stock files, root-only, with SHA256SUMS; and the old full stick root (no copy).
O=/tmp/own; rm -rf $O /w/oldroot; mkdir -p $O/etc $O/dev $O/proc $O/sys $O/run $O/tmp $O/r
echo "p2000 NAND root: nandsim own" > $O/etc/p2000-root
mkdir -p $O/etc/openp2000 && : > $O/etc/openp2000/mcu-ready.enable && chmod 644 $O/etc/openp2000/mcu-ready.enable
S=$O/usr/share/p2000-stock; mkdir -p $S/usr/sbin $S/etc/hostapd
cp /w/ubifs-tree/usr/sbin/dropbear $S/usr/sbin/dropbear; cp /w/ubifs-tree/etc/hostapd/hostapd.conf $S/etc/hostapd/hostapd.conf
cp /w/ubifs-tree/etc/udhcpd.conf $S/etc/udhcpd.conf
(cd $S && find . -type f | sed "s#^\./##" | LC_ALL=C sort | xargs sha256sum > /tmp/sums && mv /tmp/sums SHA256SUMS)
chmod 600 $S/SHA256SUMS $S/etc/udhcpd.conf $S/etc/hostapd/hostapd.conf; chmod 700 $S/usr/sbin/dropbear; find $S -type d -exec chmod 700 {} +
mksquashfs $O /w/own.sqsh -comp zstd -b 65536 -noappend -no-progress -all-root -no-xattrs -mkfs-time 0 -all-time 0 > /dev/null
rm -rf $O
mkdir -p /w/oldroot/etc && echo "p2000 stick root: nandsim old full root" > /w/oldroot/etc/p2000-root
printf "ssh-ed25519 %s owner\n" "$OKEY" > /w/expect/own-authorized_keys
cp /opt/busybox-armel/bin/busybox /w/busybox
'

# ---- 2. UBI images (p2000-emulation: mtd-utils 2.1.4) ----------------------------------
docker run --rm --entrypoint sh -v "$OUT/work":/w p2000-emulation:0.1 -euc '
cd /w
ini() { printf "[rootfs]\nmode=ubi\nimage=%s\nvol_id=0\nvol_type=%s\nvol_name=rootfs\n%s" "$1" "$2" "$3" > "$4"; }
ini root-zstd.sqsh static "vol_flags=skip-check
" zstd-skip.ini
ini root-zstd.sqsh static "" zstd-check.ini
ini root-lz4.sqsh static "vol_flags=skip-check
" lz4-skip.ini
ini own.sqsh static "vol_flags=skip-check
" own.ini
for n in zstd-skip zstd-check lz4-skip own; do /usr/sbin/ubinize -o $n.ubi -p 131072 -m 2048 -s 2048 -O 2048 $n.ini; done
/usr/sbin/mkfs.ubifs -r ubifs-tree -m 2048 -e 126976 -c 800 -x lzo -o stock.ubifs
printf "[rootfs]\nmode=ubi\nimage=stock.ubifs\nvol_id=0\nvol_type=dynamic\nvol_name=rootfs\nvol_size=20MiB\n" > stock.ini
/usr/sbin/ubinize -o stock.ubi -p 131072 -m 2048 -s 2048 -O 2048 stock.ini
# userdata as the vendor userdata.img: one dynamic volume "userdata", autoresize, UBIFS
# LZO with the free-space fixup flag, max 48 LEBs (the 6 MiB partition).
/usr/sbin/mkfs.ubifs -r ud-tree -m 2048 -e 126976 -c 48 -x lzo -F -o userdata.ubifs
printf "[userdata]\nmode=ubi\nimage=userdata.ubifs\nvol_id=0\nvol_type=dynamic\nvol_name=userdata\nvol_flags=autoresize\n" > userdata.ini
/usr/sbin/ubinize -o userdata.ubi -p 131072 -m 2048 -s 2048 -O 2048 userdata.ini
/usr/sbin/ubinize --version | head -1 > ubinize.version
'

# ---- 3. damaged images, initramfs (p2000-k419) -------------------------------------------
docker run --rm -v "$OUT/work":/w -v "$K612":/k612:ro p2000-k419:0.3 sh -euc '
cd /w
python3 -I - <<PY
d = open("zstd-skip.ubi", "rb").read()
# missing LEBs: drop the last PEB (the end of the static volume)
open("missing.ubi", "wb").write(d[:-131072])
# CRC error: one data byte of the third data PEB flipped, in the image WITHOUT skip-check
c = bytearray(open("zstd-check.ubi", "rb").read())
c[4 * 131072 + 4096 + 1000] ^= 0x01
open("crcbad.ubi", "wb").write(bytes(c))
c = bytearray(open("zstd-skip.ubi", "rb").read())
c[4 * 131072 + 4096 + 1000] ^= 0x01
open("crcbad-skip.ubi", "wb").write(bytes(c))
PY
rm -rf ir && mkdir -p ir/bin ir/img ir/lib/p2000 ir/proc ir/sys ir/dev ir/tmp ir/mnt ir/run
cp busybox ir/bin/busybox && chmod 755 ir/bin/busybox
cp ubi.ko ir/ubi.ko; cp ubifs.ko ir/ubifs.ko
cp /k612/install/nand-root.sh ir/lib/p2000/nand-root.sh; cp /k612/install/flash-carry.sh ir/lib/p2000/flash-carry.sh
cp /k612/initramfs/p2000-autostart ir/lib/p2000/p2000-autostart.sh; cp /k612/install/p2000-autostart ir/lib/p2000/p2000-autostart-install.sh
cp /k612/install/stick-hygiene.sh ir/lib/p2000/stick-hygiene.sh
for n in zstd-skip zstd-check lz4-skip stock missing crcbad crcbad-skip userdata own; do cp $n.ubi ir/img/; done
cp -R expect ir/expect; cp -R oldroot ir/oldroot
cp root-zstd.sha ir/img/zstd.sha; cp root-lz4.sha ir/img/lz4.sha; cp big.sha ir/img/big.sha
cat > ir/init <<"INIT"
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t devtmpfs devtmpfs /dev
mount -t debugfs debugfs /sys/kernel/debug; mkdir -p /dev/pts && mount -t devpts devpts /dev/pts
S=; for a in $(cat /proc/cmdline); do case $a in p2000test=*) S=${a#p2000test=} ;; esac; done
R() { echo "RESULT $S $*"; }
echo "== /proc/mtd"; cat /proc/mtd
m6=$(sed -n "s/^\(mtd[0-9]*\): .*\"rootfs\"$/\1/p" /proc/mtd); wr=$(sed -n "s/^\(mtd[0-9]*\): .*\"rootfs-writer\"$/\1/p" /proc/mtd)
R "partitions $(grep -c "^mtd" /proc/mtd) rootfs=$m6 writer=$wr flags=$(cat /sys/class/mtd/$m6/flags) writer-flags=$(cat /sys/class/mtd/$wr/flags)"
wear() { f=$(find /sys/kernel/debug -name nandsim_wear_report | head -1); grep -i "total" $f | tr -s " " | tr "\n" " "; }
case $S in flash*) . /flashtest.sh; poweroff -f ;; own*) . /owntest.sh; poweroff -f ;; esac
img=/img/$S.ubi
[ -f $img ] && dd if=$img of=/dev/$wr bs=2048 2>/dev/null && R "written $(wc -c < $img) bytes through $wr"
# All 848 PEBs of the rootfs partition (about 5 s under TCG with 128 KiB reads),
# and the erase counters of nandsim (the master MTD exposes them).
n=848
hsh() { dd if=/dev/${m6}ro bs=131072 count=$n 2>/dev/null | sha256sum | cut -c1-64; }
t0=$(cut -d" " -f1 /proc/uptime); h1=$(hsh); w1=$(wear)
R "hashed $n PEBs of $m6 in $(awk "BEGIN{print $(cut -d" " -f1 /proc/uptime)-$t0}") s"
[ -n "$w1" ] || R "NO WEAR REPORT"

if insmod /ubi.ko mtd=rootfs,2048 block=0,rootfs; then R "ubi loaded"; else R "ubi load failed (attach refused)"; fi
dmesg | grep -i -E "ubi|squashfs" | sed "s/^/  k: /"
dmesg | grep -q "MTD device [0-9]* is write-protected, attach in read-only mode" && R "ubi attached read-only (write-protected MTD)"
dmesg | grep -q "read-only mode" && R "ubi refused its own write/erase attempts: $(dmesg | grep -c "error: .*read-only mode") times"
[ -f /sys/class/ubi/ubi0/ro_mode ] && R "ro_mode $(cat /sys/class/ubi/ubi0/ro_mode)"
echo "console=ttyAMA0 ubi.mtd=rootfs ubi.block=0,rootfs" > /tmp/cmdline
say() { echo "SAY $*"; }; mirror() { :; }; stick_root_up() { :; }; autostart() { :; }; dir=
NAND_CMDLINE=/tmp/cmdline NAND_SRC=/tmp/root.src
. /lib/p2000/nand-root.sh
if nand_root_up; then
	R "root nand: $(cat /newroot/etc/p2000-root)"
	[ "$(sha256sum /newroot/payload/big | cut -c1-64)" = "$(cat /img/big.sha)" ] && R "payload ok"
	c=zstd; case $S in lz4*) c=lz4 ;; esac
	[ "$(sha256sum /dev/ubiblock0_0 | cut -c1-64)" = "$(cat /img/$c.sha)" ] && R "ubiblock = squashfs image byte for byte"
	echo changed > /newroot/etc/p2000-root && R "overlay writable (RAM)"
	dd if=/dev/zero of=/dev/ubiblock0_0 bs=512 count=1 conv=notrunc 2>/dev/null && R "WRITE ubiblock ACCEPTED" || R "write ubiblock refused"
	dd if=/dev/zero of=/dev/$m6 bs=2048 count=1 2>/dev/null && R "WRITE $m6 ACCEPTED" || R "write $m6 refused"
	ubirename /dev/ubi0 rootfs renamed 2>/dev/null && R "RENAME ACCEPTED" || R "rename refused"
	for p in /newroot/dev/shm /newroot/dev/pts /newroot/dev /newroot/proc /newroot/sys /newroot/run /newroot/tmp /newroot /r/rw /r/ro; do umount $p 2>/dev/null; done
else
	R "root refused: $nand_why"
fi
rmmod ubi 2>/dev/null && R "ubi detached"
h2=$(hsh); w2=$(wear)
[ "$h1" = "$h2" ] && R "rootfs PEBs 0..$((n - 1)) unchanged (sha256 ${h1%${h1#????????????????}})" || R "ROOTFS CHANGED"
[ "$w1" = "$w2" ] && R "no erase (nandsim wear: $w2)" || R "ERASES: before $w1 after $w2"
dmesg | grep -i -E "read-only mode|EROFS|erase|scrub" | sed "s/^/  k2: /"
R done
poweroff -f
INIT
chmod 755 ir/init
# The cold-start carry from the flash (sourced by /init for p2000test=flash and flash-dirty).
cat > ir/flashtest.sh <<"FLASH"
mt() { sed -n "s/^\(mtd[0-9]*\): .*\"$1\"$/\1/p" /proc/mtd; }
m7=$(mt userdata); uw=$(mt userdata-writer); sc=$(mt scratch)
R "userdata=$m7 flags=$(cat /sys/class/mtd/$m7/flags) userdata-writer=$uw scratch=$sc"
dd if=/img/stock.ubi of=/dev/$wr bs=2048 2>/dev/null && R "stock-like UBIFS root written to $m6"
if [ "$S" = flash-fresh ]; then
	# straight from ubinize: never attached read-write, so the volume was never
	# auto-resized (13 LEBs, UBIFS needs 17): a mount that must fail, harmlessly
	dd if=/img/userdata.ubi of=/dev/$uw bs=2048 2>/dev/null && R "userdata image written to $m7 as built (never attached read-write)"
else
	# as on the unit: stock attached it read-write (auto-resize) and mounted it -o sync
	dd if=/img/userdata.ubi of=/dev/$sc bs=2048 2>/dev/null
	insmod /ubi.ko mtd=scratch,2048 && insmod /ubifs.ko && mkdir -p /x && mount -t ubifs -o sync ubi0:userdata /x &&
		R "scratch copy attached (auto-resized) and mounted read-write -o sync (as stock mounts /data)"
	if [ "$S" = flash-dirty ]; then
		cat /expect/cred2 > /x/p2000-ssh/owner.credential && echo after > /x/p2000-ssh/journal-only &&
			R "credential replaced and a file added after the last commit (journal only)"
		dd if=/dev/$sc of=/tmp/ud.img bs=131072 count=48 2>/dev/null && R "raw copy of the scratch range taken while mounted (= power cut)"
		umount /x
	else
		umount /x && R "unmounted cleanly (as after a normal stock shutdown)"
		dd if=/dev/$sc of=/tmp/ud.img bs=131072 count=48 2>/dev/null
	fi
	rmmod ubifs; rmmod ubi
	dd if=/tmp/ud.img of=/dev/$uw bs=2048 2>/dev/null && R "that userdata written to $m7"
	rm -f /tmp/ud.img
fi
dmesg -c > /dev/null
hs() { dd if=/dev/${1}ro bs=131072 count=$2 2>/dev/null | sha256sum | cut -c1-64; }
a6=$(hs $m6 848); a7=$(hs $m7 48); w1=$(wear)
# as the NAND kernel command line: ubi.mtd=rootfs ubi.mtd=userdata,0,0,1 ubi.block=0,rootfs
if insmod /ubi.ko mtd=rootfs,2048 mtd=userdata,2048,0,1 block=0,rootfs && insmod /ubifs.ko; then R "ubi (rootfs; userdata as ubi1) and ubifs loaded"; else R "LOAD FAILED"; fi
dmesg | grep -i -E "ubi" | sed "s/^/  k: /"
R "ubi1: mtd_num $(cat /sys/class/ubi/ubi1/mtd_num) ro_mode $(cat /sys/class/ubi/ubi1/ro_mode) volume $(cat /sys/class/ubi/ubi1_0/name) $(cat /sys/class/ubi/ubi1_0/type); ubi0 ro_mode $(cat /sys/class/ubi/ubi0/ro_mode)"
dmesg | grep -q "skip auto-resize because of R/O mode" && R "auto-resize skipped (R/O mode)"
mkdir -p /tmp/net/wlan0; echo 02:00:00:00:12:ab > /tmp/net/wlan0/address
say() { echo "SAY $*"; }; net_up() { echo NET_UP; return 0; }; dir=; nand_deadline=
FC_SYS_NET=/tmp/net FC_STARTED=/tmp/carry.started FC_NETSTATUS=/tmp/net.status FC_WHY=/tmp/carry.why
. /lib/p2000/flash-carry.sh
carry_tick
i=0; while [ ! -f /tmp/net.status ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
R "flash carry done, network status $(cat /tmp/net.status 2>/dev/null)"
dmesg | grep -i ubifs | sed "s/^/  k: /"
dmesg | grep -q "UBIFS.*recovery needed" && R "ubifs: recovery needed"
dmesg | grep -q "UBIFS.*recovery deferred" && R "ubifs: recovery deferred (read-only mount)"
C=/carry
md() { ls -ld "$1" | cut -c1-10; }
[ "$(md $C)" = drwx------ ] && [ "$(md $C/dropbear)" = -rwx------ ] && [ -z "$(ls -l $C | sed 1d | grep -v "^-rw-------" | grep -v " dropbear$")" ] &&
	R "/carry 0700, files 0600, dropbear 0700: $(ls $C | tr "\n" " ")"
cred=/expect/cred; what="as written"; [ "$S" = flash-dirty ] && cred=/expect/cred2 what="the one written after the commit: journal replayed in RAM"
[ "$S" = flash-fresh ] && [ ! -e $C ] && [ "$(cat /tmp/net.status)" = none ] && R "refused as expected: no /carry, network status none (UBIFS: too few LEBs)"
cmp -s $C/hostkey /expect/hostkey && cmp -s $C/owner.credential $cred && cmp -s $C/authorized_keys /expect/authorized_keys &&
	cmp -s $C/dropbear /expect/dropbear && cmp -s $C/udhcpd.conf /expect/udhcpd.conf && [ ! -e $C/seed ] &&
	R "host key, credential ($what), owner + image keys, Dropbear, DHCP as on the flash; no seed"
[ "$(sed -n "s/^wpa_passphrase=//p" $C/hostapd.conf)" = "$(cat /expect/pass)" ] && grep -qx ssid=carplay_12ab $C/hostapd.conf &&
	grep -qx hw_mode=g $C/hostapd.conf && grep -qx channel=6 $C/hostapd.conf && [ "$(cat $C/wlan0.addr)" = "192.168.43.1 255.255.255.0" ] &&
	R "hostapd.conf: the template passphrase, ssid carplay_12ab, 2.4 GHz channel 6 (no country set); wlan0.addr 192.168.43.1"
[ "$(grep -c " ubifs " /proc/mounts)" = 0 ] && [ ! -e /run/p2000-flash ] && [ ! -e /carry.flash ] && R "nothing left mounted, no work directory"
# attempts to write: a read-write mount, then a write and a read-write remount on a read-only mount, then the MTD
mkdir -p /y /z
mount -t ubifs ubi1:userdata /z 2>/dev/null
if grep -q " /z ubifs rw" /proc/mounts; then R "READ-WRITE MOUNT ACCEPTED"
elif dmesg | grep -q "cannot mount read-write - read-only media"; then R "read-write mount refused by UBIFS (read-only media; BusyBox then retries read-only)"
else R "read-write mount refused"; fi
umount /z 2>/dev/null
mount -t ubifs -o ro ubi1:userdata /y && R "mounted again read-only for the write attempts"
[ "$S" = flash-dirty ] && [ "$(cat /y/p2000-ssh/journal-only 2>/dev/null)" = after ] && R "the journal-only file is visible"
touch /y/new 2>/dev/null && R "WRITE ACCEPTED" || R "write refused (read-only mount)"
mount -o remount,rw /y 2>/dev/null && R "REMOUNT RW ACCEPTED" || R "remount read-write refused"
dd if=/dev/zero of=/dev/$m7 bs=2048 count=1 2>/dev/null && R "WRITE $m7 ACCEPTED" || R "write $m7 refused"
dmesg | grep -i -E "ubifs|read-only|EROFS" | tail -n 8 | sed "s/^/  k3: /"
umount /y
rmmod ubifs && rmmod ubi && R "ubifs and ubi unloaded"
b6=$(hs $m6 848); b7=$(hs $m7 48); w2=$(wear)
[ "$a6" = "$b6" ] && R "mtd6 unchanged" || R "MTD6 CHANGED"
[ "$a7" = "$b7" ] && R "mtd7 (userdata) unchanged (sha256 ${a7%${a7#????????????????}})" || R "USERDATA CHANGED"
[ "$w1" = "$w2" ] && R "no erase (nandsim wear: $w2)" || R "ERASES: before $w1 after $w2"
R done
FLASH
# OUR root image in mtd6 (sourced by /init for p2000test=own, own-stick, own-stick-off).
cat > ir/owntest.sh <<"OWN"
mt() { sed -n "s/^\(mtd[0-9]*\): .*\"$1\"$/\1/p" /proc/mtd; }
m7=$(mt userdata); uw=$(mt userdata-writer); sc=$(mt scratch)
dd if=/img/own.ubi of=/dev/$wr bs=2048 2>/dev/null && R "our root image (static volume, squashfs with usr/share/p2000-stock) written to $m6"
# userdata as in "flash": attached read-write once (auto-resized), mounted -o sync, unmounted cleanly
dd if=/img/userdata.ubi of=/dev/$sc bs=2048 2>/dev/null
insmod /ubi.ko mtd=scratch,2048 && insmod /ubifs.ko && mkdir -p /x && mount -t ubifs -o sync ubi0:userdata /x && umount /x &&
	R "userdata prepared as after a stock shutdown"
dd if=/dev/$sc of=/tmp/ud.img bs=131072 count=48 2>/dev/null; rmmod ubifs; rmmod ubi
dd if=/tmp/ud.img of=/dev/$uw bs=2048 2>/dev/null && R "that userdata written to $m7"; rm -f /tmp/ud.img
dmesg -c > /dev/null
hs() { dd if=/dev/${1}ro bs=131072 count=$2 2>/dev/null | sha256sum | cut -c1-64; }
a6=$(hs $m6 848); a7=$(hs $m7 48); w1=$(wear)
if insmod /ubi.ko mtd=rootfs,2048 mtd=userdata,2048,0,1 block=0,rootfs && insmod /ubifs.ko; then R "ubi (rootfs; userdata as ubi1) and ubifs loaded"; else R "LOAD FAILED"; fi
R "ubi0 ro_mode $(cat /sys/class/ubi/ubi0/ro_mode) volume $(cat /sys/class/ubi/ubi0_0/name) $(cat /sys/class/ubi/ubi0_0/type); ubi1 ro_mode $(cat /sys/class/ubi/ubi1/ro_mode)"
mkdir -p /tmp/net/wlan0; echo 02:00:00:00:12:ab > /tmp/net/wlan0/address
echo "console=ttyAMA0 ubi.mtd=rootfs ubi.block=0,rootfs" > /tmp/cmdline
say() { echo "SAY $*"; }; mirror() { :; }; autostart() { echo AUTOSTART; }; net_up() { echo NET_UP; return 0; }
# the stick root: no loop device in this kernel, so the old full root tree is copied to /r/ro
stick_root_up() { echo STICK_ROOT_UP; mkdir -p /r/ro /newroot/etc && mount -t tmpfs tmpfs /r/ro && cp -a /oldroot/. /r/ro/ &&
	cp /oldroot/etc/p2000-root /newroot/etc/p2000-root; }
NAND_CMDLINE=/tmp/cmdline NAND_SRC=/tmp/root.src
FC_SYS_NET=/tmp/net FC_STARTED=/tmp/carry.started FC_NETSTATUS=/tmp/net.status FC_WHY=/tmp/carry.why FC_ROOT_SRC=/tmp/root.src
dir= nand_deadline=
case $S in own-stick*) mkdir -p /mnt && : > /mnt/p2000-root.sqsh && dir=/mnt && R "stick (simulated): /mnt with p2000-root.sqsh, the old full root" ;; esac
[ "$S" = own-stick-off ] && : > /mnt/p2000-nand-root.off && R "stick has p2000-nand-root.off"
. /lib/p2000/nand-root.sh
. /lib/p2000/flash-carry.sh
root_up && autostart
R "root in use: $(cat /tmp/root.src 2>/dev/null)"
[ -d /r/ro/usr/share/p2000-stock ] && R "copy in the root in use: $(ls -ld /r/ro/usr/share/p2000-stock | cut -c1-10) $(find /r/ro/usr/share/p2000-stock -type f | wc -l) files, modes $(find /r/ro/usr/share/p2000-stock -type f -exec ls -l {} \; | cut -c1-10 | sort | uniq -c | tr -s " " | tr "\n" ",")"
# the MCU ready step of the install autostart, as the unit runs it (lib mode; the send is a stub)
(
	P2000_INSTALL_LIB=1 P2000_AUTOSTART_BASE=/lib/p2000/p2000-autostart.sh P2000_HYGIENE_LIB=/lib/p2000/stick-hygiene.sh
	. /lib/p2000/p2000-autostart-install.sh
	ROOT=/newroot STICK=/mnt MCU_ENABLE=/mnt/p2000-mcu-ready.enable KMOD_DIR=/tmp/kmod MCU_LOG=/tmp/mcu.log
	mkdir -p /tmp/kmod/bin && printf "#!/bin/sh\n" > /tmp/kmod/bin/p2000-mcu-ready && chmod 755 /tmp/kmod/bin/p2000-mcu-ready
	mark() { echo "MARK $1 $2"; }; mcu_ready_send() { echo MCU_SEND; }
	mcu_ready_step
) > /tmp/mcu.out 2>&1
R "mcu-ready step: $(sed -n "s/^MARK mcu-ready //p" /tmp/mcu.out) ($(cat /tmp/mcu.log 2>/dev/null | grep -c MCU_SEND) send)"
carry_tick
i=0; while [ ! -f /tmp/net.status ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
R "flash carry done, network status $(cat /tmp/net.status 2>/dev/null)"
dmesg | grep -i ubifs | sed "s/^/  k: /"
R "UBIFS mounts during the carry: $(dmesg | grep -c "UBIFS (ubi[0-9]:0): UBIFS: mounted") ($(dmesg | grep "UBIFS (ubi[0-9]:0): UBIFS: mounted" | sed "s/.*(\(ubi[0-9]\):0).*/\1/" | tr "\n" " "))"
C=/carry
md() { ls -ld "$1" | cut -c1-10; }
if [ "$S" = own-stick-off ]; then
	[ ! -e $C ] && [ "$(cat /tmp/net.status)" = none ] && R "refused as expected: no /carry, network status none (the stick root has no copy)"
else
	[ "$(md $C)" = drwx------ ] && [ "$(md $C/dropbear)" = -rwx------ ] && [ -z "$(ls -l $C | sed 1d | grep -v "^-rw-------" | grep -v " dropbear$")" ] &&
		R "/carry 0700, files 0600, dropbear 0700: $(ls $C | tr "\n" " ")"
	cmp -s $C/hostkey /expect/hostkey && cmp -s $C/owner.credential /expect/cred && cmp -s $C/authorized_keys /expect/own-authorized_keys &&
		cmp -s $C/dropbear /expect/dropbear && cmp -s $C/udhcpd.conf /expect/udhcpd.conf && [ ! -e $C/seed ] &&
		R "host key, credential, owner keys from userdata; Dropbear, DHCP from the copy in our root image; no seed"
	[ "$(sed -n "s/^wpa_passphrase=//p" $C/hostapd.conf)" = "$(cat /expect/pass)" ] && grep -qx ssid=carplay_12ab $C/hostapd.conf &&
		grep -qx channel=6 $C/hostapd.conf && R "hostapd.conf: the template passphrase (from our root image), ssid carplay_12ab, 2.4 GHz channel 6 (no country set)"
fi
[ "$(grep -c " ubifs " /proc/mounts)" = 0 ] && [ ! -e /run/p2000-flash ] && [ ! -e /carry.flash ] && R "nothing UBIFS left mounted, no work directory"
dd if=/dev/zero of=/dev/ubiblock0_0 bs=512 count=1 conv=notrunc 2>/dev/null && R "WRITE ubiblock ACCEPTED" || R "write ubiblock refused"
for p in /newroot/dev/shm /newroot/dev/pts /newroot/dev /newroot/proc /newroot/sys /newroot/run /newroot/tmp /newroot /r/rw /r/ro; do umount $p 2>/dev/null; done
rmmod ubifs && rmmod ubi && R "ubifs and ubi unloaded"
b6=$(hs $m6 848); b7=$(hs $m7 48); w2=$(wear)
[ "$a6" = "$b6" ] && R "mtd6 (our root image) unchanged" || R "MTD6 CHANGED"
[ "$a7" = "$b7" ] && R "mtd7 (userdata) unchanged" || R "USERDATA CHANGED"
[ "$w1" = "$w2" ] && R "no erase (nandsim wear: $w2)" || R "ERASES: before $w1 after $w2"
R done
OWN
(cd ir && find . | sort | cpio -o -H newc 2>/dev/null) | gzip -9 > initramfs.cpio.gz
'

# ---- 4. boots (p2000-emulation: qemu-system-arm) -------------------------------------------
# Partitions as ark_nand_ro's table (all read-only), then the writable alias.
P="128k(S-Loader)ro,512k(U-boot)ro,512k(U-boot_back)ro,256k(U-boot-Env)ro,256k(arkdata)ro,4m(kernel)ro"
P="$P,0x6a00000(rootfs)ro,6m(userdata)ro,512k(bootlogo)ro,3m(bootanimation)ro,3m(reversingtrack)ro,256k(Unicode)ro,0x3a0000(tail)ro"
P="$P,0x6a00000@0x5a0000(rootfs-writer),0x600000@0x6fa0000(userdata-writer),0x600000@0x7620000(scratch)"
: > "$OUT/results.txt"
for s in zstd-skip lz4-skip zstd-check stock missing crcbad crcbad-skip erased flash flash-dirty flash-fresh own own-stick own-stick-off; do
  docker run --rm --entrypoint sh -v "$OUT/work":/w p2000-emulation:0.1 -c "timeout 600 qemu-system-arm -M virt -cpu cortex-a15 -m 512 -nographic -no-reboot -nic none \
    -kernel /w/zImage -initrd /w/initramfs.cpio.gz \
    -append '\"mtdparts=NAND 128MiB 3,3V 8-bit:$P\" console=ttyAMA0 nandsim.id_bytes=0x01,0xf1,0x80,0x1d p2000test=$s'" \
    > "$OUT/boot-$s.log" 2>&1 || true
  grep '^RESULT' "$OUT/boot-$s.log" | tr -d '\r' | tee -a "$OUT/results.txt"
done
# No fake secret may appear anywhere in the console logs (flash-carry.sh never prints them).
if grep -q -F -f "$OUT/work/fake-secrets.txt" "$OUT"/boot-*.log; then
  echo "RESULT host FAKE SECRET IN A CONSOLE LOG" | tee -a "$OUT/results.txt"
else
  echo "RESULT host no fake secret in any console log ($(wc -l < "$OUT/work/fake-secrets.txt") values, $(ls "$OUT"/boot-*.log | wc -l) logs)" | tee -a "$OUT/results.txt"
fi
rm -rf "$OUT/work/fake-secrets.txt" "$OUT/work/ud-tree" "$OUT/work/ubifs-tree" "$OUT/work/expect" "$OUT/work/ir/expect"
echo "logs: $OUT/boot-*.log"
