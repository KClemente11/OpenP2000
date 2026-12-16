#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Runs inside the build container for install/build.sh: /orig the spike's
# source volume (read-only), /src our scratch volume, /k612 kernel-boot/k612
# and /wt the worktree (both read-only), /spike kernel-boot/build/k612
# (read-only), /out kernel-boot/build/k612/install. $BASE is the spike image hash.
# VARIANT=install (default, unchanged): zImage-install[-mcutx] into /out, built
# in /src/out-spike. VARIANT=nand: zImage-install-nand[-mcutx] into /out/nand,
# built in /src/out-nand (research/install-nand-kernel.md): install/nand.fragment
# on top of the install configuration, the read-only NAND driver built in, the
# NAND-root init and autostart, modules for the root image.
set -eu
die() { echo "install/inner.sh: $*" >&2; exit 1; }
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
# As inner.sh: no build time, user or container host name in the image.
export KBUILD_BUILD_TIMESTAMP="2026-11-19 00:00:00 UTC" KBUILD_BUILD_USER=p2000 KBUILD_BUILD_HOST=k612-spike KBUILD_BUILD_VERSION=1
S=/src/linux-6.12.118 O=/src/out-spike
VARIANT=${VARIANT:-install}
case "$VARIANT" in
  install) OUTD=/out LV=-install IMG=zImage-install DTS=ark1668-p2000-install MODIMG=p2000-modules.sqsh ;;
  nand) OUTD=/out/nand O=/src/out-nand LV=-install-nand IMG=zImage-install-nand DTS=ark1668-p2000-install-nand MODIMG=p2000-modules-nand.sqsh ;;
  *) echo "install/inner.sh: VARIANT is install or nand" >&2; exit 1 ;;
esac
D=arch/arm/boot/dts/arkmicro
LIMIT=4063232	# 0x3E0000: the 4 MiB kernel partition less 128 KiB (U-Boot's updater checks nothing)
GROUPS="bt i2c audio media"
# The Bluetooth firmware (linux-firmware 20261019, pinned): in the modules image
# (firmware/rtl_bt/) and, when install/nand-builtin.fragment builds it in, in the
# NAND kernel itself (EXTRA_FIRMWARE, below).
BTFW=/spike/dl/rtl8761b_fw-20261019.bin BTCFG=/spike/dl/rtl8761b_config-20261019.bin
echo "4c50dac2714bad1a75944d1b770304fa3fbf84cd898942489c7eb2ef497ad53b  $BTFW" | sha256sum -c - >/dev/null || die "$BTFW: hash mismatch"
echo "6ddeb15f23588053e00cb08d25588bd7cf98d60fa93d9478efcef4ae8064a7ac  $BTCFG" | sha256sum -c - >/dev/null || die "$BTCFG: hash mismatch"
MCU_TX=${MCU_TX:-0}
case "$MCU_TX" in 0 | 1) ;; *) die "MCU_TX is 0 or 1" ;; esac
got=$(cat /orig/out-spike/arch/arm/boot/zImage "/orig/out-spike/$D/ark1668-p2000-spike.dtb" | sha256sum | cut -c1-64)
[ "$got" = "$BASE" ] || die "the spike source volume holds image $got, not $BASE"
# One build at a time in the scratch volume (two at once would mix their trees).
mkdir /src/.install-build.lock 2>/dev/null || die "another install build is using the scratch volume (remove /src/.install-build.lock in p2000-k612-install-scratch if none is)"
trap 'rmdir /src/.install-build.lock' EXIT
if [ "$(cat /src/.copied 2>/dev/null)" != "$BASE" ]; then
  echo "copying the spike tree ($BASE) into the scratch volume"
  rm -rf "$S" /src/out-spike /src/.copied /src/.copied-nand
  cp -a /orig/linux-6.12.118 /orig/out-spike /src/
  echo "$BASE" > /src/.copied
fi
# The NAND variant's own build tree, started from the spike's (incremental after that).
if [ "$VARIANT" = nand ] && [ "$(cat /src/.copied-nand 2>/dev/null)" != "$BASE" ]; then
  echo "copying the spike build tree into /src/out-nand"
  rm -rf "$O" && cp -a /orig/out-spike "$O" && echo "$BASE" > /src/.copied-nand
fi
mkdir -p $OUTD
rm -rf $OUTD/modules $OUTD/fragment-merge.log $OUTD/config.fragment.applied $OUTD/$IMG-mcutx $OUTD/$IMG-mcutx.oversize

# ---- install-only sources in the scratch tree --------------------------------------
# The cold-boot fixups (research/cold-boot-contract.md section 5.2): built in,
# a postcore initcall that does nothing without its device-tree node.
cp /k612/src/ark1668-coldboot.c "$S/arch/arm/mach-arkmicro/coldboot.c"
grep -q 'coldboot\.o' "$S/arch/arm/mach-arkmicro/Makefile" ||
  echo 'obj-$(CONFIG_ARCH_ARKMICRO) += coldboot.o' >> "$S/arch/arm/mach-arkmicro/Makefile"
# The MCU link's transmit gate (research/mcu-ready-and-restart.md section 8):
# patches/install-mcu-tx-gate.patch on top of the spike's patch 0002, in every
# install build (one zImage per variant; the device tree decides whether a port
# has a gate: only the mcutx trees have p2000,tx-gate). Applied once: the
# scratch tree is copied again only when the spike image changes.
grep -q 'p2000,tx-gate' "$S/drivers/tty/serial/amba-pl011.c" ||
  (cd "$S" && patch -s -p1 < /k612/patches/install-mcu-tx-gate.patch) || die "install-mcu-tx-gate.patch does not apply"
grep -q 'p2000,tx-gate' "$S/drivers/tty/serial/amba-pl011.c" || die "tx gate missing"
# The install device trees (the second includes the first, which includes the spike's).
cp /k612/ark1668-p2000-spike.dts /k612/ark1668-p2000-install.dts /k612/install/ark1668-p2000-install-mcutx.dts "$S/$D/"
# The OpenP2000 boot splash the install device tree includes with /incbin/
# (branding/splash.oms, research/boot-branding.md). Small: the device tree sits at
# the end of the zImage, and the stick hygiene and make-stick.sh look for the
# root properties in its last 64 KiB.
SPLASH=/k612/branding/splash.oms
[ -f "$SPLASH" ] && [ "$(head -c 4 "$SPLASH")" = OMS1 ] || die "$SPLASH missing or not OMS1 (branding/make-brand.py render)"
[ "$(wc -c < "$SPLASH")" -le 32768 ] || die "$SPLASH is over 32 KiB"
cp "$SPLASH" "$S/$D/openp2000-splash.oms"
grep -q 'ark1668-p2000-install\.dtb' "$S/$D/Makefile" ||
  echo 'dtb-$(CONFIG_ARCH_ARKMICRO) += ark1668-p2000-install.dtb ark1668-p2000-install-mcutx.dtb' >> "$S/$D/Makefile"
