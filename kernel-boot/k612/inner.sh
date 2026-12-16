#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Runs inside the build container: /src the source volume, /k612 this directory
# and /k419 the 4.19 directory (both read-only; hostapd is built from the
# latter), /out the output directory.
set -eu
# fetch URL FILE SHA256: download once into /src, then always check the hash.
fetch() {
  i=0
  while [ ! -f "$2" ] && [ $i -lt 4 ]; do
    i=$((i + 1))
    if python3 -c "import urllib.request,sys; urllib.request.urlretrieve(sys.argv[1], sys.argv[2])" "$1" "$2.part"; then
      mv "$2.part" "$2"
    else
      echo "download attempt $i of $1 failed; retrying" >&2; sleep 5
    fi
  done
  echo "$3  $2" | sha256sum -c - >/dev/null || { echo "$2: hash mismatch" >&2; exit 1; }
}
T=/src/linux-$VERSION.tar.xz
fetch "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-$VERSION.tar.xz" "$T" "$SHA256"
# RTL8821C firmware for rtw88 (linux-firmware tag 20261019) and the wireless
# regulatory database (wireless-regdb 2026.09.03, hash from its sha256sums.asc).
# Fetched by build.sh into /out/dl; checked here.
FW=/out/dl/rtw8821c_fw-20261019.bin
RDB=/out/dl/wireless-regdb-2026.09.03.tar.xz
# RTL8761B Bluetooth firmware and config (same linux-firmware tag), for btrtl.
BTFW=/out/dl/rtl8761b_fw-20261019.bin
BTCFG=/out/dl/rtl8761b_config-20261019.bin
echo "4c50dac2714bad1a75944d1b770304fa3fbf84cd898942489c7eb2ef497ad53b  $BTFW" | sha256sum -c - >/dev/null || { echo "$BTFW: hash mismatch" >&2; exit 1; }
echo "6ddeb15f23588053e00cb08d25588bd7cf98d60fa93d9478efcef4ae8064a7ac  $BTCFG" | sha256sum -c - >/dev/null || { echo "$BTCFG: hash mismatch" >&2; exit 1; }
echo "2ef409bc418549fcf294061dd0cae1fc22fd9da79b60524950b25de18732f3f0  $FW" | sha256sum -c - >/dev/null || { echo "$FW: hash mismatch" >&2; exit 1; }
echo "b22e0901227b820cd1c280abe681a15b773a5103a5e10dc442e94ebb34cbf58d  $RDB" | sha256sum -c - >/dev/null || { echo "$RDB: hash mismatch" >&2; exit 1; }
rm -rf /tmp/regdb && mkdir -p /tmp/regdb && tar -C /tmp/regdb --strip-components=1 -xJf "$RDB"
# A pristine tree every build, then our additions.
S=/src/linux-$VERSION
rm -rf "$S" && tar -C /src -xJf "$T"
O=/src/out-spike
mkdir -p "$O"
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
# Reproducible: no build time, user or (random container) host name in the image.
export KBUILD_BUILD_TIMESTAMP="2026-11-19 00:00:00 UTC" KBUILD_BUILD_USER=p2000 KBUILD_BUILD_HOST=k612-spike KBUILD_BUILD_VERSION=1

