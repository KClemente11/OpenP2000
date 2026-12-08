#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# nandsim-test.sh [rootfs.img] - boot the NAND root image on a simulated NAND under qemu.
#
# The same Linux 6.12.118 sources as the unit kernel, built for qemu's ARM "virt" board
# (Cortex-A15, 32-bit) with nandsim, read-only-capable UBI (module, with ubiblock) and
# squashfs zstd. The simulated chip has the unit's geometry (128 MiB, 2 KiB pages, 64-byte OOB,
# 128 KiB blocks) and partitions 45 + 848 + rest blocks, so mtd1 is mtd6's size and offset.
# The guest's init then does what the unit will do:
#   1. dd rootfs.img to the erased partition (the U-Boot updater's `nand scrub` + `nand write`
#      of the file size; the remaining 221 PEBs stay blank),
#   2. makes that MTD read-only (a test-only nandsim parameter added to the scratch copy of the
#      sources by this script: clears MTD_WRITEABLE, as the unit's read-only NAND driver does),
#   3. insmod ubi.ko mtd=1,2048 block=0,rootfs  (= ubi.mtd=rootfs ubi.block=0,rootfs on the unit),
#   4. mount -t squashfs -o ro /dev/ubiblock0_0, compares the device's SHA-256 with the squashfs
#      file and checks the module and LIVI binary hashes inside.
# Not the unit: nandsim allows sub-page writes (hence mtd=1,2048 like the unit's VID offset) and
# uses software Hamming ECC; timings are qemu's. Writes only nandsim-console.txt next to the image; own docker
# volume p2000-rootfs-nand-ksim (kept between runs to reuse the kernel build; KSIM_CLEAN=1 removes it).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
IMG=${1:-$HERE/../../build/k612/rootfs-nand/rootfs.img}
IMG=$(cd "$(dirname "$IMG")" && pwd)/$(basename "$IMG")
SQ=$(dirname "$IMG")/p2000-root-nand.sqsh
CON=$(dirname "$IMG")/nandsim-console.txt
TOOLS=p2000-k419:0.3
QEMU=p2000-emulation:0.1
VOL=p2000-rootfs-nand-ksim
SCR=$(mktemp -d "${TMPDIR:-/tmp}/p2000-nandsim.XXXXXX")
trap 'rm -rf "$SCR"; [ "${KSIM_CLEAN:-0}" = 1 ] && docker volume rm -f $VOL >/dev/null 2>&1; true' EXIT
docker volume create $VOL >/dev/null
echo "== kernel (6.12.118 for qemu virt, nandsim + ubi.ko)"
docker run --rm -v p2000-k612-src:/s:ro -v $VOL:/k "$TOOLS" sh -ec '
	if [ ! -f /k/done ]; then
		rm -rf /k/linux-6.12.118 /k/o
		tar -C /k -xf /s/linux-6.12.118.tar.xz
		f=/k/linux-6.12.118/drivers/mtd/nand/raw/nandsim.c
		# test-only: "echo N > /sys/module/nandsim/parameters/make_ro" clears MTD_WRITEABLE on mtdN
		cat >> $f <<EOF