if [ "$VARIANT" = nand ]; then
  # The read-only NAND controller driver, built in (the file proven as a module
  # on the unit, unchanged) and its device tree node; the NAND device trees.
  # A symbol of its own that needs MTD_RAW_NAND: invisible, and so absent from
  # the configuration, in every build without MTD (spike, perf, install).
  cp /k612/nand/ark_nand_ro.c "$S/drivers/mtd/nand/raw/ark_nand_ro.c"
  grep -q 'MTD_NAND_ARK_RO' "$S/drivers/mtd/nand/raw/Kconfig" || printf '%s\n' '' \
    'config MTD_NAND_ARK_RO' \
    '	tristate "ArkMicro ARK1668 NAND controller, read-only (P2000)"' \
    '	depends on MTD_RAW_NAND && OF && HAS_IOMEM' \
    '	help' \
    '	  Driver for the ARK1668 NAND controller of the P2000 head unit' \
    '	  (kernel-boot/k612/nand): read-only everywhere except the p2000-state' \
    '	  partition (research/persistent-state.md).' >> "$S/drivers/mtd/nand/raw/Kconfig"
  sed -i 's/^\t  unit (kernel-boot\/k612\/nand)\. It cannot program, erase or mark bad\.$/\t  unit (kernel-boot\/k612\/nand): read-only except the p2000-state partition./' "$S/drivers/mtd/nand/raw/Kconfig"
  grep -q 'ark_nand_ro\.o' "$S/drivers/mtd/nand/raw/Makefile" ||
    printf '%s\n' 'obj-$(CONFIG_MTD_NAND_ARK_RO)		+= ark_nand_ro.o' 'CFLAGS_ark_nand_ro.o := -Werror' >> "$S/drivers/mtd/nand/raw/Makefile"
  cp /k612/nand/ark-nand-ro.dtsi /k612/install/ark1668-p2000-install-nand.dts /k612/install/ark1668-p2000-install-nand-mcutx.dts "$S/$D/"
  grep -q 'ark1668-p2000-install-nand\.dtb' "$S/$D/Makefile" ||
    echo 'dtb-$(CONFIG_ARCH_ARKMICRO) += ark1668-p2000-install-nand.dtb ark1668-p2000-install-nand-mcutx.dtb' >> "$S/$D/Makefile"
fi

# ---- configuration ---------------------------------------------------------------
# The spike's exact .config, then the install changes, then config.fragment.
cp /orig/out-spike/.config "$O/.config"
cp /orig/out-spike/.config $OUTD/config-spike
C="$S/scripts/config --file $O/.config"
# A version of its own: modules of the spike or perf kernels (same 6.12.118,
# other configurations) are refused by this kernel's vermagic check, and its
# own by theirs.
$C --set-str LOCALVERSION "-install"
# Size (research/install-kernel-size.md). Each one is unused on this unit or
# moves code to the stick; none is on the start-up path.
# - The media core (V4L2, media controller) as modules: they join the media
#   group, which already holds hantro and its helpers and is loaded from the
#   stick. Only the LCD driver's dma-buf core stays built in.
$C --module MEDIA_SUPPORT
# - Initrd decompressors nothing uses: the built-in initramfs is gzip, and
#   U-Boot passes no initrd. (XZ, LZ4 and ZSTD stay: their libraries are
#   squashfs's.)
for s in RD_BZIP2 RD_LZMA RD_LZO; do $C --disable "$s"; done
# - Branch-conversion filters for other CPUs in the XZ decoder (squashfs xz).
for s in XZ_DEC_X86 XZ_DEC_POWERPC XZ_DEC_ARM64 XZ_DEC_SPARC XZ_DEC_RISCV; do $C --disable "$s"; done
# - Asynchronous I/O interfaces no program on the unit uses (BusyBox, BlueZ,
#   D-Bus, PipeWire, GStreamer, LIVI: epoll and threads).
$C --disable IO_URING
$C --disable AIO
# - Core dumps (nothing collects them on the unit; RLIMIT_CORE is 0).
$C --disable COREDUMP
# (SLUB_DEBUG and DEBUG_BUGVERBOSE stay: there is no console, and they are
# what a memory-corruption hunt or a BUG report on the screen would need.)
# - ethtool over netlink (the ioctl interface stays), socket diagnostics (ss).
$C --disable ETHTOOL_NETLINK
$C --disable INET_DIAG
# Most of the above have a prompt only with EXPERT; EXPERT itself changes no
# value (olddefconfig keeps every set one; config.diff lists the differences).
$C --enable EXPERT
make -s -C "$S" O="$O" olddefconfig
for s in RD_BZIP2 RD_LZMA RD_LZO XZ_DEC_X86 XZ_DEC_POWERPC XZ_DEC_ARM64 XZ_DEC_SPARC XZ_DEC_RISCV IO_URING AIO \
         COREDUMP ETHTOOL_NETLINK INET_DIAG; do
  ! grep -q "^CONFIG_$s=" "$O/.config" || die "CONFIG_$s is still set"
done
grep -q '^CONFIG_MEDIA_SUPPORT=m' "$O/.config" || die "MEDIA_SUPPORT did not become a module"
grep -q '^CONFIG_DMA_SHARED_BUFFER=y' "$O/.config" || die "the dma-buf core is no longer built in"

