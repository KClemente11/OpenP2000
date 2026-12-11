#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Runs inside the build container. /src is the source volume, /k419 this
# directory (read-only), /out the output directory.
set -eu
# FETCH_ONLY=1 (release/build-release.sh): only the pinned commit's LCD driver files that
# kernel-boot/k612/inner.sh reads, into a volume of its own; no 4.19 build.
if [ ! -d /src/repo ]; then
  git clone -q --filter=blob:none --sparse "$REPO" /src/repo
  if [ "${FETCH_ONLY:-0}" = 1 ]; then
    git -C /src/repo sparse-checkout set linux/drivers/video/fbdev/arkmicro linux/include/linux/soc/arkmicro
  else
    git -C /src/repo sparse-checkout set linux
  fi
fi
cd /src/repo
[ "$(git rev-parse HEAD)" = "$COMMIT" ] || { git fetch -q --depth 1 origin "$COMMIT"; git checkout -q "$COMMIT"; }
[ "$(git rev-parse HEAD)" = "$COMMIT" ] || { echo "source is not at $COMMIT" >&2; exit 1; }
[ "${FETCH_ONLY:-0}" = 0 ] || { echo "k419 source volume at $COMMIT (fetch only)"; exit 0; }
# Start from the pinned commit's files, then apply our patches (k419/patches).
git checkout -q -- linux
for p in /k419/patches/*.patch; do git apply "$p"; done
[ -z "$(git status --porcelain -- linux | grep -v 'ark1668_p2000_diag.dts\|rtl8811cu/Makefile\|arkmicro/ark1668_lcdfb.c\|serial/ark_uart.c')" ] || { echo "source tree has unexpected changes" >&2; exit 1; }
S=/src/repo/linux
O=/src/out-diag
mkdir -p "$O"
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-

cp /k419/ark1668_p2000_diag.dts "$S/arch/arm/boot/dts/"
grep -q ark1668_p2000_diag.dtb "$S/arch/arm/boot/dts/Makefile" ||
  printf '\ndtb-$(CONFIG_ARCH_ARKMICRO) += ark1668_p2000_diag.dtb\n' >> "$S/arch/arm/boot/dts/Makefile"

# Initramfs: static BusyBox (Debian bookworm armel) and the init script.
BB=$(ls /opt/busybox-armel/bin/busybox)
mkdir -p "$O/p2000-initramfs" && cp /k419/initramfs/init "$O/p2000-initramfs/init"
sh /k419/hostapd/build.sh "$O/p2000-initramfs/hostapd"
arm-linux-gnueabihf-gcc -static -O2 -Wall -Werror -o "$O/p2000-initramfs/p2000-videotest" /k419/tools/videotest.c
arm-linux-gnueabihf-strip "$O/p2000-initramfs/p2000-videotest"
arm-linux-gnueabihf-gcc -static -O2 -Wall -Wextra -Werror -o "$O/p2000-initramfs/p2000-mculisten" /k419/tools/mculisten.c
arm-linux-gnueabihf-strip "$O/p2000-initramfs/p2000-mculisten"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$O/p2000-initramfs/passwd"
printf 'root:x:0:\n' > "$O/p2000-initramfs/group"
printf '/bin/sh\n' > "$O/p2000-initramfs/shells"
cat > "$O/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/kmsg 0644 0 0 c 1 11
dir /bin 0755 0 0
file /bin/busybox $BB 0755 0 0
file /init $O/p2000-initramfs/init 0755 0 0
file /bin/hostapd $O/p2000-initramfs/hostapd 0755 0 0
file /bin/p2000-videotest $O/p2000-initramfs/p2000-videotest 0755 0 0
file /bin/p2000-mculisten $O/p2000-initramfs/p2000-mculisten 0755 0 0
dir /etc 0755 0 0
file /etc/passwd $O/p2000-initramfs/passwd 0644 0 0
file /etc/group $O/p2000-initramfs/group 0644 0 0
file /etc/shells $O/p2000-initramfs/shells 0644 0 0
dir /root 0700 0 0
dir /var 0755 0 0
dir /run 0755 0 0
dir /proc 0755 0 0
dir /sys 0755 0 0
dir /mnt 0755 0 0
dir /tmp 1777 0 0
LIST

make -s -C "$S" O="$O" ark1668_defconfig
C="$S/scripts/config --file $O/.config"
# Never touch storage, the display pipeline, audio, the watchdog or the Wi-Fi.
for s in MODULES MTD MTD_NAND MTD_NAND_ARKMICRO MTD_UBI UBIFS_FS MMC MMC_DW WATCHDOG ARK_WATCHDOG \
         ARK_DISPLAY ARK_TOOL PWM PWM_ARK BACKLIGHT_PWM MEDIA_SUPPORT SOUND SND \
         MAC80211 RTL8XXXU RTL8821CS RTL8192CU RTLWIFI USB_GADGET USB_G_NCM USB_CONFIGFS ARK_JPEG_DEC \
         ARK1668_ITU656 RN6752 ARK_CARBACK INPUT_TOUCHSCREEN TOUCHSCREEN_ARK1680 I2C_DESIGNWARE_PLATFORM \
         KEXEC FTRACE IRQSOFF_TRACER SCHED_TRACER DEVKMEM RTC_CLASS HS_SERIAL_ARKMICRO ATA IPV6 \
         NTFS_FS EXT4_FS OVERLAY_FS USB_UAS BLK_DEV_SR CHR_DEV_SG USB_USBNET USB_IPHETH SCSI_SCAN_ASYNC; do
  $C --disable "$s"
done
for s in ARM_APPENDED_DTB ARM_ATAG_DTB_COMPAT ARM_ATAG_DTB_COMPAT_CMDLINE_FROM_BOOTLOADER \
         FB FB_SIMPLE VT VT_CONSOLE FRAMEBUFFER_CONSOLE FONTS FONT_8x16 DEVMEM BLK_DEV_INITRD \
         DEVTMPFS TMPFS VFAT_FS MSDOS_FS FAT_FS NLS NLS_CODEPAGE_437 NLS_ISO8859_1 \
         SCSI BLK_DEV_SD USB USB_STORAGE USB_MUSB_HDRC USB_MUSB_ARKMICRO NOP_USB_XCEIV \
         MSDOS_PARTITION PRINTK_TIME DEBUG_FS PROC_FS SYSFS GPIO_ARKMICRO PINCTRL_ARKMICRO \
         SERIAL_ARKMICRO SERIAL_ARKMICRO_CONSOLE INITRAMFS_COMPRESSION_GZIP KERNEL_XZ \
         NET INET UNIX PACKET WIRELESS CFG80211 WLAN RTL8821CU UNIX98_PTYS FB_ARK1668LCD CONFIGFS_FS NETCONSOLE NETCONSOLE_DYNAMIC ARK_HX170DEC ARK_MEMALLOC; do
  $C --enable "$s"
done
$C --disable KERNEL_LZO
$C --set-str INITRAMFS_SOURCE "$O/initramfs.list"
$C --set-str CMDLINE "console=tty0 loglevel=8 clk_ignore_unused rdinit=/init"
$C --set-val LOG_BUF_SHIFT 18
make -s -C "$S" O="$O" olddefconfig
make -s -C "$S" O="$O" -j"$(nproc)" zImage ark1668_p2000_diag.dtb 2>&1 | grep -v 'warning: \|^ *|\|^ *\^\|In function\|note:' | tail -20 || true
cat "$O/arch/arm/boot/zImage" "$O/arch/arm/boot/dts/ark1668_p2000_diag.dtb" > /out/zImage-diag
cp "$O/.config" /out/config
cp "$O/arch/arm/boot/dts/ark1668_p2000_diag.dtb" /out/
cp "$O/System.map" /out/
cp "$O/p2000-initramfs/hostapd" /out/hostapd
cp "$O/p2000-initramfs/p2000-videotest" /out/p2000-videotest
cp "$O/p2000-initramfs/p2000-mculisten" /out/p2000-mculisten
dtc -q -I dtb -O dts /out/ark1668_p2000_diag.dtb > /out/ark1668_p2000_diag.decompiled.dts
sh /k419/verify.sh /out "$O" > /out/verify.txt 2>&1 || true
cat /out/verify.txt