static int ns_make_ro(const char *val, const struct kernel_param *kp)
{
	struct mtd_info *m;
	int n;

	if (kstrtoint(val, 0, &n))
		return -EINVAL;
	m = get_mtd_device(NULL, n);
	if (IS_ERR(m))
		return PTR_ERR(m);
	m->flags &= ~MTD_WRITEABLE;
	put_mtd_device(m);
	pr_info("nandsim: mtd%d is now read-only (test)\n", n);
	return 0;
}
static const struct kernel_param_ops ns_make_ro_ops = { .set = ns_make_ro };
module_param_cb(make_ro, &ns_make_ro_ops, NULL, 0200);
EOF
		cd /k/linux-6.12.118
		M="make -s O=/k/o ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-"
		$M allnoconfig
		./scripts/config --file /k/o/.config --enable MMU --enable ARCH_MULTIPLATFORM --enable ARCH_MULTI_V7 --enable ARCH_VIRT --enable AEABI --enable VFP \
			--enable TTY --enable SERIAL_AMBA_PL011 --enable SERIAL_AMBA_PL011_CONSOLE --enable PRINTK --enable PRINTK_TIME \
			--enable BLK_DEV_INITRD --enable DEVTMPFS --enable DEVTMPFS_MOUNT --enable PROC_FS --enable SYSFS --enable TMPFS \
			--enable BINFMT_ELF --enable BINFMT_SCRIPT --enable MODULES --enable MODULE_UNLOAD --enable BLOCK \
			--enable MTD --enable MTD_BLKDEVS --enable MTD_BLOCK --enable MTD_CHAR --enable MTD_RAW_NAND \
			--enable MTD_NAND_NANDSIM --enable MTD_NAND_ECC_SW_HAMMING --module MTD_UBI --enable MTD_UBI_BLOCK \
			--set-val MTD_UBI_BEB_LIMIT 20 --enable MISC_FILESYSTEMS --enable SQUASHFS --enable SQUASHFS_ZSTD \
			--enable SQUASHFS_LZ4 --enable SQUASHFS_FILE_CACHE --enable SQUASHFS_DECOMP_SINGLE --set-val SQUASHFS_FRAGMENT_CACHE_SIZE 3
		$M olddefconfig
		for o in MMU=y ARCH_VIRT=y ARM_ARCH_TIMER=y MTD_NAND_NANDSIM=y MTD_UBI=m MTD_UBI_BLOCK=y SQUASHFS_ZSTD=y MTD_BLOCK=y SERIAL_AMBA_PL011_CONSOLE=y BLK_DEV_INITRD=y DEVTMPFS=y; do
			grep -qx "CONFIG_$o" /k/o/.config || { echo "config: CONFIG_$o did not hold" >&2; exit 1; }
		done
		$M -j"$(nproc)" zImage modules
		touch /k/done
	fi
	cp /k/o/arch/arm/boot/zImage /k/zImage; cp /k/o/drivers/mtd/ubi/ubi.ko /k/ubi.ko'