# config.fragment (another owner): Kconfig lines ("CONFIG_X=y", 'CONFIG_X="s"',
# "# CONFIG_X is not set") are merged with merge_config.sh; scripts/config
# arguments ("--enable X", "--set-str X 'a b'", ...) are applied as given. Every
# one must hold in the final configuration, or the build stops.
F=/k612/install/config.fragment
: > /tmp/frag.config; : > /tmp/frag.expect
if [ -f "$F" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(printf '%s' "$line" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    case "$line" in
      CONFIG_*=*) echo "$line" >> /tmp/frag.config; echo "$line" >> /tmp/frag.expect ;;
      "# CONFIG_"*" is not set") echo "$line" >> /tmp/frag.config; echo "$line" >> /tmp/frag.expect ;;
      --*)
        eval "set -- $line"
        $C "$@"
        case "$1" in
          --enable | -e) echo "CONFIG_$2=y" >> /tmp/frag.expect ;;
          --module | -m) echo "CONFIG_$2=m" >> /tmp/frag.expect ;;
          --disable | -d) echo "# CONFIG_$2 is not set" >> /tmp/frag.expect ;;
          --set-str) echo "CONFIG_$2=\"$3\"" >> /tmp/frag.expect ;;
          --set-val) echo "CONFIG_$2=$3" >> /tmp/frag.expect ;;
        esac ;;
      '' | '#'*) ;;
      *) die "config.fragment: cannot read: $line" ;;
    esac
  done < "$F"
  if [ -s /tmp/frag.config ]; then
    sh "$S/scripts/kconfig/merge_config.sh" -m -O "$O" "$O/.config" /tmp/frag.config > $OUTD/fragment-merge.log 2>&1 ||
      { cat $OUTD/fragment-merge.log >&2; die "merge_config.sh failed on config.fragment"; }
  fi
  make -s -C "$S" O="$O" olddefconfig
  while IFS= read -r line; do
    case "$line" in
      "# CONFIG_"*) n=${line#"# "}; n=${n%" is not set"}
        ! grep -q "^$n=" "$O/.config" || die "config.fragment: $n is still set ($(grep "^$n=" "$O/.config"))" ;;
      *) grep -qxF "$line" "$O/.config" || die "config.fragment: '$line' did not take (now: $(grep "^${line%%=*}=" "$O/.config" || echo 'not set'))" ;;
    esac
  done < /tmp/frag.expect
  cp "$F" $OUTD/config.fragment.applied
  cp /tmp/frag.expect $OUTD/config.fragment.expect
  echo "config.fragment applied: $(grep -c . /tmp/frag.expect) settings"
else
  rm -f $OUTD/config.fragment.expect
  echo "no config.fragment"
fi
# NAND variant: install/nand.fragment, then install/nand-builtin.fragment (the
# module groups built into the NAND kernel; Kconfig lines only) on top; their
# lines win over config.fragment's (a later file's over an earlier one's). Then
# every line of both must hold, and every config.fragment line whose symbol they
# do not set.
if [ "$VARIANT" = nand ]; then
  NF=/k612/install/nand.fragment
  NBF=/k612/install/nand-builtin.fragment
  : > /tmp/nand.config
  for f in "$NF" "$NBF"; do
    [ -f "$f" ] || { [ "$f" = "$NBF" ] && continue; die "$f missing"; }
    while IFS= read -r line || [ -n "$line" ]; do
      line=$(printf '%s' "$line" | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
      case "$line" in
        CONFIG_EXTRA_FIRMWARE_DIR=*) die "${f##*/}: EXTRA_FIRMWARE_DIR is set by inner.sh" ;;
        CONFIG_*=* | "# CONFIG_"*" is not set") echo "$line" >> /tmp/nand.config ;;
        '' | '#'*) ;;
        *) die "${f##*/}: cannot read: $line" ;;
      esac
    done < "$f"
  done
  sh "$S/scripts/kconfig/merge_config.sh" -m -O "$O" "$O/.config" /tmp/nand.config > $OUTD/nand-merge.log 2>&1 ||
    { cat $OUTD/nand-merge.log >&2; die "merge_config.sh failed on nand.fragment"; }
  # The spike's configuration names its own tree's list (/src/out-spike/initramfs.list):
  # this tree's list, or the NAND kernel would carry the install initramfs.
  $C --set-str INITRAMFS_SOURCE "$O/initramfs.list"
  # Firmware built into the kernel (nand-builtin.fragment's EXTRA_FIRMWARE): only
  # the pinned Bluetooth files, from this tree's own directory.
  FWD="$O/p2000-fw"
  rm -rf "$FWD"
  XF=$(sed -n 's/^CONFIG_EXTRA_FIRMWARE="\(.*\)"$/\1/p' /tmp/nand.config | tail -n 1)
  if [ -n "$XF" ]; then
    mkdir -p "$FWD/rtl_bt" && cp "$BTFW" "$FWD/rtl_bt/rtl8761b_fw.bin" && cp "$BTCFG" "$FWD/rtl_bt/rtl8761b_config.bin"
    for x in $XF; do [ -f "$FWD/$x" ] || die "nand: EXTRA_FIRMWARE $x is not one of the pinned Bluetooth files"; done
    $C --set-str EXTRA_FIRMWARE_DIR "$FWD"
  fi
  make -s -C "$S" O="$O" olddefconfig
  grep -qxF "CONFIG_INITRAMFS_SOURCE=\"$O/initramfs.list\"" "$O/.config" || die "nand: INITRAMFS_SOURCE is not $O/initramfs.list"
  [ -z "$XF" ] || grep -qxF "CONFIG_EXTRA_FIRMWARE_DIR=\"$FWD\"" "$O/.config" || die "nand: EXTRA_FIRMWARE_DIR is not $FWD"
  sym() { case "$1" in "# "*) s=${1#"# "}; echo "${s%" is not set"}" ;; *) echo "${1%%=*}" ;; esac; }
  : > /tmp/nand.expect
  while IFS= read -r line; do
    n=$(sym "$line"); grep -q "^$n=\|^# $n is not set" /tmp/nand.config || echo "$line" >> /tmp/nand.expect
  done < /tmp/frag.expect
  cat /tmp/nand.config >> /tmp/nand.expect
  while IFS= read -r line; do
    case "$line" in
      "# CONFIG_"*) n=$(sym "$line"); ! grep -q "^$n=" "$O/.config" || die "nand: $n is still set ($(grep "^$n=" "$O/.config"))" ;;
      *) grep -qxF "$line" "$O/.config" || die "nand: '$line' did not take (now: $(grep "^${line%%=*}=" "$O/.config" || echo 'not set'))" ;;
    esac
  done < /tmp/nand.expect
  cp /tmp/nand.expect $OUTD/config.fragment.expect
  cp "$NF" $OUTD/nand.fragment.applied
  rm -f $OUTD/nand-builtin.fragment.applied
  [ ! -f "$NBF" ] || cp "$NBF" $OUTD/nand-builtin.fragment.applied
  echo "nand.fragment applied: $(grep -c . /tmp/nand.config) settings, $(grep -c . /tmp/nand.expect) checked"
fi
grep -q "^CONFIG_LOCALVERSION=\"$LV\"\$" "$O/.config" || die "LOCALVERSION is not $LV"
diff $OUTD/config-spike "$O/.config" > $OUTD/config.diff || true