# Minimal ARK1668 support: machine, timer, device tree (k612/src, k612/*.dts).
cp -r /k612/src/mach-arkmicro "$S/arch/arm/mach-arkmicro"
cp /k612/src/timer-arkmicro.c "$S/drivers/clocksource/timer-arkmicro.c"
sed -i '0,/^source "arch\/arm\/mach-/s//source "arch\/arm\/mach-arkmicro\/Kconfig"\n\n&/' "$S/arch/arm/Kconfig"
sed -i '0,/^machine-\$(CONFIG_/s//machine-$(CONFIG_ARCH_ARKMICRO)\t\t+= arkmicro\n&/' "$S/arch/arm/Makefile"
printf '\nconfig ARKMICRO_TIMER\n\tbool "ArkMicro ARK1668 timer" if COMPILE_TEST\n\tselect CLKSRC_MMIO\n\tselect TIMER_OF\n' > /tmp/timer.kconfig
sed -i '/^endmenu/e cat /tmp/timer.kconfig' "$S/drivers/clocksource/Kconfig"
echo 'obj-$(CONFIG_ARKMICRO_TIMER)		+= timer-arkmicro.o' >> "$S/drivers/clocksource/Makefile"
mkdir -p "$S/arch/arm/boot/dts/arkmicro"
cp /k612/ark1668-p2000-spike.dts /k612/ark1668-p2000-spike-i2cgpio2.dts "$S/arch/arm/boot/dts/arkmicro/"
echo 'dtb-$(CONFIG_ARCH_ARKMICRO) += ark1668-p2000-spike.dtb ark1668-p2000-spike-i2cgpio2.dtb' > "$S/arch/arm/boot/dts/arkmicro/Makefile"
echo 'subdir-y += arkmicro' >> "$S/arch/arm/boot/dts/Makefile"
# GPIO banks and the MUSB glue (host only).
cp /k612/src/gpio-arkmicro.c "$S/drivers/gpio/gpio-arkmicro.c"
# kins FILE MODE ANCHOR TEXT: insert TEXT before the first line equal to ANCHOR
# (MODE first) or before the last such line (MODE last); fail if it is missing.
kins() {
  python3 - "$@" <<'PY'
import sys
f, mode, anchor, text = sys.argv[1:5]
lines = open(f).read().split("\n")
idx = [i for i, l in enumerate(lines) if l == anchor]
if not idx:
    sys.exit("anchor %r not found in %s" % (anchor, f))
i = idx[0] if mode == "first" else idx[-1]
lines[i:i] = text.split("\n")
open(f, "w").write("\n".join(lines))
PY
}
kins "$S/drivers/gpio/Kconfig" last "endif" "$(printf 'config GPIO_ARKMICRO\n\tbool "ArkMicro ARK1668 GPIO"\n\tdepends on ARCH_ARKMICRO || COMPILE_TEST\n')"
echo 'obj-$(CONFIG_GPIO_ARKMICRO)		+= gpio-arkmicro.o' >> "$S/drivers/gpio/Makefile"
cp /k612/src/musb_ark.c "$S/drivers/usb/musb/musb_ark.c"
kins "$S/drivers/usb/musb/Kconfig" first "config USB_MUSB_SUNXI" "$(printf 'config USB_MUSB_ARKMICRO\n\ttristate "ArkMicro ARK1668 (host only)"\n\tdepends on ARCH_ARKMICRO || COMPILE_TEST\n\tdepends on NOP_USB_XCEIV\n')"
echo 'obj-$(CONFIG_USB_MUSB_ARKMICRO)		+= musb_ark.o' >> "$S/drivers/usb/musb/Makefile"
# Mentor's Inventra DMA engine (what the P305 project's 4.19 build used) is offered only
# to a fixed list of glues; add ours.
sed -i 's/^\tdepends on USB_MUSB_OMAP2PLUS || USB_MUSB_MEDIATEK || USB_MUSB_JZ4740 || USB_MUSB_POLARFIRE_SOC$/& || USB_MUSB_ARKMICRO/' "$S/drivers/usb/musb/Kconfig"
grep -q 'USB_MUSB_POLARFIRE_SOC || USB_MUSB_ARKMICRO$' "$S/drivers/usb/musb/Kconfig" || { echo "USB_INVENTRA_DMA hook failed" >&2; exit 1; }
# The vehicle MCU link: mainline amba-pl011 with a receive-only option.
(cd "$S" && git apply /k612/patches/0002-amba-pl011-p2000-rx-only.patch) || { echo "0002 does not apply" >&2; exit 1; }
# Mainline Hantro G1 (V4L2 stateless) with an ARK1668 variant, as a module.
(cd "$S" && git apply /k612/patches/0003-media-hantro-ark1668-g1-h264.patch) || { echo "0003 does not apply" >&2; exit 1; }
# The Bluetooth UART: mainline imx.c with an ARK1668 variant (selectable for
# ARCH_ARKMICRO), and the RTL8761BTV match in hci_h5 (module only).
(cd "$S" && git apply /k612/patches/0004-serial-imx-ark1668-uart.patch) || { echo "0004 does not apply" >&2; exit 1; }
# imx.c ARK1668: receive trigger and receive DMA chosen by module parameters
# (default: interrupt, trigger 1); research/bt-uart-rx-loss.md section 8.
(cd "$S" && git apply /k612/patches/0012-serial-imx-ark1668-rx-dma-and-rx-trigger.patch) || { echo "0012 does not apply" >&2; exit 1; }
(cd "$S" && git apply /k612/patches/0005-bluetooth-hci_h5-rtl8761btv.patch) || { echo "0005 does not apply" >&2; exit 1; }
# hci_h5: rate-limited receive error messages, counted in hdev->stat.err_rx
# (research/bt-uart-rx-loss.md: each message costs received bytes here).
(cd "$S" && git apply /k612/patches/0011-bluetooth-hci_h5-ratelimit-and-count-rx-errors.patch) || { echo "0011 does not apply" >&2; exit 1; }
# MUSB host transfers as the vendor's 4.19 core does them (one packet per TX
# DMA, TXCSR bits kept on the PIO path, PIO fallback and clamping for RX DMA;
# four DMA channels of at most 1 KiB): see research/musb-storage-hang.md.
(cd "$S" && git apply /k612/patches/0006-usb-musb-host-ark1668-vendor-tx-rx.patch) || { echo "0006 does not apply" >&2; exit 1; }
(cd "$S" && git apply /k612/patches/0007-usb-musb-musbhsdma-ark1668-channels.patch) || { echo "0007 does not apply" >&2; exit 1; }
# Test builds only: log the external port's host endpoint use (wired CarPlay debug).
(cd "$S" && git apply /k612/patches/0014-usb-musb-host-ark1668-wired-debug-trace.patch) || { echo "0014 does not apply" >&2; exit 1; }
(cd "$S" && git apply /k612/patches/0015-usb-musb-host-ark1668-schedule-on-large-fifos.patch) || { echo "0015 does not apply" >&2; exit 1; }
# rtw88 USB: keep the receive URB when its next buffer cannot be allocated.
(cd "$S" && git apply /k612/patches/0008-wifi-rtw88-usb-keep-rx-urb-on-alloc-failure.patch) || { echo "0008 does not apply" >&2; exit 1; }
# rtw88 USB: copy each received frame into an skb of its own size and reuse
# the receive buffers (upstream 6.14 backport, on top of 0008), so that socket
# accounting no longer charges ~64 KiB per frame (research/rtw88-rx-truesize.md).
(cd "$S" && git apply /k612/patches/0013-wifi-rtw88-usb-copy-rx-frames-and-reuse-rx-buffers.patch) || { echo "0013 does not apply" >&2; exit 1; }
# Audio: the DMA controller is mainline dw_dmac with an ARK1668 variant (5-bit
# request fields, cyclic transfers); the I2S/DAC/ADC drivers are the P305 project's 4.19
# files ported to 6.12 (k612/src/sound-arkmicro). research/audio-port.md.
(cd "$S" && git apply /k612/patches/0009-dmaengine-dw-ark1668-variant-and-cyclic.patch) || { echo "0009 does not apply" >&2; exit 1; }
mkdir -p "$S/sound/soc/arkmicro" && cp /k612/src/sound-arkmicro/* "$S/sound/soc/arkmicro/"
kins "$S/sound/soc/Kconfig" first 'source "sound/soc/atmel/Kconfig"' 'source "sound/soc/arkmicro/Kconfig"'
echo 'obj-$(CONFIG_SND_SOC) += arkmicro/' >> "$S/sound/soc/Makefile"
grep -q 'arkmicro,ark1668-dma' "$S/drivers/dma/dw/platform.c" && grep -q 'sound/soc/arkmicro/Kconfig' "$S/sound/soc/Kconfig" ||
  { echo "hooking the audio drivers into the tree failed" >&2; exit 1; }
# ARK LCD controller driver: ArkMicro's 4.19 files at the pinned commit (read
# from Git objects in the k419 source volume, so that tree's working state
# does not matter), our 4.19 P2000 patches 0002-0004, then the 6.12 port.
P305_COMMIT=fee2b89efd2ad51269e32789dc004aad5cfc3eca
LD=linux/drivers/video/fbdev/arkmicro
rm -rf /tmp/lcd && mkdir -p "/tmp/lcd/$LD"
for f in ark1668_lcdfb.c ark1668_lcdc_funcs.c ark1668_lcdc.h ark_lcdc_common.h; do
  git -c safe.directory='*' -C /src419/repo show "$P305_COMMIT:$LD/$f" > "/tmp/lcd/$LD/$f"
done
git -c safe.directory='*' -C /src419/repo show "$P305_COMMIT:linux/include/linux/soc/arkmicro/ark1668_lcdc_regs.h" > "/tmp/lcd/$LD/ark1668_lcdc_regs.h"
# 0010: dmabuf import on the video layers (research/video-display-dmabuf.md).
for p in /k419/patches/0002-*.patch /k419/patches/0003-*.patch /k419/patches/0004-*.patch /k612/patches/0001-*.patch \
         /k612/patches/0010-*.patch; do
  (cd /tmp/lcd && git apply "$p") || { echo "LCD driver: $p does not apply" >&2; exit 1; }
done
mkdir -p "$S/drivers/video/fbdev/arkmicro" && cp /tmp/lcd/$LD/*.[ch] "$S/drivers/video/fbdev/arkmicro/"
printf 'config FB_ARK1668LCD\n\tbool "ARK1668 LCD controller framebuffer (P2000 6.12 port)"\n\tdepends on FB && (ARCH_ARKMICRO || COMPILE_TEST)\n\tselect FB_IOMEM_HELPERS\n\tselect FB_MODE_HELPERS\n\tselect VIDEOMODE_HELPERS\n\tselect DMA_SHARED_BUFFER\n' > "$S/drivers/video/fbdev/arkmicro/Kconfig"
echo 'obj-$(CONFIG_FB_ARK1668LCD) += ark1668_lcdfb.o ark1668_lcdc_funcs.o' > "$S/drivers/video/fbdev/arkmicro/Makefile"
kins "$S/drivers/video/fbdev/Kconfig" first 'source "drivers/video/fbdev/omap/Kconfig"' 'source "drivers/video/fbdev/arkmicro/Kconfig"'
echo 'obj-y += arkmicro/' >> "$S/drivers/video/fbdev/Makefile"
grep -q 'fbdev/arkmicro/Kconfig' "$S/drivers/video/fbdev/Kconfig" &&
grep -q 'mach-arkmicro/Kconfig' "$S/arch/arm/Kconfig" && grep -q 'CONFIG_ARCH_ARKMICRO' "$S/arch/arm/Makefile" &&
  grep -q '^config ARKMICRO_TIMER' "$S/drivers/clocksource/Kconfig" && grep -q '^config GPIO_ARKMICRO' "$S/drivers/gpio/Kconfig" &&
  grep -q '^config USB_MUSB_ARKMICRO' "$S/drivers/usb/musb/Kconfig" || { echo "hooking the ARK support into the tree failed" >&2; exit 1; }

# Initramfs: the same static BusyBox (Debian bookworm armel) and static hostapd
# as the 4.19 image, the Wi-Fi firmware and the regulatory database.
BB=$(ls /opt/busybox-armel/bin/busybox)
mkdir -p "$O/p2000-initramfs"
sh /k419/hostapd/build.sh "$O/p2000-initramfs/hostapd"
arm-linux-gnueabihf-gcc -static -O2 -Wall -Wextra -Werror -o "$O/p2000-initramfs/p2000-mculisten" /k419/tools/mculisten.c
arm-linux-gnueabihf-strip "$O/p2000-initramfs/p2000-mculisten"
# host test of the car-signal JSON lines (reverse, steering, radar) on a pty
gcc -O2 -Wall -Wextra -Werror -o /tmp/p2000-mculisten-host /k419/tools/mculisten.c
python3 -I /k612/tools/p2000-mculisten-test.py /tmp/p2000-mculisten-host > /tmp/mculisten-test.txt 2>&1 ||
  { cat /tmp/mculisten-test.txt >&2; echo "p2000-mculisten host test failed" >&2; exit 1; }
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$O/p2000-initramfs/passwd"
printf 'root:x:0:\n' > "$O/p2000-initramfs/group"
printf '/bin/sh\n' > "$O/p2000-initramfs/shells"
cat > "$O/initramfs.list" <<LIST
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
nod /dev/kmsg 0644 0 0 c 1 11
dir /bin 0755 0 0
file /bin/busybox $BB 0755 0 0
file /init /k612/initramfs/init 0755 0 0
file /bin/hostapd $O/p2000-initramfs/hostapd 0755 0 0
file /bin/p2000-mculisten $O/p2000-initramfs/p2000-mculisten 0755 0 0
file /bin/p2000-root /k612/initramfs/p2000-root 0755 0 0
file /bin/p2000-autostart /k612/initramfs/p2000-autostart 0755 0 0
dir /lib 0755 0 0
dir /lib/p2000 0755 0 0
file /lib/p2000/carplay-outer.sh /k612/rootfs/outer/carplay-outer.sh 0644 0 0
file /lib/p2000/carplay-config.sh /k612/rootfs/outer/carplay-config.sh 0644 0 0
dir /etc 0755 0 0
file /etc/passwd $O/p2000-initramfs/passwd 0644 0 0
file /etc/group $O/p2000-initramfs/group 0644 0 0
file /etc/shells $O/p2000-initramfs/shells 0644 0 0
dir /lib/firmware 0755 0 0
dir /lib/firmware/rtw88 0755 0 0
file /lib/firmware/rtw88/rtw8821c_fw.bin $FW 0644 0 0
dir /lib/firmware/rtl_bt 0755 0 0
file /lib/firmware/rtl_bt/rtl8761b_fw.bin $BTFW 0644 0 0
file /lib/firmware/rtl_bt/rtl8761b_config.bin $BTCFG 0644 0 0
file /lib/firmware/regulatory.db /tmp/regdb/regulatory.db 0644 0 0
file /lib/firmware/regulatory.db.p7s /tmp/regdb/regulatory.db.p7s 0644 0 0
dir /root 0700 0 0
dir /var 0755 0 0
dir /run 0755 0 0
dir /proc 0755 0 0
dir /sys 0755 0 0
dir /mnt 0755 0 0
dir /tmp 1777 0 0
LIST
# The first pass links this list; the second (after the modules are built,
# below) links it plus the module groups the autostart loads. perf/inner.sh
# starts again from this base list.
cp "$O/initramfs.list" "$O/initramfs-base.list"

make -s -C "$S" O="$O" allnoconfig
C="$S/scripts/config --file $O/.config"
for s in MMU ARCH_MULTI_V7 ARCH_ARKMICRO AEABI VFP VFPv3 NEON CACHE_L2X0 \
         ATAGS ARM_APPENDED_DTB ARM_ATAG_DTB_COMPAT ARM_ATAG_DTB_COMPAT_CMDLINE_FROM_BOOTLOADER \
         BLK_DEV_INITRD RD_GZIP INITRAMFS_COMPRESSION_GZIP DEVTMPFS DEVTMPFS_MOUNT TMPFS PROC_FS SYSFS \
         PRINTK PRINTK_TIME TTY VT VT_CONSOLE UNIX98_PTYS FB FB_SIMPLE FRAMEBUFFER_CONSOLE \
         FONT_SUPPORT FONTS FONT_8x16 FONT_8x8 BINFMT_ELF BINFMT_SCRIPT KERNEL_XZ CC_OPTIMIZE_FOR_SIZE \
         HZ_PERIODIC COMPAT_32BIT_TIME SYSVIPC INOTIFY_USER SERIAL_AMBA_PL011 BLK_DEV BLK_DEV_LOOP SQUASHFS SQUASHFS_XZ OVERLAY_FS MISC_FILESYSTEMS MULTIUSER DEVMEM DEBUG_FS \
         GPIOLIB GPIO_ARKMICRO USB_SUPPORT USB USB_MUSB_HDRC USB_MUSB_HOST USB_MUSB_ARKMICRO USB_INVENTRA_DMA \
         USB_PHY NOP_USB_XCEIV BLOCK SCSI BLK_DEV_SD USB_STORAGE MSDOS_PARTITION VFAT_FS FAT_FS \
         NLS NLS_CODEPAGE_437 NLS_ISO8859_1 \
         NET INET UNIX PACKET NETDEVICES WIRELESS WLAN CFG80211 MAC80211 WLAN_VENDOR_REALTEK RTW88 RTW88_8821CU \
         FW_LOADER MODULES MODULE_UNLOAD CONFIGFS_FS NETCONSOLE NETCONSOLE_DYNAMIC CMA DMA_CMA FB_ARK1668LCD HIGH_RES_TIMERS TUN USB_MON; do
  $C --enable "$s"
done
for s in ARCH_MULTI_V6 SMP SWAP WATCHDOG MTD MMC BLOCK_LEGACY_AUTOLOAD THUMB2_KERNEL \
         USB_GADGET SERIAL_AMBA_PL011_CONSOLE MUSB_PIO_ONLY NO_HZ_IDLE NO_HZ CFG80211_DEFAULT_PS FW_LOADER_USER_HELPER MODVERSIONS MODULE_SIG MODULE_FORCE_LOAD; do
  $C --disable "$s"
done
# scripts/config upper-cases option names unless told not to, so the
# mixed-case font options need --keep-case.
$C --keep-case --enable FONT_8x8 --enable FONT_8x16
# Media core built in; hantro and its helpers as modules, so that either it or
# the vendor-interface hx170dec module can bind the decoder. Without
# MEDIA_SUBDRV_AUTOSELECT, which would pull in I2C.
for s in MEDIA_SUPPORT MEDIA_PLATFORM_SUPPORT MEDIA_PLATFORM_DRIVERS V4L_MEM2MEM_DRIVERS; do $C --enable "$s"; done
$C --disable MEDIA_SUBDRV_AUTOSELECT
$C --module VIDEO_HANTRO
# Bluetooth (RTL8761B over serdev) and the MFi I2C bus. Only the cores that
# cannot be modules are built in (serdev, and I2C, which with =m would turn the
# media core into a module); every driver is a module loaded by hand. The
# crypto bits stay modular so that no algorithm self-tests run at boot.
$C --enable SERIAL_DEV_BUS
$C --enable SERIAL_DEV_CTRL_TTYPORT
$C --module SERIAL_IMX
$C --enable RFKILL
$C --module BT
$C --enable BT_BREDR
$C --enable BT_LE
$C --module BT_RFCOMM
$C --module BT_HCIUART
$C --enable BT_HCIUART_RTL
$C --disable BT_HCIUART_H4
$C --module CRYPTO_USER_API_HASH
$C --module CRYPTO_USER_API_SKCIPHER
# What bluetoothd's AF_ALG use (cmac(aes), ecb(aes), SMP) needs; modules too,
# copied to modules/bt below.
$C --module CRYPTO_CMAC
$C --module CRYPTO_ECB
$C --module CRYPTO_AES
$C --module CRYPTO_ECDH
# Wireless CarPlay networking (research/livi-services-build.md): the listener
# is an IPv6 dual-stack socket and the phone reaches the AP on its fe80::
# address, mDNS uses 224.0.0.251 and ff02::fb. IPv6 built in (it has no useful
# module form here and wlan0 needs link-local, ND and MLD from boot); nothing
# beyond the core: no tunnels, MIP6, IPsec, SIT or netfilter.
$C --enable IP_MULTICAST
$C --enable IPV6
for s in IPV6_MULTIPLE_TABLES IPV6_ROUTER_PREF IPV6_OPTIMISTIC_DAD IPV6_MIP6 IPV6_SIT IPV6_TUNNEL IPV6_GRE IPV6_SUBTREES IPV6_MROUTE IPV6_SEG6_LWTUNNEL IPV6_ILA IPV6_FOU INET6_AH INET6_ESP INET6_IPCOMP INET6_TUNNEL NETFILTER XFRM IP_MROUTE; do
  $C --disable "$s"
done
$C --enable I2C
$C --module I2C_CHARDEV
$C --module I2C_DESIGNWARE_CORE
$C --module I2C_DESIGNWARE_PLATFORM
# Audio: every driver a module (modules/audio, modules/audio-bus). Built in
# only what cannot be a module: the dmaengine core (DMA_ENGINE and DMA_OF are
# bool, selected through DMADEVICES); its size is in research/audio-port.md.
$C --enable DMADEVICES
$C --module DW_DMAC
$C --module SOUND
$C --module SND
$C --module SND_SOC
$C --module SND_SIMPLE_CARD
$C --module SND_SOC_ARK1668_I2S
$C --module SND_SOC_ARK1668_DAC
$C --module SND_SOC_ARK1668_ADC
$C --module I2C_GPIO
$C --set-str INITRAMFS_SOURCE "$O/initramfs.list"
$C --set-str CMDLINE "console=tty0 loglevel=8 rdinit=/init"
$C --set-val PANIC_TIMEOUT 0
# Make a silent death visible (research/bt-uart-rx-loss.md section 4):
# - the soft lockup detector reports (and, as with oops=panic, panics on) a
#   CPU that runs no task for 20 s; its timer still fires during an
#   interrupt storm or an interrupts-mostly-off livelock, and the panic text
#   stays on fbcon (PANIC_TIMEOUT 0). softlockup_panic=0 on the command line
#   turns the panic off.
# - ramoops (pstore in RAM) with a console record, inert unless kboot's
#   command line names a region outside mem=180M (ramoops.mem_address=,
#   ramoops.mem_size=, ramoops.console_size=); uncompressed so that the
#   stock kernel can read the text back through /dev/mem.
$C --enable DEBUG_KERNEL
$C --enable SOFTLOCKUP_DETECTOR
$C --enable BOOTPARAM_SOFTLOCKUP_PANIC
$C --enable PSTORE
$C --enable PSTORE_RAM
$C --enable PSTORE_CONSOLE
$C --disable PSTORE_COMPRESS
$C --set-val LOG_BUF_SHIFT 17
# Only the decoder's pool from the device tree: the default 16 MiB global CMA
# area would take more memory away from atomic kernel allocations.
$C --set-val CMA_SIZE_MBYTES 0
# The stick root (p2000-root.sqsh) is read through a RAM overlay on a 174 MiB
# unit: under memory pressure its file pages are evicted and refaulted, and
# every refault decompresses a whole squashfs block. xz made that ~18 % of a
# Siri capture (research/squashfs-refault-cpu.md); LZ4 and zstd decompress
# several times faster. XZ and ZLIB stay so that existing images still mount.
# FILE_CACHE, DECOMP_SINGLE (one CPU) and the 3-entry fragment cache stay as
# they are: readahead already decompresses straight into the page cache.
$C --enable SQUASHFS_LZ4
$C --enable SQUASHFS_ZSTD
make -s -C "$S" O="$O" olddefconfig
for s in SQUASHFS_LZ4 SQUASHFS_ZSTD SQUASHFS_XZ SQUASHFS_ZLIB; do
  grep -q "^CONFIG_$s=y" "$O/.config" || { echo "CONFIG_$s did not take" >&2; exit 1; }
done
filt() { grep -v 'warning: \|^ *|\|^ *\^\|In function\|note:' | tail -20 || true; }
# The new audio code (and the DMA files patch 0009 touches) compiled with W=1
# first; verify.sh requires this log to hold no warning. The main build below
# then rebuilds these objects with the normal flags.
make -s -C "$S" O="$O" -j"$(nproc)" W=1 sound/soc/arkmicro/ drivers/dma/dw/core.o drivers/dma/dw/dw.o \
  drivers/dma/dw/of.o drivers/dma/dw/platform.o > /out/w1-audio.log 2>&1 || { cat /out/w1-audio.log >&2; exit 1; }
# The same for imx.c with patches 0004 and 0012 (verify.sh: no warning).
make -s -C "$S" O="$O" -j"$(nproc)" W=1 drivers/tty/serial/imx.o > /out/w1-imx.log 2>&1 || { cat /out/w1-imx.log >&2; exit 1; }
# The same for rtw88's usb.c with patches 0008 and 0013 (verify.sh: no warning).
make -s -C "$S" O="$O" -j"$(nproc)" W=1 drivers/net/wireless/realtek/rtw88/usb.o > /out/w1-rtw88-usb.log 2>&1 || { cat /out/w1-rtw88-usb.log >&2; exit 1; }
make -s -C "$S" O="$O" -j"$(nproc)" zImage arkmicro/ark1668-p2000-spike.dtb arkmicro/ark1668-p2000-spike-i2cgpio2.dtb modules 2>&1 | filt
# A trivial out-of-tree module: proves drivers can be built later against this
# exact kernel and loaded over SSH without another jump (verify.sh checks it).
mkdir -p "$O/hello" && printf '#include <linux/module.h>\nstatic int __init h(void) { pr_info("p2000 6.12 module test loaded\\n"); return 0; }\nstatic void __exit x(void) { }\nmodule_init(h);\nmodule_exit(x);\nMODULE_LICENSE("GPL");\n' > "$O/hello/p2000_hello.c"
printf 'obj-m := p2000_hello.o\n' > "$O/hello/Makefile"
make -s -C "$S" O="$O" M="$O/hello" modules 2>&1 | filt
cp "$O/hello/p2000_hello.ko" /out/p2000_hello.ko
# The hx170 decoder and its contiguous allocator for the stock libmfc.so, as
# modules (k612/modules): loaded over SSH as separate approved steps, never at
# boot. Built with W=1 and warnings as errors.
rm -rf "$O/p2000mod" && mkdir -p "$O/p2000mod" /out/modules && rm -f /out/modules/*.ko
cp /k612/modules/hx170dec.c /k612/modules/memalloc.c "$O/p2000mod/"
printf 'obj-m := hx170dec.o memalloc.o\nccflags-y := -Werror\n' > "$O/p2000mod/Makefile"
make -s -C "$S" O="$O" M="$O/p2000mod" W=1 modules
cp "$O/p2000mod/hx170dec.ko" "$O/p2000mod/memalloc.ko" /out/modules/
# The tick latency probe (research/bt-uart-rx-loss.md section 8.3), a group
# of its own, loaded by hand only. W=1, warnings as errors.
rm -rf "$O/p2000lat" /out/modules/latency && mkdir -p "$O/p2000lat" /out/modules/latency
cp /k612/modules/p2000_latency.c "$O/p2000lat/"
printf 'obj-m := p2000_latency.o\nccflags-y := -Werror\n' > "$O/p2000lat/Makefile"
make -s -C "$S" O="$O" M="$O/p2000lat" W=1 modules
cp "$O/p2000lat/p2000_latency.ko" /out/modules/latency/
echo p2000_latency.ko > /out/modules/latency/load-order.txt
# The in-tree media modules (mainline hantro and what it needs), with the
# order to insmod them in.
rm -rf /out/modules/media && mkdir -p /out/modules/media
: > /out/modules/media/load-order.txt
for m in common/videobuf2/videobuf2-common common/videobuf2/videobuf2-v4l2 common/videobuf2/videobuf2-memops \
         common/videobuf2/videobuf2-dma-contig common/videobuf2/videobuf2-vmalloc v4l2-core/v4l2-mem2mem \
         v4l2-core/v4l2-h264 v4l2-core/v4l2-vp9 v4l2-core/v4l2-jpeg platform/verisilicon/hantro-vpu; do
  cp "$O/drivers/media/$m.ko" /out/modules/media/ || { echo "media module $m was not built" >&2; exit 1; }
  echo "${m##*/}.ko" >> /out/modules/media/load-order.txt