docker run --rm -v $VOL:/k:ro -v "$SCR":/x "$TOOLS" sh -ec 'cp /k/zImage /k/ubi.ko /x/; cp /opt/busybox-armel/bin/busybox /x/'
cp "$IMG" "$SCR/rootfs.img"
SQ_BYTES=$(wc -c < "$SQ" | tr -d ' ')
SQ_SHA=$(shasum -a 256 "$SQ" | cut -d' ' -f1)
VOLNAME=$(sed -n 's/^vol_name=//p' "$(dirname "$IMG")/ubinize.ini")
cat > "$SCR/init" <<EOF
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t devtmpfs devtmpfs /dev 2>/dev/null
r() { echo "RESULT \$*"; }
cat /proc/mtd
t0=\$(cut -d' ' -f1 /proc/uptime)
dd if=/rootfs.img of=/dev/mtdblock1 bs=131072 2>&1 | tail -n 1; sync
r "write: rootfs.img written to mtd1 (\$(cut -d' ' -f1 /proc/uptime) - \$t0 s)"
rm /rootfs.img
echo 1 > /sys/module/nandsim/parameters/make_ro
t0=\$(cut -d' ' -f1 /proc/uptime)
insmod /ubi.ko mtd=1,2048 block=0,$VOLNAME && r "attach: insmod ubi.ko mtd=1,2048 block=0,$VOLNAME ok (\$(cut -d' ' -f1 /proc/uptime) - \$t0 s)" || r "attach: FAILED"
dmesg | grep -E 'ubi|nandsim' | sed 's/^/  /'
for f in ro_mode bad_peb_count reserved_for_bad avail_eraseblocks total_eraseblocks max_vol_count; do r "ubi0 \$f=\$(cat /sys/class/ubi/ubi0/\$f 2>/dev/null)"; done
r "ubi0_0 name=\$(cat /sys/class/ubi/ubi0/ubi0_0/name) type=\$(cat /sys/class/ubi/ubi0/ubi0_0/type) data_bytes=\$(cat /sys/class/ubi/ubi0/ubi0_0/data_bytes) corrupted=\$(cat /sys/class/ubi/ubi0/ubi0_0/corrupted)"
ls -l /dev/ubiblock* 2>&1 | sed 's/^/  /'
t0=\$(cut -d' ' -f1 /proc/uptime)
mkdir -p /mnt && mount -t squashfs -o ro /dev/ubiblock0_0 /mnt && r "mount: squashfs from /dev/ubiblock0_0 ok (\$(cut -d' ' -f1 /proc/uptime) - \$t0 s)" || r "mount: FAILED"
r "marker: \$(cat /mnt/etc/p2000-root)"
for d in /mnt/usr/lib/p2000-kmod/*/; do
	r "kernel module tree \$(basename \$d)"
	for g in bt i2c audio media; do (cd \$d\$g && { [ ! -s SHA256SUMS ] && [ -z \$(ls | grep -v -x -e SHA256SUMS -e load-order.txt) ] || sha256sum -c SHA256SUMS >/dev/null 2>&1; }) && r "  \$g: SHA256SUMS ok" || r "  \$g: SHA256SUMS FAILED"; done
done
r "files: \$(find /mnt -type f | wc -l)"
(cd /mnt/opt/openp2000 && sha256sum -c MANIFEST.sha256 >/dev/null 2>&1) && r "openp2000 MANIFEST ok" || r "openp2000 MANIFEST FAILED"
# the copy of the unit's stock files (install/flash-carry.sh reads it): modes, owner and
# SHA256SUMS only, never the contents
P=/mnt/usr/share/p2000-stock
if [ -d \$P ]; then
	r "stock copy: \$(find \$P -type f | wc -l) files, modes \$(find \$P -exec ls -ld {} \\; | cut -c1-10 | sort | uniq -c | tr -s ' ' | tr '\n' ',')"
	[ -z "\$(find \$P -exec ls -ldn {} \\; | awk '\$3 != 0 || \$4 != 0')" ] &&
		[ -z "\$(find \$P -exec ls -ld {} \\; | cut -c1-10 | grep -v -x -e drwx------ -e -rw------- -e -rwx------)" ] &&
		[ "\$(ls -l \$P/usr/sbin/dropbear | cut -c1-10)" = -rwx------ ] && r "stock copy: root:root, directories 0700, files 0600, dropbear 0700" ||
		r "stock copy: modes or owner FAILED"
	(cd \$P && sha256sum -c SHA256SUMS >/dev/null 2>&1) && r "stock copy: SHA256SUMS ok" || r "stock copy: SHA256SUMS FAILED"
else
	r "stock copy: none in this image"
fi
t0=\$(cut -d' ' -f1 /proc/uptime)
s=\$(dd if=/dev/ubiblock0_0 bs=65536 count=\$(( ($SQ_BYTES + 65535) / 65536 )) 2>/dev/null | head -c $SQ_BYTES | sha256sum | cut -d' ' -f1)
[ "\$s" = $SQ_SHA ] && r "ubiblock0_0: first $SQ_BYTES bytes equal the squashfs ($SQ_SHA, \$(cut -d' ' -f1 /proc/uptime) - \$t0 s)" || r "ubiblock0_0: sha256 \$s differs"
dmesg | grep -i -E 'error|fail|warn' | grep -v 'make_ro' | sed 's/^/  dmesg: /'
r done
poweroff -f
EOF
chmod 755 "$SCR/init"
(cd "$SCR" && mkdir -p root/bin root/proc root/sys root/dev && cp busybox root/bin/busybox && cp init ubi.ko rootfs.img root/ && chmod 755 root/bin/busybox)
docker run --rm -v "$SCR":/x "$QEMU" sh -ec '
	cd /x/root && find . | cpio -o -H newc 2>/dev/null > /x/initrd.cpio
	timeout 900 qemu-system-arm -M virt -cpu cortex-a15 -m 640 -nographic -no-reboot -nic none -kernel /x/zImage -initrd /x/initrd.cpio \
		-append "console=ttyAMA0 rdinit=/init nandsim.first_id_byte=0xec nandsim.second_id_byte=0xf1 nandsim.third_id_byte=0x00 nandsim.fourth_id_byte=0x95 nandsim.parts=45,848"' 2>&1 | tr -d '\r' > "$CON" || true
echo "console: $CON"
grep -E 'RESULT|^  ' "$CON" | grep -v '^  *$' || true
grep -q 'RESULT done' "$CON" || { tail -n 40 "$CON"; echo "guest did not finish" >&2; exit 1; }
! grep -E 'RESULT .*(FAILED|differs)' "$CON" >/dev/null