# ---- initramfs, first pass -----------------------------------------------------------
# The spike's base list (busybox, init, the MCU listener, the outer scripts,
# Wi-Fi firmware and regulatory database) with these changes: no Bluetooth
# firmware (it comes from the stick with the bt group); /bin/hostapd is
# install/hostapd-wait, which runs the real hostapd from p2000-modules.sqsh
# once the autostart has mounted it (hostapd serves only a carry archive's
# access point, which a U-Boot boot does not have); the install autostart as
# /bin/p2000-autostart and the shared one as its library; /init is the shared
# init with install/init.patch (banner, carry from the stick, hygiene, diag
# file, restart handler); the hygiene rule as a library for both.
mkdir -p "$O/p2000-initramfs"
patch -s -o "$O/p2000-initramfs/init-install" /k612/initramfs/init /k612/install/init.patch > /dev/null ||
  die "install/init.patch does not apply to initramfs/init"
[ -f "$O/initramfs-base.list" ] || die "the spike tree has no initramfs-base.list (rebuild the spike)"
sed -e '/^dir \/lib\/firmware\/rtl_bt /d' -e '/^file \/lib\/firmware\/rtl_bt\//d' \
    -e 's#^file /bin/p2000-autostart /k612/initramfs/p2000-autostart #file /bin/p2000-autostart /k612/install/p2000-autostart #' \
    -e 's#^file /bin/hostapd [^ ]* 0755 0 0$#file /bin/hostapd /k612/install/hostapd-wait 0755 0 0#' \
    -e 's#^dir /lib/p2000 0755 0 0$#&\nfile /lib/p2000/p2000-autostart.sh /k612/initramfs/p2000-autostart 0644 0 0\nfile /lib/p2000/stick-hygiene.sh /k612/install/stick-hygiene.sh 0644 0 0#' \
    -e "s#^file /init /k612/initramfs/init 0755 0 0\$#file /init $O/p2000-initramfs/init-install 0755 0 0#" \
    -e 's#/out/dl/#/spike/dl/#' \
    "$O/initramfs-base.list" > "$O/initramfs-install-base.list"
grep -q '^file /bin/p2000-autostart /k612/install/p2000-autostart ' "$O/initramfs-install-base.list" &&
  grep -q '^file /lib/p2000/p2000-autostart.sh /k612/initramfs/p2000-autostart ' "$O/initramfs-install-base.list" &&
  grep -q '^file /bin/hostapd /k612/install/hostapd-wait 0755 0 0$' "$O/initramfs-install-base.list" &&
  grep -q '^file /lib/p2000/stick-hygiene.sh ' "$O/initramfs-install-base.list" &&
  grep -q "^file /init $O/p2000-initramfs/init-install 0755 0 0\$" "$O/initramfs-install-base.list" &&
  ! grep -q 'rtl_bt\|/out/' "$O/initramfs-install-base.list" || die "rewriting the initramfs list failed"