done
# The Bluetooth and MFi modules, in two groups so that they can be loaded
# separately, each with its insmod order (dependencies first).
rm -rf /out/modules/bt /out/modules/i2c && mkdir -p /out/modules/bt /out/modules/i2c
: > /out/modules/bt/load-order.txt
for m in tty/serial/serial_mctrl_gpio tty/serial/imx ../lib/crc16 ../crypto/ecc ../crypto/ecdh_generic ../crypto/drbg \
         ../crypto/af_alg ../crypto/algif_hash ../crypto/algif_skcipher \
         ../net/bluetooth/bluetooth bluetooth/btrtl bluetooth/hci_uart ../net/bluetooth/rfcomm/rfcomm; do
  case "$m" in ../*) p="$O/${m#../}.ko" ;; *) p="$O/drivers/$m.ko" ;; esac
  cp "$p" /out/modules/bt/ || { echo "bt module $m was not built" >&2; exit 1; }
  echo "${m##*/}.ko" >> /out/modules/bt/load-order.txt
done
: > /out/modules/i2c/load-order.txt
for m in i2c/busses/i2c-designware-core i2c/busses/i2c-designware-platform i2c/i2c-dev; do
  cp "$O/drivers/$m.ko" /out/modules/i2c/ || { echo "i2c module $m was not built" >&2; exit 1; }
  echo "${m##*/}.ko" >> /out/modules/i2c/load-order.txt