# NAND variant: /init gets install/init-nand.patch on top (NAND root first,
# stick root as fallback; the cold-start carry from the flash); /bin/p2000-autostart
# is install/p2000-autostart-nand with the install autostart as its library;
# nand-root.sh, flash-carry.sh, diag.sh (the RAM diagnostic record and its
# hot-plug dump), bootlog.sh (the boot history and failed boots' records in the
# flash state), wifi-watch.sh (the access point's watcher) and p2000-state.
if [ "$VARIANT" = nand ]; then
  patch -s -o "$O/p2000-initramfs/init-nand" "$O/p2000-initramfs/init-install" /k612/install/init-nand.patch > /dev/null ||
    die "install/init-nand.patch does not apply to the install init"
  sed -i -e "s#^file /init $O/p2000-initramfs/init-install 0755 0 0\$#file /init $O/p2000-initramfs/init-nand 0755 0 0#" \
      -e 's#^file /bin/p2000-autostart /k612/install/p2000-autostart #file /bin/p2000-autostart /k612/install/p2000-autostart-nand #' \
      -e 's#^file /lib/p2000/stick-hygiene.sh .*$#&\nfile /lib/p2000/p2000-autostart-install.sh /k612/install/p2000-autostart 0644 0 0\nfile /lib/p2000/nand-root.sh /k612/install/nand-root.sh 0644 0 0\nfile /lib/p2000/flash-carry.sh /k612/install/flash-carry.sh 0644 0 0\nfile /lib/p2000/diag.sh /k612/install/diag.sh 0644 0 0\nfile /lib/p2000/wifi-watch.sh /k612/install/wifi-watch.sh 0644 0 0\nfile /lib/p2000/bootlog.sh /k612/install/bootlog.sh 0644 0 0\nfile /lib/p2000/wifi-country.tab /k612/install/wifi-country.tab 0644 0 0#' \
      "$O/initramfs-install-base.list"
  echo "file /bin/p2000-state /k612/install/p2000-state 0755 0 0" >> "$O/initramfs-install-base.list"
  # The boot history and the records of failed boots in the flash state (bootlog.sh,
  # sourced by init above) and their read-only viewer (research/wifi-no-start-20261209.md).
  echo "file /bin/p2000-bootlog /k612/install/p2000-bootlog 0755 0 0" >> "$O/initramfs-install-base.list"
  # The flash state's tool (nand/p2000-statefs.c, research/persistent-state.md): static,
  # with the kernel's own nolibc (about 11 KB; glibc static would be 380 KB). And the
  # host test of the driver's write guard, extracted from the driver source (verify reads it).
  NL="$S/tools/include/nolibc"
  arm-linux-gnueabihf-gcc -Os -static -nostdlib -fno-asynchronous-unwind-tables -fno-ident -Wall -Wextra -Werror \
    -I "$NL" -include "$NL/nolibc.h" -DP2000_NOLIBC -o "$O/p2000-initramfs/p2000-statefs" /k612/nand/p2000-statefs.c -lgcc ||
    die "p2000-statefs does not build"
  arm-linux-gnueabihf-strip "$O/p2000-initramfs/p2000-statefs"
  echo "file /bin/p2000-statefs $O/p2000-initramfs/p2000-statefs 0755 0 0" >> "$O/initramfs-install-base.list"
  # The addon partition (research/ota-updates.md, option A3): p2000-ota (static, nolibc, with the
  # vendored Monocypher for Ed25519/SHA-512) and install/addon-root.sh, which nand-root.sh sources.
  arm-linux-gnueabihf-gcc -Os -static -nostdlib -fno-asynchronous-unwind-tables -fno-ident -ffunction-sections -fdata-sections \
    -Wl,--gc-sections -Wall -Wextra -Werror -I /k612/ota/nolibc-shim -I "$NL" -include "$NL/nolibc.h" -DP2000_NOLIBC \
    -o "$O/p2000-initramfs/p2000-ota" /k612/ota/p2000-ota.c /k612/ota/monocypher/monocypher.c /k612/ota/monocypher/monocypher-ed25519.c -lgcc ||
    die "p2000-ota does not build"
  arm-linux-gnueabihf-strip "$O/p2000-initramfs/p2000-ota"
  echo "file /bin/p2000-ota $O/p2000-initramfs/p2000-ota 0755 0 0" >> "$O/initramfs-install-base.list"
  echo "file /lib/p2000/addon-root.sh /k612/install/addon-root.sh 0644 0 0" >> "$O/initramfs-install-base.list"
  # SSH access as a Settings page (research/ssh-access.md): /bin/p2000-ssh (the UI's helper and
  # the only starter of Dropbear: init's net_up "boot", the watcher's "ensure") and /bin/p2000-sshkey
  # (the unit's own Ed25519 host key when userdata has none; nolibc and the vendored Monocypher,
  # about 13 KB). Offline checks: install/ssh-access-test.sh.
  arm-linux-gnueabihf-gcc -Os -static -nostdlib -fno-asynchronous-unwind-tables -fno-ident -ffunction-sections -fdata-sections \
    -Wl,--gc-sections -Wall -Wextra -Werror -I /k612/ota/nolibc-shim -I /k612/ota -I "$NL" -include "$NL/nolibc.h" -DP2000_NOLIBC \
    -o "$O/p2000-initramfs/p2000-sshkey" /k612/install/p2000-sshkey.c /k612/ota/monocypher/monocypher.c /k612/ota/monocypher/monocypher-ed25519.c -lgcc ||
    die "p2000-sshkey does not build"
  arm-linux-gnueabihf-strip "$O/p2000-initramfs/p2000-sshkey"
  echo "file /bin/p2000-sshkey $O/p2000-initramfs/p2000-sshkey 0755 0 0" >> "$O/initramfs-install-base.list"
  echo "file /bin/p2000-ssh /k612/install/p2000-ssh 0755 0 0" >> "$O/initramfs-install-base.list"
  # The UI's first-start setup puts the chosen Wi-Fi country on the running access point
  # when no phone is on it (research/first-start-setup-20261215.md). Offline checks:
  # install/wifi-country-apply-test.sh.
  echo "file /bin/p2000-wifi-country /k612/install/p2000-wifi-country 0755 0 0" >> "$O/initramfs-install-base.list"
  # The MCU listener (k419/tools/mculisten.c) with nolibc too: about 9 KB instead of the
  # spike's static glibc build (387,456 B, 234 KB gzip; research/install-kernel-size.md
  # section 11). The host test runs on the host build (as the spike's inner.sh) and, where
  # this container can execute ARM code (binfmt), on the ARM binary itself, which must also
  # behave like the spike's glibc binary (tools/p2000-mculisten-compare.py).
  ML=/wt/kernel-boot/k419/tools/mculisten.c
  arm-linux-gnueabihf-gcc -Os -static -nostdlib -fno-asynchronous-unwind-tables -fno-ident -Wall -Wextra -Werror \
    -I "$NL" -include "$NL/nolibc.h" -DP2000_NOLIBC -o "$O/p2000-initramfs/p2000-mculisten" "$ML" -lgcc ||
    die "p2000-mculisten (nolibc) does not build"
  arm-linux-gnueabihf-strip "$O/p2000-initramfs/p2000-mculisten"
  gcc -O2 -Wall -Wextra -Werror -o /tmp/p2000-mculisten-host "$ML" || die "p2000-mculisten (host) does not build"
  { echo "host build:"; python3 -I /k612/tools/p2000-mculisten-test.py /tmp/p2000-mculisten-host; } > $OUTD/mculisten-test.txt 2>&1 ||
    { cat $OUTD/mculisten-test.txt >&2; die "p2000-mculisten host test failed"; }
  rc=0; "$O/p2000-initramfs/p2000-mculisten" > /dev/null 2>&1 || rc=$?
  if [ "$rc" = 2 ]; then
    { echo "ARM nolibc build:"; python3 -I /k612/tools/p2000-mculisten-test.py "$O/p2000-initramfs/p2000-mculisten"
      echo "ARM nolibc build against the spike's glibc build:"
      python3 -I /k612/tools/p2000-mculisten-compare.py /src/out-spike/p2000-initramfs/p2000-mculisten "$O/p2000-initramfs/p2000-mculisten"; } \
      >> $OUTD/mculisten-test.txt 2>&1 || { cat $OUTD/mculisten-test.txt >&2; die "p2000-mculisten ARM (nolibc) test failed"; }
  else
    echo "ARM nolibc build: not run (this container cannot execute ARM code: exit $rc)" >> $OUTD/mculisten-test.txt
  fi
  sed -i "s#^file /bin/p2000-mculisten /src/out-spike/p2000-initramfs/p2000-mculisten 0755 0 0\$#file /bin/p2000-mculisten $O/p2000-initramfs/p2000-mculisten 0755 0 0#" \
    "$O/initramfs-install-base.list"
  grep -q "^file /bin/p2000-mculisten $O/p2000-initramfs/p2000-mculisten 0755 0 0\$" "$O/initramfs-install-base.list" ||
    die "the NAND initramfs list does not take the nolibc p2000-mculisten"
  sed -n '/ARK-WGUARD-BEGIN/,/ARK-WGUARD-END/p' /k612/nand/ark_nand_ro.c > /tmp/wguard.inc
  cp /k612/nand/wguard-test.c /tmp/wguard-test.c
  gcc -std=gnu11 -O2 -Wall -Wextra -Werror -Wno-unused-function -o /tmp/wguard-test /tmp/wguard-test.c ||
    die "nand/wguard-test.c does not build"
  /tmp/wguard-test selftest > $OUTD/wguard-test.txt 2>&1 || { cat $OUTD/wguard-test.txt >&2; die "the NAND write guard test failed"; }
  grep -q "^file /init $O/p2000-initramfs/init-nand 0755 0 0\$" "$O/initramfs-install-base.list" &&
    grep -q '^file /bin/p2000-autostart /k612/install/p2000-autostart-nand 0755 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /lib/p2000/p2000-autostart-install.sh /k612/install/p2000-autostart 0644 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /lib/p2000/nand-root.sh /k612/install/nand-root.sh 0644 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /lib/p2000/flash-carry.sh /k612/install/flash-carry.sh 0644 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /lib/p2000/diag.sh /k612/install/diag.sh 0644 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /lib/p2000/wifi-watch.sh /k612/install/wifi-watch.sh 0644 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /lib/p2000/bootlog.sh /k612/install/bootlog.sh 0644 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /lib/p2000/wifi-country.tab /k612/install/wifi-country.tab 0644 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /bin/p2000-bootlog /k612/install/p2000-bootlog 0755 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /bin/p2000-ssh /k612/install/p2000-ssh 0755 0 0$' "$O/initramfs-install-base.list" &&
    grep -q '^file /bin/p2000-wifi-country /k612/install/p2000-wifi-country 0755 0 0$' "$O/initramfs-install-base.list" &&
    grep -q "^file /bin/p2000-sshkey $O/p2000-initramfs/p2000-sshkey 0755 0 0\$" "$O/initramfs-install-base.list" ||
    die "rewriting the initramfs list for the NAND variant failed"