done
# Audio (research/audio-port.md): the card in one group, in insmod order
# (verify.sh checks that every module's dependencies come before it); the
# opt-in BD37033 bus driver in another (it needs the i2c group's i2c-dev for
# /dev/i2c-2, and the zImage-spike-i2cgpio2 device tree to have a bus).
rm -rf /out/modules/audio /out/modules/audio-bus && mkdir -p /out/modules/audio /out/modules/audio-bus
: > /out/modules/audio/load-order.txt
for m in drivers/dma/dw/dw_dmac_core drivers/dma/dw/dw_dmac sound/soundcore sound/core/snd sound/core/snd-timer \
         sound/core/snd-pcm sound/core/snd-pcm-dmaengine sound/soc/snd-soc-core \
         sound/soc/generic/snd-soc-simple-card-utils sound/soc/generic/snd-soc-simple-card \
         sound/soc/arkmicro/snd-soc-ark1668-sddac sound/soc/arkmicro/snd-soc-ark1668-sdadc sound/soc/arkmicro/snd-soc-ark1668-i2s; do
  cp "$O/$m.ko" /out/modules/audio/ || { echo "audio module $m was not built" >&2; exit 1; }
  echo "${m##*/}.ko" >> /out/modules/audio/load-order.txt
done
: > /out/modules/audio-bus/load-order.txt
for m in drivers/i2c/algos/i2c-algo-bit drivers/i2c/busses/i2c-gpio; do
  cp "$O/$m.ko" /out/modules/audio-bus/ || { echo "audio-bus module $m was not built" >&2; exit 1; }
  echo "${m##*/}.ko" >> /out/modules/audio-bus/load-order.txt