fi
# The regulatory database at the path the spike's container used (as perf/inner.sh).
mkdir -p /tmp/regdb
tar -C /tmp/regdb --strip-components=1 -xJf /spike/dl/wireless-regdb-2026.09.03.tar.xz
for f in $(sed -n 's/^file [^ ]* \([^ ]*\) .*/\1/p' "$O/initramfs-install-base.list"); do
  [ -f "$f" ] || die "initramfs source $f missing"
done
cp "$O/initramfs-install-base.list" "$O/initramfs.list"

# ---- kernel, device tree, modules -------------------------------------------------
# The fixup code alone with W=1 first; the log must stay empty (verify.sh).
# Then once more with the normal flags, so the parallel build below finds it
# up to date. Both with -j1: a single-object build with -j compiled the file
# twice at once here and interleaved its .cmd file ("missing separator").
make -s -C "$S" O="$O" -j1 W=1 arch/arm/mach-arkmicro/coldboot.o > $OUTD/w1-coldboot.log 2>&1 ||
  { cat $OUTD/w1-coldboot.log >&2; die "coldboot.c does not build"; }
[ ! -s $OUTD/w1-coldboot.log ] || { cat $OUTD/w1-coldboot.log >&2; die "coldboot.c: W=1 warnings"; }
make -s -C "$S" O="$O" -j1 arch/arm/mach-arkmicro/coldboot.o > /tmp/coldboot.log 2>&1 ||
  { cat /tmp/coldboot.log >&2; die "coldboot.c does not build"; }
# The UART driver with the transmit gate, the same way (verify: empty log).
make -s -C "$S" O="$O" -j1 W=1 drivers/tty/serial/amba-pl011.o > $OUTD/w1-pl011.log 2>&1 ||
  { cat $OUTD/w1-pl011.log >&2; die "amba-pl011.c does not build"; }
[ ! -s $OUTD/w1-pl011.log ] || { cat $OUTD/w1-pl011.log >&2; die "amba-pl011.c: W=1 warnings"; }
make -s -C "$S" O="$O" -j1 drivers/tty/serial/amba-pl011.o > /tmp/pl011.log 2>&1 ||
  { cat /tmp/pl011.log >&2; die "amba-pl011.c does not build"; }
grep -c 'p2000_tx_gate' "$S/drivers/tty/serial/amba-pl011.c" > $OUTD/pl011-gate-count.txt
NANDDTB=
if [ "$VARIANT" = nand ]; then
  # The NAND driver alone with W=1 (and -Werror), as coldboot.c; the log must stay empty.
  make -s -C "$S" O="$O" -j1 W=1 drivers/mtd/nand/raw/ark_nand_ro.o > $OUTD/w1-ark_nand_ro.log 2>&1 ||
    { cat $OUTD/w1-ark_nand_ro.log >&2; die "ark_nand_ro.c does not build"; }
  [ ! -s $OUTD/w1-ark_nand_ro.log ] || { cat $OUTD/w1-ark_nand_ro.log >&2; die "ark_nand_ro.c: W=1 warnings"; }
  make -s -C "$S" O="$O" -j1 drivers/mtd/nand/raw/ark_nand_ro.o > /tmp/arknand.log 2>&1 ||
    { cat /tmp/arknand.log >&2; die "ark_nand_ro.c does not build"; }
  cp "$S/drivers/mtd/nand/raw/ark_nand_ro.c" $OUTD/ark_nand_ro.c.built
  NANDDTB="arkmicro/ark1668-p2000-install-nand.dtb arkmicro/ark1668-p2000-install-nand-mcutx.dtb"
fi
make -s -C "$S" O="$O" -j"$(nproc)" zImage arkmicro/ark1668-p2000-spike.dtb arkmicro/ark1668-p2000-install.dtb \
  arkmicro/ark1668-p2000-install-mcutx.dtb $NANDDTB modules > /tmp/build.log 2>&1 ||
  { tail -n 40 /tmp/build.log >&2; die "kernel build failed"; }
grep -E 'error|warning: ' /tmp/build.log | tail -n 20 || true
# The MCU ready tool (research/mcu-ready-and-restart.md section 4): static ARM
# for p2000-modules.sqsh bin/, and a host build for its test (17 checks on a pty).
arm-linux-gnueabihf-gcc -static -O2 -Wall -Wextra -Werror -o /tmp/p2000-mcu-ready /k612/tools/p2000-mcu-ready.c
arm-linux-gnueabihf-strip /tmp/p2000-mcu-ready
gcc -O2 -Wall -Wextra -Werror -o /tmp/p2000-mcu-ready-host /k612/tools/p2000-mcu-ready.c
python3 -I /k612/tools/p2000-mcu-ready-test.py /tmp/p2000-mcu-ready-host > $OUTD/mcu-ready-test.txt 2>&1 ||
  { cat $OUTD/mcu-ready-test.txt >&2; die "p2000-mcu-ready host test failed"; }
# The equalizer sender (research/dsp-eq/README.md section 5.4 step 0): static ARM
# next to p2000-mcu-ready in bin/ (the UI runs /run/p2000-modules/bin/openp2000-dsp),
# and a host build for its pty test.
arm-linux-gnueabihf-gcc -static -O2 -Wall -Wextra -Werror -o /tmp/openp2000-dsp /k612/tools/openp2000-dsp.c
arm-linux-gnueabihf-strip /tmp/openp2000-dsp
gcc -O2 -Wall -Wextra -Werror -o /tmp/openp2000-dsp-host /k612/tools/openp2000-dsp.c
python3 -I /k612/tools/openp2000-dsp-test.py /tmp/openp2000-dsp-host > $OUTD/dsp-test.txt 2>&1 ||
  { cat $OUTD/dsp-test.txt >&2; die "openp2000-dsp host test failed"; }