done
# Second pass: the module groups p2000-autostart loads (bt, i2c, audio, media)
# go into the initramfs of THIS kernel, so a boot needs no upload and can never
# pick up another build's modules (the perf variant has the same vermagic but
# other struct layouts). Only usr/ and the link steps run again; the modules
# themselves are not rebuilt (verify.sh checks the embedded copies byte for
# byte against modules/ and that the linked image holds this initramfs).
{ cat "$O/initramfs-base.list"; sh /k612/initramfs/modlist.sh /out/modules "$O/p2000-initramfs/modsums"; } > "$O/initramfs.list"
make -s -C "$S" O="$O" -j"$(nproc)" zImage > /tmp/pass2.log 2>&1 || { tail -n 30 /tmp/pass2.log >&2; echo "second pass (modules into the initramfs) failed" >&2; exit 1; }
# bd37033ctl: static armhf for the unit, and a host build that verify.sh runs
# in dry-run mode to check the bytes each command prints.
mkdir -p /out/tools
arm-linux-gnueabihf-gcc -static -O2 -Wall -Wextra -Werror -o /out/tools/bd37033ctl /k612/tools/bd37033ctl.c
arm-linux-gnueabihf-strip /out/tools/bd37033ctl
gcc -O2 -Wall -Wextra -Werror -o "$O/bd37033ctl-host" /k612/tools/bd37033ctl.c
# h264sl-test (V4L2 stateless H.264 test; --show plays on a video layer through
# ARKFB_SET_FB_DMABUF): static armhf for the unit, and a host build whose
# --print-ioctls verify.sh compares with the numbers the driver header gives.
arm-linux-gnueabihf-gcc -static -O2 -Wall -Wextra -Werror -o /out/tools/h264sl-test /k612/tools/h264sl-test.c
arm-linux-gnueabihf-strip /out/tools/h264sl-test
gcc -O2 -Wall -Wextra -Werror -o "$O/h264sl-test-host" /k612/tools/h264sl-test.c
rm -rf /tmp/arkhdr && mkdir -p /tmp/arkhdr/linux
printf '#include <linux/types.h>\ntypedef __u8 u8;\n' > /tmp/arkhdr/linux/workqueue.h
: > /tmp/arkhdr/linux/pwm.h
printf '#include <stdio.h>\n#include <sys/ioctl.h>\n#include "ark_lcdc_common.h"\nint main(void) { printf("ARKFB_SET_FB_DMABUF %%#lx\\nARKFB_GET_FB_DMABUF %%#lx\\nsizeof %%zu\\n", (unsigned long)ARKFB_SET_FB_DMABUF, (unsigned long)ARKFB_GET_FB_DMABUF, sizeof(struct ark_fb_dmabuf)); return 0; }\n' > /tmp/arkhdr/n.c
# (ioctl numbers encode only 'O', the number, direction and struct size, which
# is the same on the host: six 32-bit fields.)
gcc -Wall -Werror -I/tmp/arkhdr -I"$S/drivers/video/fbdev/arkmicro" -o /tmp/arkhdr/n /tmp/arkhdr/n.c
/tmp/arkhdr/n > "$O/ark-ioctls-kernel.txt"
cat "$O/arch/arm/boot/zImage" "$O/arch/arm/boot/dts/arkmicro/ark1668-p2000-spike.dtb" > /out/zImage-spike
cat "$O/arch/arm/boot/zImage" "$O/arch/arm/boot/dts/arkmicro/ark1668-p2000-spike-i2cgpio2.dtb" > /out/zImage-spike-i2cgpio2
cp "$O/.config" /out/config
cp "$O/arch/arm/boot/dts/arkmicro/ark1668-p2000-spike.dtb" "$O/arch/arm/boot/dts/arkmicro/ark1668-p2000-spike-i2cgpio2.dtb" /out/
cp "$O/System.map" /out/
dtc -q -I dtb -O dts /out/ark1668-p2000-spike.dtb > /out/ark1668-p2000-spike.decompiled.dts
dtc -q -I dtb -O dts /out/ark1668-p2000-spike-i2cgpio2.dtb > /out/ark1668-p2000-spike-i2cgpio2.decompiled.dts
sh /k612/verify.sh /out "$O" > /out/verify.txt 2>&1 || true
cat /out/verify.txt