# Out-of-tree modules already in the copied tree (as perf/inner.sh): the test
# module, the decoder pair, the latency probe; rebuilt against this kernel.
for m in hello p2000mod p2000lat; do make -s -C "$S" O="$O" M="$O/$m" clean; done
make -s -C "$S" O="$O" M="$O/hello" modules
make -s -C "$S" O="$O" M="$O/p2000mod" W=1 modules
make -s -C "$S" O="$O" M="$O/p2000lat" W=1 modules
mkdir -p $OUTD/modules
cp "$O/hello/p2000_hello.ko" $OUTD/p2000_hello.ko
cp "$O/p2000mod/hx170dec.ko" "$O/p2000mod/memalloc.ko" $OUTD/modules/
# Module groups: the spike's groups and load orders, each module from THIS
# build (located through modules.order, as perf/inner.sh). The media group
# starts with the media core, a module here.
sed 's/\.o$/.ko/' "$O/modules.order" > /tmp/order
: > "$OUTD/modules/builtin-dropped.txt"
for g in /spike/modules/*/; do
  g=$(basename "$g"); mkdir -p "$OUTD/modules/$g"; : > "$OUTD/modules/$g/load-order.txt"
  list=$(cat "/spike/modules/$g/load-order.txt")
  [ "$g" = media ] && list="mc.ko videodev.ko $list"
  for m in $list; do
    if [ "$m" = p2000_latency.ko ]; then p="$O/p2000lat/$m"; else
      # A module this configuration builds in (the NAND variant's UBIFS selects
      # CRC16, the bt group's crc16.ko) is left out of the group: the kernel has it.
      if [ "$(grep -c "/${m%.ko}\.ko\$" "$O/modules.builtin" || true)" = 1 ] && ! grep -q "/$m\$\|^$m\$" /tmp/order; then
        echo "module $m: built into this kernel, left out of group $g"; echo "$g/$m" >> "$OUTD/modules/builtin-dropped.txt"; continue
      fi
      n=$(grep -c "/$m\$\|^$m\$" /tmp/order || true)
      [ "$n" = 1 ] || die "module $m: $n matches in modules.order"
      p="$O/$(grep "/$m\$\|^$m\$" /tmp/order)"
    fi
    [ -f "$p" ] || die "module $m not built ($p)"
    cp "$p" "$OUTD/modules/$g/"; echo "$m" >> "$OUTD/modules/$g/load-order.txt"
  done
done
# A group this kernel builds in completely has an empty load order and an empty
# SHA256SUMS (sha256sum without names would hash its standard input).
for g in $GROUPS; do
  if [ -s "$OUTD/modules/$g/load-order.txt" ]; then
    (cd "$OUTD/modules/$g" && sha256sum $(cat load-order.txt)) > "$OUTD/modules/$g/SHA256SUMS"
  else
    : > "$OUTD/modules/$g/SHA256SUMS"
  fi
done
# Extra out-of-tree modules (install/extra-modules.txt, another owner): built
# against this kernel with W=1, embedded in the initramfs (extra group).
X=/k612/install/extra-modules.txt
mkdir -p $OUTD/modules/extra && : > $OUTD/modules/extra/load-order.txt
if [ -f "$X" ]; then
  sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$X" > /tmp/extra.txt
  while IFS= read -r d; do
    name=$(echo "$d" | tr '/' '_')
    rm -rf "$O/extra/$name" && mkdir -p "$O/extra/$name"
    cp -a "/wt/$d/." "$O/extra/$name/"
    make -s -C "$S" O="$O" M="$O/extra/$name" W=1 modules > "$OUTD/w1-extra-$name.log" 2>&1 ||
      { cat "$OUTD/w1-extra-$name.log" >&2; die "extra module directory $d failed to build"; }
    found=0
    for ko in $(cd "$O/extra/$name" && ls *.ko 2>/dev/null | sort); do
      [ ! -e "$OUTD/modules/extra/$ko" ] || die "extra module $ko listed twice"
      cp "$O/extra/$name/$ko" $OUTD/modules/extra/; echo "$ko" >> $OUTD/modules/extra/load-order.txt; found=1
    done
    [ "$found" = 1 ] || die "extra module directory $d built no .ko"
    echo "extra modules from $d: $(cd "$O/extra/$name" && ls *.ko | tr '\n' ' ')"
  done < /tmp/extra.txt
fi
if [ -s $OUTD/modules/extra/load-order.txt ]; then
  (cd $OUTD/modules/extra && sha256sum $(cat load-order.txt)) > $OUTD/modules/extra/SHA256SUMS
else
  : > $OUTD/modules/extra/SHA256SUMS
fi

# ---- the stick's modules image and the kernel id ------------------------------------
# p2000-kernel-id: this configuration, every group's SHA256SUMS, the
# Bluetooth firmware, hostapd, the MCU ready tool and the equalizer sender. The initramfs and p2000-modules.sqsh carry the same file;
# the autostart refuses an image whose id differs.
{ sha256sum "$O/.config" | cut -c1-64; for g in $GROUPS; do echo "$g"; cat "$OUTD/modules/$g/SHA256SUMS"; done
  sha256sum "$BTFW" "$BTCFG" "$O/p2000-initramfs/hostapd" /tmp/p2000-mcu-ready /tmp/openp2000-dsp | cut -c1-64; } | sha256sum | cut -c1-64 > $OUTD/p2000-kernel-id
K=/tmp/kmod
rm -rf "$K" && mkdir -p "$K/firmware/rtl_bt" "$K/bin"
cp $OUTD/p2000-kernel-id "$K/"
cp "$O/p2000-initramfs/hostapd" "$K/bin/hostapd"
cp /tmp/p2000-mcu-ready "$K/bin/p2000-mcu-ready"
cp /tmp/openp2000-dsp "$K/bin/openp2000-dsp"
for g in $GROUPS; do
  mkdir "$K/$g" && cp "$OUTD/modules/$g/load-order.txt" "$OUTD/modules/$g/SHA256SUMS" "$K/$g/"
  for m in $(cat "$OUTD/modules/$g/load-order.txt"); do cp "$OUTD/modules/$g/$m" "$K/$g/"; done
done
cp "$BTFW" "$K/firmware/rtl_bt/rtl8761b_fw.bin"
cp "$BTCFG" "$K/firmware/rtl_bt/rtl8761b_config.bin"
find "$K" -type d -exec chmod 0755 {} + && find "$K" -type f -exec chmod 0644 {} + && chmod 0755 "$K/bin/hostapd" "$K/bin/p2000-mcu-ready" "$K/bin/openp2000-dsp"
# LZ4 with 64 KiB blocks, as the stick root (research/squashfs-refault-cpu.md);
# fixed times so that the same inputs give the same file.
rm -f $OUTD/$MODIMG
mksquashfs "$K" $OUTD/$MODIMG -comp lz4 -Xhc -b 65536 -noappend -no-progress -all-root -no-xattrs \
  -mkfs-time 0 -all-time 0 > $OUTD/mksquashfs.log 2>&1 || { cat $OUTD/mksquashfs.log >&2; die "mksquashfs failed"; }
# NAND variant: the same tree for the ROOT IMAGE, as usr/lib/p2000-kmod/<id>/ in
# a tar the root image build unpacks at / (fixed order, times and owners).
if [ "$VARIANT" = nand ]; then
  KID=$(cat $OUTD/p2000-kernel-id)
  rm -rf /tmp/kmodroot && mkdir -p /tmp/kmodroot/usr/lib/p2000-kmod && cp -a "$K" "/tmp/kmodroot/usr/lib/p2000-kmod/$KID"
  chmod 0755 /tmp/kmodroot/usr /tmp/kmodroot/usr/lib /tmp/kmodroot/usr/lib/p2000-kmod
  tar -C /tmp/kmodroot --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner --format=gnu \
    -cf $OUTD/p2000-kmod-nand.tar usr/lib/p2000-kmod/"$KID"
fi

# ---- initramfs, second pass ------------------------------------------------------------
# The groups' load orders and SHA256SUMS (no .ko: they are on the stick), the
# extra group (embedded), the kernel id; then relink.
{
  cat "$O/initramfs-install-base.list"
  echo "file /etc/p2000-kernel-id $OUTD/p2000-kernel-id 0644 0 0"
  echo "dir /lib/modules 0755 0 0"
  echo "dir /lib/modules/p2000 0755 0 0"
  for g in $GROUPS; do
    echo "dir /lib/modules/p2000/$g 0755 0 0"
    echo "file /lib/modules/p2000/$g/load-order.txt $OUTD/modules/$g/load-order.txt 0644 0 0"
    echo "file /lib/modules/p2000/$g/SHA256SUMS $OUTD/modules/$g/SHA256SUMS 0644 0 0"
  done
  if [ -s $OUTD/modules/extra/load-order.txt ]; then
    echo "dir /lib/modules/p2000/extra 0755 0 0"
    echo "file /lib/modules/p2000/extra/load-order.txt $OUTD/modules/extra/load-order.txt 0644 0 0"
    echo "file /lib/modules/p2000/extra/SHA256SUMS $OUTD/modules/extra/SHA256SUMS 0644 0 0"
    for m in $(cat $OUTD/modules/extra/load-order.txt); do echo "file /lib/modules/p2000/extra/$m $OUTD/modules/extra/$m 0644 0 0"; done
  fi
} > "$O/initramfs.list"
make -s -C "$S" O="$O" -j"$(nproc)" zImage > /tmp/pass2.log 2>&1 || { tail -n 30 /tmp/pass2.log >&2; die "second pass failed"; }

# ---- image ------------------------------------------------------------------------------
# The install device tree (ark1668-p2000-install.dts: /coldboot, one boot
# framebuffer, the watchdog node) plus two root properties: the SHA-256 of the
# zImage proper (the running kernel shows it in /proc/device-tree; the stick
# hygiene compares it with the stick's zImage) and the SHA-256 of the
# p2000-modules.sqsh built with it (make-stick.sh refuses another one).
ZS=$(sha256sum "$O/arch/arm/boot/zImage" | cut -c1-64)
MS=$(sha256sum $OUTD/$MODIMG | cut -c1-64)
cp "$O/$D/ark1668-p2000-spike.dtb" $OUTD/ark1668-p2000-spike.dtb
dtc -q -I dtb -O dts $OUTD/ark1668-p2000-spike.dtb > $OUTD/ark1668-p2000-spike.decompiled.dts
rm -f $OUTD/$IMG $OUTD/$IMG.oversize
# image NAME DTB: zImage + DTB (with the two properties) as $OUTD/NAME, or
# NAME.oversize if over the limit (never a flashable file of that size).
image() {
  cp "$O/$D/$2.dtb" "$OUTD/$2.dtb"
  fdtput -t s "$OUTD/$2.dtb" / p2000,zimage-sha256 "$ZS"
  fdtput -t s "$OUTD/$2.dtb" / p2000,modules-sha256 "$MS"
  [ "$(fdtget "$OUTD/$2.dtb" / p2000,zimage-sha256)" = "$ZS" ] && [ "$(fdtget "$OUTD/$2.dtb" / p2000,modules-sha256)" = "$MS" ] ||
    die "fdtput failed on $2.dtb"
  # NAND variant: /chosen/bootargs documents ITS forced command line, and
  # p2000,kernel-id names the module directory the root image must carry.
  if [ "$VARIANT" = nand ]; then
    CL=$(sed -n 's/^CONFIG_CMDLINE="\(.*\)"$/\1/p' "$O/.config")
    fdtput -t s "$OUTD/$2.dtb" /chosen bootargs "$CL"
    fdtput -t s "$OUTD/$2.dtb" / p2000,kernel-id "$(cat $OUTD/p2000-kernel-id)"
    [ "$(fdtget "$OUTD/$2.dtb" /chosen bootargs)" = "$CL" ] || die "fdtput bootargs failed on $2.dtb"
  fi
  dtc -q -I dtb -O dts "$OUTD/$2.dtb" > "$OUTD/$2.decompiled.dts"
  cat "$O/arch/arm/boot/zImage" "$OUTD/$2.dtb" > "/tmp/$1"
  size=$(wc -c < "/tmp/$1")
  if [ "$size" -le "$LIMIT" ]; then
    cp "/tmp/$1" "$OUTD/$1"
  else
    cp "/tmp/$1" "$OUTD/$1.oversize"
    echo "$1 is $size bytes, over the limit $LIMIT: written as $1.oversize" >&2
  fi
}
image $IMG $DTS
# MCU_TX=1: the same kernel with the transmit device tree (uart2 not
# receive-only, control register 0x301), research/mcu-ready-and-restart.md.
if [ "$MCU_TX" = 1 ]; then image $IMG-mcutx $DTS-mcutx; else rm -f $OUTD/$DTS-mcutx.*; fi
cp "$O/.config" $OUTD/config
cp "$O/System.map" $OUTD/
cp "$O/initramfs.list" $OUTD/initramfs.list
P2000_LIMIT=$LIMIT MCU_TX=$MCU_TX VARIANT=$VARIANT sh /k612/install/verify.sh $OUTD "$O" > $OUTD/verify.txt 2>&1 || true
cat $OUTD/verify.txt
