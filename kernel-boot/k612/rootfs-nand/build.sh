#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# kernel-boot/k612/rootfs-nand/build.sh - the NAND root (install stage 2), offline only.
#
# Input:  the stick root kernel-boot/build/k612/rootfs/p2000-root.sqsh (pinned by SHA-256;
#         built by rootfs/build.sh, which this script never runs or changes) and the kernel
#         module trees the image must carry (install/p2000-autostart-nand looks for
#         usr/lib/p2000-kmod/<kernel id>/ in the root first):
#           KMOD_SQSH  a stick module image, unpacked to usr/lib/p2000-kmod/<its id>/
#                      (default: kernel-boot/build/k612/install/p2000-modules.sqsh, the install kernel)
#           KMOD_TAR   the NAND kernel's p2000-kmod-nand.tar (usr/lib/p2000-kmod/<id>/), extracted
#                      at / (default: kernel-boot/build/k612/install/nand/p2000-kmod-nand.tar, if built)
#         Either may be "none"; at least one tree must go in.
#         SETTINGS (default kernel-boot/k612/rootfs/p2000-openmmi.conf, no secrets) becomes
#         etc/p2000-openmmi.conf, the autostart's fallback when no stick holds one; "none" leaves it out.
#         The files the cold-start carry (install/flash-carry.sh) needs once mtd6 holds this
#         root go into usr/share/p2000-stock/ (the name installed kernels look for), root-only
#         (directories 0700, files 0600, Dropbear 0700), with a SHA256SUMS. All of them are
#         the project's own; nothing comes from a vendor archive:
#           usr/sbin/dropbear         DROPBEAR (default ssh/owner/build/dropbear of this or the
#                                     main checkout: Dropbear 2026.94 + ssh/owner/
#                                     dropbear-owner.patch, built by ssh/build-dropbear.sh and
#                                     then ssh/owner/build.sh; static ARM, pinned by
#                                     DROPBEAR_SHA256, "any" accepts a rebuilt one). The build
#                                     stops if it is missing.
#           etc/hostapd/hostapd.conf  AP_TEMPLATE (default rootfs-nand/ap/hostapd.conf): the
#                                     access point template, WITHOUT a passphrase. The unit
#                                     makes its own and keeps it in its flash state
#                                     (flash-carry.sh fc_passphrase).
#           etc/udhcpd.conf           AP_DHCP (default rootfs-nand/ap/udhcpd.conf)
#         AP_PASSPHRASE_FILE=<file> (default none): a PRIVATE file of the builder (outside
#         Git) whose first line is the access point passphrase of one unit (8..63 printable
#         characters). It is added to this image's copy of the template as wpa_passphrase=,
#         so that unit keeps its network across a flash, also with an older installed kernel
#         (whose flash-carry.sh requires the line). Such an image is for that unit only and
#         must not be shared. The value is never printed; build-info.txt records only that
#         it was given.
#         CARRY_FILES=0 leaves the directory out (no Wi-Fi or SSH on a cold start without a
#         carry archive).
#         STOCK_ZIP=<vendor update package> (default none): only a cross-check. The UBI
#         geometry of the image is always checked against the recorded stock geometry
#         (check-ubi.py STOCK_GEOMETRY); with STOCK_ZIP its rootfs.img is read as well and
#         compared field by field. Nothing is copied out of it.
#         DSP_EQ=1 (default 0) adds an empty /etc/openp2000/dsp-eq.enable (root:root 0644): the
#         Equalizer page and openp2000-dsp may then send the DSP frames 11/51, 11/70, 11/71 to the MCU
#         (approved by the user for the unit 2026-12-08, confirmed on the car; on in every release image since
#         0.3.0, see release/build-release.sh; research/dsp-eq/README.md). Default image: none (checked).
#         MCU_READY=1 (default 0) adds an empty /etc/openp2000/mcu-ready.enable (root:root 0644):
#         the install autostart then sends the MCU ready frame without a stick file (a stick's
#         p2000-mcu-ready.off still vetoes it). Confirmed on the car; on in every release image since
#         0.3.0 (release/build-release.sh). The default image never has the file (checked).
#         STATE_FLASH=1 (default 0) adds an empty /etc/openp2000/state-flash.enable (root:root
#         0644): the NAND init then switches NAND writing on for the p2000-state partition
#         and keeps Bluetooth bonds etc. there (research/persistent-state.md; a stick's
#         p2000-state-flash.off still vetoes it). Confirmed on the car; on in every release image
#         since 0.3.0 (release/build-release.sh). The default image never has the file (checked).
#         OTA_PUBKEY=<64 hex digits | file holding them> (default none) adds
#         /etc/openp2000/ota-pubkey.ed25519 (root:root 0644): the owner's addon signing key
#         (ota/make-package.py keygen/pubkey; the PUBLIC key only). Without it the NAND init
#         never uses the p2000-addon partition (install/addon-root.sh). OTA_VERSION=<integer>
#         (default none = version 0) adds /etc/openp2000/ota-version: addons older than it are
#         refused. research/ota-updates.md, "Implementation (offline)". Default image: neither
#         file (checked).
#         GST_REGISTRY=<file> (default none) adds root/.cache/gstreamer-1.0/registry.armv8l.bin
#         (root:root 0600, directories 0700): a GStreamer plugin registry made ON THE UNIT by the
#         previous image (copied off read-only), so livi-gst-host and the device monitor skip
#         the plugin scan at every boot (the RAM overlay forgot it). Never one made in a
#         container: v4l2codecs registers v4l2slh264dec only where the decoder exists
#         (research/rootfs-gstreamer-trim.md), so the file must name v4l2slh264dec, and every
#         plugin file it names must be in the trimmed root (checked). A plugin whose size or
#         time differs is rescanned by GStreamer itself and the result kept in RAM, as today.
#         OPENP2000_VERSION=<version> and OPENP2000_BUILD_SHA=<commit> (default none) are recorded
#         as version= and build_sha= in /etc/p2000-root-nand (release/build-release.sh sets both).
#         The image must leave the last 160 PEBs of mtd6 free for p2000-addon: at most
#         ROOT_CAP_PEBS=688 PEBs, checked by check-ubi.py --max-pebs 688.
# Output (kernel-boot/build/k612/rootfs-nand/):
#   p2000-root-nand.sqsh  trimmed root (trim-nand.list) + module trees + settings,
#                         zstd level 19, 64 KiB blocks (SQSH_COMP / SQSH_BLOCK override)
#   rootfs.img            UBI image for mtd6 with the stock geometry: one static volume
#                         id 0 "rootfs" (VOL_NAME) holding the squashfs, skip-check set. Written by
#                         the vendor U-Boot updater (stick `update` file with the token `filesystem`).
#   removed-files.txt, trim-report.txt, check-ubi.txt, build-info.txt, SHA256SUMS
#
# Checks run every time: the trim guards (trim-nand.py), removed-files.txt equal to the
# committed list, check-ubi.py (geometry field by field against the recorded stock geometry,
# EC/VID/volume-table CRCs, static data CRCs, volume == squashfs), and an independent
# extraction with ubireader. CHECK_INSIDE=1 also runs the stick image's rootfs/check-inside.sh on the result
# (under qemu, several minutes). Nothing here touches the unit; the docker volume and
# containers are private to this run and removed at the end.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
K=$(cd "$HERE/.." && pwd)
OUT=${OUT:-$K/../build/k612/rootfs-nand}
SRC_SQSH=${SRC_SQSH:-$K/../build/k612/rootfs/p2000-root.sqsh}
# The stick image this trim list was written and checked against (2026-11-24 build, aecm default).
SRC_SHA256=${SRC_SHA256:-d6c4ed38726943ad0cf26fa0d84ef30c4ca0151a97f9d6d2f87be2fe001cb0ea}
KMOD_SQSH=${KMOD_SQSH:-$K/../build/k612/install/p2000-modules.sqsh}
KMOD_TAR=${KMOD_TAR:-$K/../build/k612/install/nand/p2000-kmod-nand.tar}
SETTINGS=${SETTINGS:-$K/rootfs/p2000-openmmi.conf}
# Compression (research/nand-root-image.md, section 4): zstd decompresses ~10x faster than
# xz and reads ~20 % fewer NAND bytes than lz4; 64 KiB blocks keep the per-refault work and
# the squashfs read/fragment buffers as small as the stick image's.
SQSH_COMP=${SQSH_COMP:--comp zstd -Xcompression-level 19}
SQSH_BLOCK=${SQSH_BLOCK:-65536}
# UBI: the geometry of mtd6 as the vendor formats it. Measured, not taken from a file at
# build time: PEB 128 KiB, 2048-byte pages without sub-pages (EC header at 0, VID header at
# 2048, data at 4096, LEB 126976), 848 PEBs in the partition; read from the unit's NAND
# (research/nand-driver-port.md) and from rootfs.img of the vendor update v20221121 with
# check-ubi.py on 2026-12-06 (docs/vendor-system/FIRMWARE.md). check-ubi.py STOCK_GEOMETRY holds the
# fields it compares.
PEB=131072 MIN_IO=2048 SUB_PAGE=2048 VID_OFF=2048 PART_PEBS=848
# The name the NAND kernel's command line uses (install/nand.fragment: ubi.block=0,rootfs).
VOL_NAME=${VOL_NAME:-rootfs}
# skip-check: UBI does not read and CRC the whole static volume on its first open (that
# would read the entire image from NAND before the root can be mounted). UBI_SKIP_CHECK=0
# keeps the check.
UBI_SKIP_CHECK=${UBI_SKIP_CHECK:-1}
# optional cross-check only (a vendor update package the user supplies; nothing is copied)
STOCK_ZIP=${STOCK_ZIP:-none}
# The carry's files (install/flash-carry.sh), all the project's own. The directory keeps the
# name p2000-stock: the installed kernels' flash-carry.sh reads /usr/share/p2000-stock.
CARRY_FILES=${CARRY_FILES:-1}
case $CARRY_FILES in 0 | 1) ;; *) echo "CARRY_FILES is 0 or 1" >&2; exit 1 ;; esac
DROPBEAR=${DROPBEAR:-}
# ssh/owner/build.sh's Dropbear 2026.94 (owner patch) built with ssh/Dockerfile.toolchain (Debian
# bookworm snapshot, 2026-12-12; reproducible). The build the unit has run since 2026-11, from the
# older Ubuntu toolchain image (DROPBEAR_TOOLCHAIN=legacy), is f254f80c...; same sources and patch.
DROPBEAR_SHA256=${DROPBEAR_SHA256:-e09fa9fb98d26610427e529e01bb5acc777661e89855fde1f61b30bdee4ab326}
AP_TEMPLATE=${AP_TEMPLATE:-$HERE/ap/hostapd.conf}
AP_DHCP=${AP_DHCP:-$HERE/ap/udhcpd.conf}
AP_PASSPHRASE_FILE=${AP_PASSPHRASE_FILE:-none}
STOCK_DIR=usr/share/p2000-stock
MCU_READY=${MCU_READY:-0}
case $MCU_READY in 0 | 1) ;; *) echo "MCU_READY is 0 or 1" >&2; exit 1 ;; esac
MCU_FLAG=etc/openp2000/mcu-ready.enable
DSP_EQ=${DSP_EQ:-0}
case $DSP_EQ in 0 | 1) ;; *) echo "DSP_EQ is 0 or 1" >&2; exit 1 ;; esac
DSP_FLAG=etc/openp2000/dsp-eq.enable
STATE_FLASH=${STATE_FLASH:-0}
case $STATE_FLASH in 0 | 1) ;; *) echo "STATE_FLASH is 0 or 1" >&2; exit 1 ;; esac
STATE_FLAG=etc/openp2000/state-flash.enable
OTA_PUBKEY=${OTA_PUBKEY:-}
OTA_VERSION=${OTA_VERSION:-}
[ -z "$OTA_PUBKEY" ] || [ ! -f "$OTA_PUBKEY" ] || OTA_PUBKEY=$(tr -d ' \n\r' < "$OTA_PUBKEY")
[ -z "$OTA_PUBKEY" ] || printf '%s' "$OTA_PUBKEY" | grep -qx '[0-9a-f]\{64\}' || { echo "OTA_PUBKEY is not 64 lowercase hex digits (a PUBLIC key)" >&2; exit 1; }
[ -z "$OTA_VERSION" ] || printf '%s' "$OTA_VERSION" | grep -qx '[1-9][0-9]\{0,14\}' || { echo "OTA_VERSION is a positive integer" >&2; exit 1; }
OTA_KEYFILE=etc/openp2000/ota-pubkey.ed25519
GST_REGISTRY=${GST_REGISTRY:-none}
GST_REGFILE=root/.cache/gstreamer-1.0/registry.armv8l.bin
gst_reg_sum=none
if [ "$GST_REGISTRY" != none ]; then
	[ -s "$GST_REGISTRY" ] || { echo "GST_REGISTRY $GST_REGISTRY is missing or empty" >&2; exit 1; }
	strings "$GST_REGISTRY" | grep -qx v4l2slh264dec || { echo "GST_REGISTRY names no v4l2slh264dec: not made on the unit with the decoder (refused)" >&2; exit 1; }
	gst_reg_sum=$(shasum -a 256 "$GST_REGISTRY" | cut -d' ' -f1)
fi
OTA_VERFILE=etc/openp2000/ota-version
# our root's cap: the last 160 PEBs of mtd6 are the p2000-addon partition (check-ubi.py --max-pebs)
ROOT_CAP_PEBS=688
TOOLS=p2000-k419:0.3            # mksquashfs/unsquashfs 4.5.1 (zstd), python3, readelf, ubireader
UBITOOLS=p2000-rootfs-tools:0.1 # ubinize (mtd-utils 2.1.4), ubireader 0.8.13
# armhf, only to run the image's own ldconfig/iconvconfig (debian:trixie-20261104-slim, pinned)
ARMBASE=debian:trixie-20261104-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2
OPENP2000_VERSION=${OPENP2000_VERSION:-}
OPENP2000_BUILD_SHA=${OPENP2000_BUILD_SHA:-}
printf '%s' "$OPENP2000_VERSION" | grep -qx '[0-9A-Za-z.+~-]*' || { echo "OPENP2000_VERSION has unexpected characters" >&2; exit 1; }
printf '%s' "$OPENP2000_BUILD_SHA" | grep -qx '[0-9a-f]*' || { echo "OPENP2000_BUILD_SHA is not hex" >&2; exit 1; }
TAG=p2000-rootfs-nand-$$
VOL=$TAG-work

top=$(git -C "$HERE" rev-parse --show-toplevel)
common=$(dirname "$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir)")
[ "$STOCK_ZIP" = none ] || [ -f "$STOCK_ZIP" ] || { echo "STOCK_ZIP $STOCK_ZIP not found (it is optional: leave it unset)" >&2; exit 1; }
dropbear_sum=none ap_pass=none
if [ "$CARRY_FILES" = 1 ]; then
	if [ -z "$DROPBEAR" ]; then
		for c in "$top" "$common"; do
			[ -f "$c/ssh/owner/build/dropbear" ] && { DROPBEAR=$c/ssh/owner/build/dropbear; break; }
		done
	fi
	[ -n "$DROPBEAR" ] && [ -f "$DROPBEAR" ] || { echo "no Dropbear: ssh/owner/build/dropbear is missing. Build it (sh ssh/build-dropbear.sh, then sh ssh/owner/build.sh), give DROPBEAR=<file>, or CARRY_FILES=0 for an image without Wi-Fi/SSH on a cold start" >&2; exit 1; }
	dropbear_sum=$(shasum -a 256 "$DROPBEAR" | cut -d' ' -f1)
	[ "$DROPBEAR_SHA256" = any ] || [ "$dropbear_sum" = "$DROPBEAR_SHA256" ] || { echo "$DROPBEAR has SHA-256 $dropbear_sum, pinned $DROPBEAR_SHA256 (DROPBEAR_SHA256=any accepts a rebuilt one)" >&2; exit 1; }
	[ -f "$AP_TEMPLATE" ] || { echo "no access point template $AP_TEMPLATE" >&2; exit 1; }
	[ -f "$AP_DHCP" ] || { echo "no DHCP settings $AP_DHCP" >&2; exit 1; }
	# no passphrase in the template file itself, whichever one is given: only AP_PASSPHRASE_FILE adds it
	! grep -q -E '^[[:space:]]*(wpa_passphrase|wpa_psk|sae_password)[[:space:]]*=' "$AP_TEMPLATE" || { echo "$AP_TEMPLATE holds a passphrase or key: refused (AP_PASSPHRASE_FILE is the way to give one)" >&2; exit 1; }
	grep -qx "interface=wlan0" "$AP_TEMPLATE" || { echo "$AP_TEMPLATE is not for wlan0" >&2; exit 1; }
	if [ "$AP_PASSPHRASE_FILE" != none ]; then
		[ -f "$AP_PASSPHRASE_FILE" ] || { echo "AP_PASSPHRASE_FILE not found" >&2; exit 1; }
		! git -C "$(dirname "$AP_PASSPHRASE_FILE")" ls-files --error-unmatch "$(basename "$AP_PASSPHRASE_FILE")" >/dev/null 2>&1 || { echo "AP_PASSPHRASE_FILE is tracked by Git: refused (a passphrase never belongs in the repository)" >&2; exit 1; }
		n=$(head -n 1 "$AP_PASSPHRASE_FILE" | tr -d '\r\n' | wc -c | tr -d ' ')
		[ "$n" -ge 8 ] && [ "$n" -le 63 ] && [ -z "$(head -n 1 "$AP_PASSPHRASE_FILE" | tr -d '\r\n' | LC_ALL=C tr -d ' -~')" ] || { echo "AP_PASSPHRASE_FILE: the first line is not 8..63 printable characters" >&2; exit 1; }
		ap_pass=given
	fi
fi
[ -f "$SRC_SQSH" ] || { echo "no stick root $SRC_SQSH (kernel-boot/k612/rootfs/build.sh)" >&2; exit 1; }
[ "$KMOD_SQSH" = none ] || [ -f "$KMOD_SQSH" ] || { echo "no module image $KMOD_SQSH (kernel-boot/k612/install/build.sh; KMOD_SQSH=none)" >&2; exit 1; }
[ "$KMOD_TAR" = none ] || [ -f "$KMOD_TAR" ] || { echo "(no $KMOD_TAR: NAND kernel modules not included; NAND=1 install/build.sh builds it)"; KMOD_TAR=none; }
[ "$KMOD_SQSH$KMOD_TAR" != nonenone ] || { echo "no kernel module tree to put in the root" >&2; exit 1; }
[ "$SETTINGS" = none ] || [ -f "$SETTINGS" ] || { echo "no settings file $SETTINGS (SETTINGS=none)" >&2; exit 1; }
sum=$(shasum -a 256 "$SRC_SQSH" | cut -d' ' -f1)
[ "$sum" = "$SRC_SHA256" ] || { echo "$SRC_SQSH has SHA-256 $sum, the trim list was checked against $SRC_SHA256 (SRC_SHA256=... after reviewing trim-nand.list against the new image)" >&2; exit 1; }
kmod_sum=none; [ "$KMOD_SQSH" = none ] || kmod_sum=$(shasum -a 256 "$KMOD_SQSH" | cut -d' ' -f1)
ktar_sum=none; [ "$KMOD_TAR" = none ] || ktar_sum=$(shasum -a 256 "$KMOD_TAR" | cut -d' ' -f1)
# inputs that may be "none" are mounted from an empty directory
mnt_of() { if [ "$1" = none ]; then echo "$SCR/empty"; else dirname "$1"; fi; }
for i in $TOOLS $UBITOOLS $ARMBASE; do docker image inspect "$i" >/dev/null 2>&1 || { echo "docker image $i missing" >&2; exit 1; }; done
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
SCR=$(mktemp -d "${TMPDIR:-/tmp}/p2000-rootfs-nand.XXXXXX")
cleanup() { docker rm -f "$TAG-a" "$TAG-b" >/dev/null 2>&1 || true; docker volume rm -f "$VOL" >/dev/null 2>&1 || true; rm -rf "$SCR"; }
trap cleanup EXIT
docker volume create "$VOL" >/dev/null
mkdir -p "$SCR/empty" "$SCR/carry" "$SCR/stock"
stock_arg=
if [ "$STOCK_ZIP" != none ]; then
	unzip -q -o "$STOCK_ZIP" rootfs.img -d "$SCR/stock"
	stock_arg="--stock /stock/rootfs.img"
fi
# The carry's files, staged at their paths (private to this run; the passphrase, if one was
# given, goes from its file into the staged template and is never held in a variable or printed).
if [ "$CARRY_FILES" = 1 ]; then
	(umask 077
	mkdir -p "$SCR/carry/usr/sbin" "$SCR/carry/etc/hostapd"
	cp "$DROPBEAR" "$SCR/carry/usr/sbin/dropbear"
	cp "$AP_DHCP" "$SCR/carry/etc/udhcpd.conf"
	cp "$AP_TEMPLATE" "$SCR/carry/etc/hostapd/hostapd.conf"
	if [ "$ap_pass" = given ]; then
		{ printf 'wpa_passphrase='; head -n 1 "$AP_PASSPHRASE_FILE" | tr -d '\r\n'; echo; } >> "$SCR/carry/etc/hostapd/hostapd.conf"
	fi)
fi
rm -f "$OUT/p2000-root-nand.sqsh" "$OUT/rootfs.img" "$OUT/SHA256SUMS" "$OUT/stock-files.txt"
echo "== 1/5 unpack, trim, add modules ($SRC_SQSH)"
docker run --rm -v "$VOL":/w -v "$(dirname "$SRC_SQSH")":/src:ro -v "$(mnt_of "$KMOD_SQSH")":/kin:ro \
	-v "$(mnt_of "$KMOD_TAR")":/ktar:ro -v "$(mnt_of "$SETTINGS")":/set:ro -v "$HERE":/t:ro -v "$SCR/carry":/carryin:ro \
	-v "$(mnt_of "$GST_REGISTRY")":/greg:ro -e GREG="$(basename "$GST_REGISTRY")" -e GST_REGFILE="$GST_REGFILE" -e GST_REG_SUM="$gst_reg_sum" \
	-e SRC="$(basename "$SRC_SQSH")" -e KMOD="$(basename "$KMOD_SQSH")" -e KTAR="$(basename "$KMOD_TAR")" \
	-e SET="$(basename "$SETTINGS")" -e SRC_SHA256="$SRC_SHA256" -e KMOD_SHA256="$kmod_sum" -e KTAR_SHA256="$ktar_sum" \
	-e CARRY_FILES="$CARRY_FILES" -e STOCK_DIR="$STOCK_DIR" -e DROPBEAR_SUM="$dropbear_sum" -e AP_PASS="$ap_pass" \
	-e DSP_EQ="$DSP_EQ" -e DSP_FLAG="$DSP_FLAG" -e MCU_READY="$MCU_READY" -e MCU_FLAG="$MCU_FLAG" -e STATE_FLASH="$STATE_FLASH" -e STATE_FLAG="$STATE_FLAG" \
	-e OTA_PUBKEY="$OTA_PUBKEY" -e OTA_VERSION="$OTA_VERSION" -e OTA_KEYFILE="$OTA_KEYFILE" -e OTA_VERFILE="$OTA_VERFILE" \
	-e OPENP2000_VERSION="$OPENP2000_VERSION" -e OPENP2000_BUILD_SHA="$OPENP2000_BUILD_SHA" \
	"$TOOLS" sh -ec '
	unsquashfs -no-progress -d /w/root /src/$SRC >/dev/null
	python3 -I -c "import struct,sys; print(struct.unpack(\"<I\", open(sys.argv[1],\"rb\").read()[8:12])[0])" /src/$SRC > /w/mkfs-time
	python3 -I /t/trim-nand.py /w/root /t/trim-nand.list /w/report
	# Kernel modules, Bluetooth firmware, hostapd and p2000-mcu-ready, per kernel build:
	# usr/lib/p2000-kmod/<kernel id>/ with the layout of the stick file p2000-modules.sqsh
	# (p2000-kernel-id, bt/ i2c/ audio/ media/ with load-order.txt + SHA256SUMS, firmware/, bin/)
	K=/w/root/usr/lib/p2000-kmod
	mkdir -p $K
	if [ "$KMOD" != none ]; then
		unsquashfs -no-progress -d /w/kmod /kin/$KMOD >/dev/null
		id=$(cat /w/kmod/p2000-kernel-id)
		case $id in *[!0-9a-f]* | "") echo "bad kernel id in $KMOD" >&2; exit 1 ;; esac
		mv /w/kmod $K/$id
	fi
	if [ "$KTAR" != none ]; then
		tar -tf /ktar/$KTAR | grep -v -E "^usr/lib/p2000-kmod/[0-9a-f]+(/|$)" | grep -v -E "^usr/(lib/(p2000-kmod/)?)?$" && { echo "$KTAR holds paths outside usr/lib/p2000-kmod/<id>/" >&2; exit 1; }
		tar -C /w/root --no-same-owner -xf /ktar/$KTAR
	fi
	for d in $K/*/; do
		id=$(basename $d)
		[ "$(cat $d/p2000-kernel-id)" = "$id" ] || { echo "$d: p2000-kernel-id differs from the directory name" >&2; exit 1; }
		for g in bt i2c audio media; do (cd $d$g && { [ -s SHA256SUMS ] || [ -z "$(ls | grep -v -x -e SHA256SUMS -e load-order.txt)" ]; } && { [ ! -s SHA256SUMS ] || sha256sum -c --quiet SHA256SUMS; }) || { echo "$d$g: SHA256SUMS mismatch" >&2; exit 1; }; done
	done
	chmod 0755 /w/root/usr/lib/p2000-kmod
	[ "$SET" = none ] || install -m 0644 /set/$SET /w/root/etc/p2000-openmmi.conf
	# The files the cold-start carry needs once mtd6 holds this root (install/flash-carry.sh):
	# our Dropbear and our access point and DHCP templates, root-only. Contents are never printed.
	S=/w/root/$STOCK_DIR
	: > /w/stock-files.txt
	if [ "$CARRY_FILES" = 1 ]; then
		[ ! -e "$S" ] || { echo "carry: $STOCK_DIR already exists in the trimmed root" >&2; exit 1; }
		mkdir -p "$S"
		for f in etc/hostapd/hostapd.conf etc/udhcpd.conf usr/sbin/dropbear; do
			[ -f "/carryin/$f" ] && [ ! -L "/carryin/$f" ] || { echo "carry: $f is not a regular file" >&2; exit 1; }
			m=0600; [ "$f" = usr/sbin/dropbear ] && m=0700
			mkdir -p "$S/$(dirname "$f")"
			install -m "$m" "/carryin/$f" "$S/$f"
		done
		# Dropbear: the file that was hashed outside, static ARM (no interpreter, no dynamic section)
		[ "$(sha256sum "$S/usr/sbin/dropbear" | cut -c1-64)" = "$DROPBEAR_SUM" ] || { echo "carry: usr/sbin/dropbear changed on the way in" >&2; exit 1; }
		readelf -h "$S/usr/sbin/dropbear" | grep -q "Machine: *ARM" && ! readelf -l "$S/usr/sbin/dropbear" | grep -q INTERP &&
			readelf -d "$S/usr/sbin/dropbear" | grep -q "no dynamic section" || { echo "carry: usr/sbin/dropbear is not a static ARM executable" >&2; exit 1; }
		# the template (checked as flash-carry.sh does, nothing printed): for wlan0; a passphrase
		# line exactly when AP_PASSPHRASE_FILE gave one, then 8..63 characters
		grep -qx "interface=wlan0" "$S/etc/hostapd/hostapd.conf" || { echo "carry: the access point template is not for wlan0" >&2; exit 1; }
		np=$(grep -c "^wpa_passphrase=" "$S/etc/hostapd/hostapd.conf" || true)
		if [ "$AP_PASS" = given ]; then
			n=$(sed -n "s/^wpa_passphrase=//p" "$S/etc/hostapd/hostapd.conf" | head -n 1 | tr -d "\r\n" | wc -c)
			[ "$np" = 1 ] && [ "$n" -ge 8 ] && [ "$n" -le 63 ] || { echo "carry: the access point template has no usable wpa_passphrase" >&2; exit 1; }
		else
			[ "$np" = 0 ] && ! grep -q -E "wpa_psk|sae_password" "$S/etc/hostapd/hostapd.conf" || { echo "carry: a passphrase in the access point template of a default image" >&2; exit 1; }
		fi
		grep -qx "interface wlan0" "$S/etc/udhcpd.conf" || { echo "carry: the DHCP settings are not for wlan0" >&2; exit 1; }
		(cd "$S" && find . -type f | sed "s#^\./##" | LC_ALL=C sort | xargs sha256sum > /w/stock-sums && mv /w/stock-sums SHA256SUMS)
		chmod 0600 "$S/SHA256SUMS"
		find "$S" -type d -exec chmod 0700 {} +
		chown -R 0:0 "$S"
		(cd "$S" && find . -type f | sed "s#^\./##" | LC_ALL=C sort | while read -r f; do
			echo "$(sha256sum "$f" | cut -c1-64) $(stat -c "%s %a" "$f") $STOCK_DIR/$f"; done) > /w/stock-files.txt
		echo "carry: $(wc -l < /w/stock-files.txt) files in $STOCK_DIR (root-only; contents not shown; access point passphrase: $([ "$AP_PASS" = given ] && echo "from AP_PASSPHRASE_FILE, this image is for one unit" || echo "none, made on the unit"))"
	fi
	# the DSP sending switch (Equalizer page, openp2000-dsp): only with DSP_EQ=1
	[ ! -e /w/root/$DSP_FLAG ] || { echo "$DSP_FLAG already in the trimmed root" >&2; exit 1; }
	if [ "$DSP_EQ" = 1 ]; then
		mkdir -p /w/root/$(dirname $DSP_FLAG) && install -m 0644 /dev/null /w/root/$DSP_FLAG
		echo "DSP_EQ=1: /$DSP_FLAG added (the Equalizer may send its frames to the MCU)"
	fi
	# the MCU ready switch (install/p2000-autostart): only with MCU_READY=1
	[ ! -e /w/root/$MCU_FLAG ] || { echo "$MCU_FLAG already in the trimmed root" >&2; exit 1; }
	if [ "$MCU_READY" = 1 ]; then
		mkdir -p /w/root/$(dirname $MCU_FLAG) && install -m 0644 /dev/null /w/root/$MCU_FLAG
		echo "MCU_READY=1: /$MCU_FLAG added (the autostart sends the MCU ready frame without a stick file)"
	fi
	# the default boot car settings (tools/p2000-mcu-ready.c): sent only where MCU ready sending is on
	[ ! -e /w/root/etc/openp2000/car-settings.conf ] || { echo "car-settings.conf already in the trimmed root" >&2; exit 1; }
	mkdir -p /w/root/etc/openp2000 && install -m 0644 /t/car-settings.conf /w/root/etc/openp2000/car-settings.conf
	echo "/etc/openp2000/car-settings.conf added (root:root 0644)"
	# the flash state opt-in (install/nand-root.sh state_flash_up): only with STATE_FLASH=1
	[ ! -e /w/root/$STATE_FLAG ] || { echo "$STATE_FLAG already in the trimmed root" >&2; exit 1; }
	if [ "$STATE_FLASH" = 1 ]; then
		mkdir -p /w/root/$(dirname $STATE_FLAG) && install -m 0644 /dev/null /w/root/$STATE_FLAG
		echo "STATE_FLASH=1: /$STATE_FLAG added (init switches NAND writing on for p2000-state)"
	fi
	# the addon signing key (public) and the root version (install/addon-root.sh): only when given
	for f in $OTA_KEYFILE $OTA_VERFILE; do [ ! -e /w/root/$f ] || { echo "$f already in the trimmed root" >&2; exit 1; }; done
	if [ -n "$OTA_PUBKEY" ]; then
		mkdir -p /w/root/etc/openp2000 && echo "$OTA_PUBKEY" > /w/root/$OTA_KEYFILE && chmod 0644 /w/root/$OTA_KEYFILE
		echo "OTA_PUBKEY: /$OTA_KEYFILE added (addons signed with that key may be used)"
	fi
	if [ -n "$OTA_VERSION" ]; then
		mkdir -p /w/root/etc/openp2000 && echo "$OTA_VERSION" > /w/root/$OTA_VERFILE && chmod 0644 /w/root/$OTA_VERFILE
		echo "OTA_VERSION: /$OTA_VERFILE = $OTA_VERSION"
	fi
	# the unit-made GStreamer registry: only when given; each plugin it names must be in the root
	[ ! -e /w/root/$GST_REGFILE ] || { echo "$GST_REGFILE already in the trimmed root" >&2; exit 1; }
	if [ "$GST_REG_SUM" != none ]; then
		n=0
		for f in $(strings /greg/$GREG | grep -E "^/usr/lib/.*/gstreamer-1\.0/libgst[A-Za-z0-9_]*\.so$" | sort -u); do
			[ -f /w/root$f ] || { echo "GST_REGISTRY names $f, not in the trimmed root (made by another image?)" >&2; exit 1; }
			n=$((n + 1))
		done
		[ "$n" -gt 0 ] || { echo "GST_REGISTRY names no plugin file" >&2; exit 1; }
		install -d -m 0700 -o 0 -g 0 /w/root/root/.cache /w/root/root/.cache/gstreamer-1.0
		install -m 0600 -o 0 -g 0 /greg/$GREG /w/root/$GST_REGFILE
		echo "GST_REGISTRY: /$GST_REGFILE added ($n plugin files, all in the root; sha256 $GST_REG_SUM)"
	fi
	echo "p2000 NAND root: Debian trixie armhf, trimmed (rootfs-nand)" > /w/root/etc/p2000-root
	{ echo variant=nand; [ -z "$OPENP2000_VERSION" ] || echo version=$OPENP2000_VERSION
	  [ -z "$OPENP2000_BUILD_SHA" ] || echo build_sha=$OPENP2000_BUILD_SHA; echo source_sha256=$SRC_SHA256; echo modules_sqsh_sha256=$KMOD_SHA256; echo kmod_tar_sha256=$KTAR_SHA256
	  echo kernel_ids=$(ls $K | tr "\n" " ")
	  [ "$CARRY_FILES" = 0 ] || { echo stock_dir=$STOCK_DIR; echo dropbear_sha256=$DROPBEAR_SUM; echo ap_passphrase=$AP_PASS; }
	  echo mcu_ready=$MCU_READY; [ "$DSP_EQ" = 0 ] || echo dsp_eq=1; [ "$STATE_FLASH" = 0 ] || echo state_flash=1
	  [ -z "$OTA_PUBKEY" ] || echo ota_pubkey=$OTA_PUBKEY; [ -z "$OTA_VERSION" ] || echo ota_version=$OTA_VERSION
	  [ "$GST_REG_SUM" = none ] || echo gst_registry_sha256=$GST_REG_SUM; } > /w/root/etc/p2000-root-nand
	ls $K > /w/kernel-ids
	cat /w/root/etc/p2000-root-nand'
echo "== 2/5 ldconfig + iconvconfig with the image's own armhf binaries"
docker run --rm --platform linux/arm/v7 -v "$VOL":/w "$ARMBASE" sh -ec '
	chroot /w/root /sbin/ldconfig
	chroot /w/root /usr/sbin/iconvconfig
	# ldconfig'"'"'s own speed-up cache records inode numbers and times: not reproducible, unused at run time
	rm -f /w/root/var/cache/ldconfig/aux-cache'
echo "== 3/5 mksquashfs $SQSH_COMP -b $SQSH_BLOCK"
docker run --rm -v "$VOL":/w -e SQSH_COMP="$SQSH_COMP" -e SQSH_BLOCK="$SQSH_BLOCK" -e STOCK_DIR="$STOCK_DIR" \
	-e DSP_EQ="$DSP_EQ" -e DSP_FLAG="$DSP_FLAG" -e MCU_READY="$MCU_READY" -e MCU_FLAG="$MCU_FLAG" -e STATE_FLASH="$STATE_FLASH" -e STATE_FLAG="$STATE_FLAG" \
	-e OTA_PUBKEY="$OTA_PUBKEY" -e OTA_KEYFILE="$OTA_KEYFILE" -e OTA_VERSION="$OTA_VERSION" -e OTA_VERFILE="$OTA_VERFILE" "$TOOLS" sh -ec '
	t=$(cat /w/mkfs-time)
	# fixed times, root-owned, no xattrs (the kernel has no SQUASHFS_XATTR): reproducible
	mksquashfs /w/root /w/p2000-root-nand.sqsh $SQSH_COMP -b $SQSH_BLOCK -noappend -no-progress -all-root -no-xattrs \
		-mkfs-time $t -all-time $t > /w/mksquashfs.log 2>&1 || { tail -n 20 /w/mksquashfs.log >&2; exit 1; }
	unsquashfs -s /w/p2000-root-nand.sqsh | grep -E "Filesystem size|Compression|Block size|Number of inodes"
	# the carry files in the image: root:root, directories 0700, files 0600, Dropbear 0700
	if [ -s /w/stock-files.txt ]; then
		unsquashfs -lls /w/p2000-root-nand.sqsh "$STOCK_DIR" | grep " squashfs-root/$STOCK_DIR\(/\|\$\)" > /w/stock-modes.txt
		bad=$(grep -v -E "^(drwx------|-rw-------|-rwx------) root/root " /w/stock-modes.txt || true)
		[ -z "$bad" ] || { echo "carry files with other modes or owners in the image:" >&2; echo "$bad" | sed "s/.* squashfs-root/  /" >&2; exit 1; }
		[ "$(grep -c "^-rwx------ " /w/stock-modes.txt)" = 1 ] && grep "^-rwx------ " /w/stock-modes.txt | grep -q "/usr/sbin/dropbear\$" ||
			{ echo "carry: only usr/sbin/dropbear may be executable" >&2; exit 1; }
		echo "carry files in the image: $(grep -c "^-" /w/stock-modes.txt) files, $(grep -c "^d" /w/stock-modes.txt) directories, root-only"
	fi
	# the DSP sending switch: present (root:root 0644, empty) exactly when DSP_EQ=1
	f=$(unsquashfs -lls /w/p2000-root-nand.sqsh "$DSP_FLAG" | grep " squashfs-root/$DSP_FLAG\$" || true)
	if [ "$DSP_EQ" = 1 ]; then
		echo "$f" | grep -q "^-rw-r--r-- root/root  *0 " || { echo "/$DSP_FLAG: not an empty root:root 0644 file: $f" >&2; exit 1; }
		echo "/$DSP_FLAG in the image (root:root 0644, empty)"
	else
		[ -z "$f" ] || { echo "/$DSP_FLAG in a default (DSP_EQ=0) image" >&2; exit 1; }
		echo "no /$DSP_FLAG in the image (DSP_EQ=0)"
	fi
	# the MCU ready switch: present (root:root 0644, empty) exactly when MCU_READY=1
	f=$(unsquashfs -lls /w/p2000-root-nand.sqsh "$MCU_FLAG" | grep " squashfs-root/$MCU_FLAG\$" || true)
	if [ "$MCU_READY" = 1 ]; then
		echo "$f" | grep -q "^-rw-r--r-- root/root  *0 " || { echo "/$MCU_FLAG: not an empty root:root 0644 file: $f" >&2; exit 1; }
		echo "/$MCU_FLAG in the image (root:root 0644, empty)"
	else
		[ -z "$f" ] || { echo "/$MCU_FLAG in a default (MCU_READY=0) image" >&2; exit 1; }
		echo "no /$MCU_FLAG in the image (MCU_READY=0)"
	fi
	# the default boot car settings: always present, root:root 0644, not empty
	unsquashfs -lls /w/p2000-root-nand.sqsh etc/openp2000/car-settings.conf | grep -q "^-rw-r--r-- root/root  *[1-9][0-9]* .*squashfs-root/etc/openp2000/car-settings.conf\$" ||
		{ echo "/etc/openp2000/car-settings.conf missing or with other mode/owner" >&2; exit 1; }
	echo "/etc/openp2000/car-settings.conf in the image (root:root 0644)"
	# the flash state opt-in: present (root:root 0644, empty) exactly when STATE_FLASH=1
	f=$(unsquashfs -lls /w/p2000-root-nand.sqsh "$STATE_FLAG" | grep " squashfs-root/$STATE_FLAG\$" || true)
	if [ "$STATE_FLASH" = 1 ]; then
		echo "$f" | grep -q "^-rw-r--r-- root/root  *0 " || { echo "/$STATE_FLAG: not an empty root:root 0644 file: $f" >&2; exit 1; }
		echo "/$STATE_FLAG in the image (root:root 0644, empty)"
	else
		[ -z "$f" ] || { echo "/$STATE_FLAG in a default (STATE_FLASH=0) image" >&2; exit 1; }
		echo "no /$STATE_FLAG in the image (STATE_FLASH=0)"
	fi
	# the addon key and version: present exactly when given
	for kv in "$OTA_KEYFILE:$OTA_PUBKEY" "$OTA_VERFILE:$OTA_VERSION"; do
		n=${kv%%:*} v=${kv#*:}
		f=$(unsquashfs -lls /w/p2000-root-nand.sqsh "$n" | grep " squashfs-root/$n\$" || true)
		if [ -n "$v" ]; then
			echo "$f" | grep -q "^-rw-r--r-- root/root " || { echo "/$n: not a root:root 0644 file: $f" >&2; exit 1; }
			echo "/$n in the image (root:root 0644)"
		else
			[ -z "$f" ] || { echo "/$n in an image built without it" >&2; exit 1; }
			echo "no /$n in the image"
		fi
	done'
docker create --name "$TAG-a" -v "$VOL":/w "$TOOLS" true >/dev/null
for f in p2000-root-nand.sqsh mksquashfs.log report/removed-files.txt report/trim-report.txt stock-files.txt kernel-ids; do docker cp -q "$TAG-a:/w/$f" "$OUT/"; done
docker rm "$TAG-a" >/dev/null
# with a passphrase in the template its hash is not kept outside the image (it would allow testing guesses)
[ "$ap_pass" != given ] || { grep -v '/etc/hostapd/hostapd.conf$' "$OUT/stock-files.txt" > "$OUT/stock-files.tmp"; mv "$OUT/stock-files.tmp" "$OUT/stock-files.txt"; }
if [ "${UPDATE_REMOVED:-0}" = 1 ]; then
	cp "$OUT/removed-files.txt" "$HERE/removed-files.txt"; echo "removed-files.txt updated in $HERE"
elif ! cmp -s "$OUT/removed-files.txt" "$HERE/removed-files.txt"; then
	diff "$HERE/removed-files.txt" "$OUT/removed-files.txt" | head -n 40 >&2
	echo "the trim removed something else than the committed removed-files.txt (UPDATE_REMOVED=1 after review)" >&2; exit 1
fi
SQ=$OUT/p2000-root-nand.sqsh
sq_bytes=$(wc -c < "$SQ" | tr -d ' ')
lebs=$(( (sq_bytes + PEB - 4096 - 1) / (PEB - 4096) ))
seq=$(( 0x$(shasum -a 256 "$SQ" | cut -c1-7) ))
echo "== 4/5 ubinize: static volume 0 '$VOL_NAME', $sq_bytes bytes = $lebs LEBs, image_seq $seq"
{
	echo "[$VOL_NAME]"
	echo "mode=ubi"
	echo "image=/o/p2000-root-nand.sqsh"
	echo "vol_id=0"
	echo "vol_type=static"
	echo "vol_name=$VOL_NAME"
	echo "vol_alignment=1"
	[ "$UBI_SKIP_CHECK" = 1 ] && echo "vol_flags=skip-check"
} > "$OUT/ubinize.ini"
docker run --rm -v "$OUT":/o "$UBITOOLS" sh -ec "
	ubinize -o /o/rootfs.img -p $PEB -m $MIN_IO -s $SUB_PAGE -O $VID_OFF -e 0 -x 1 -Q $seq /o/ubinize.ini"
echo "== 5/5 checks"
skip=--no-skip-check; [ "$UBI_SKIP_CHECK" = 1 ] && skip=--skip-check
docker run --rm -v "$OUT":/o -v "$SCR/stock":/stock:ro -v "$HERE":/t:ro "$UBITOOLS" sh -ec "
	python3 -I /t/check-ubi.py /o/rootfs.img $stock_arg --payload /o/p2000-root-nand.sqsh --volume $VOL_NAME $skip --max-pebs $ROOT_CAP_PEBS > /o/check-ubi.txt 2>&1 || { cat /o/check-ubi.txt; exit 1; }
	# independent reader (ubi_reader): extract the volume and compare
	cd /tmp && ubireader_extract_images -o /tmp/x /o/rootfs.img >/dev/null
	v=\$(find /tmp/x -name '*$VOL_NAME*' -type f)
	cmp \"\$v\" /o/p2000-root-nand.sqsh && echo 'ok    ubireader_extract_images: volume $VOL_NAME equals the squashfs' >> /o/check-ubi.txt" ||
	{ echo "UBI image check failed" >&2; exit 1; }
grep -q 'ubireader_extract_images: volume' "$OUT/check-ubi.txt" || { echo "ubireader extraction differs" >&2; exit 1; }
grep -E '^(FAIL|FAILED)' "$OUT/check-ubi.txt"
# the module trees, read back from the UBI image itself (the gate make-stick.sh install-root uses)
kid_args=; for k in $(cat "$OUT/kernel-ids"); do kid_args="$kid_args --kmod-id $k"; done
python3 -I "$HERE/check-ubi.py" "$OUT/rootfs.img" --volume "$VOL_NAME" --max-pebs "$ROOT_CAP_PEBS" $kid_args > "$OUT/check-kmod.txt" 2>&1 ||
	{ grep -E '^(FAIL|FAILED)' "$OUT/check-kmod.txt" >&2; echo "module trees not found in rootfs.img" >&2; exit 1; }
grep -E '^ok +module tree' "$OUT/check-kmod.txt"
img_bytes=$(wc -c < "$OUT/rootfs.img" | tr -d ' ')
img_pebs=$((img_bytes / PEB))
{
	echo "built $(date -u +%Y-%m-%dT%H:%M:%SZ) by kernel-boot/k612/rootfs-nand/build.sh"
	[ -z "$OPENP2000_VERSION" ] || echo "version           OpenP2000 $OPENP2000_VERSION${OPENP2000_BUILD_SHA:+ (commit $OPENP2000_BUILD_SHA)}"
	echo "source            $SRC_SQSH sha256 $SRC_SHA256"
	echo "modules           $KMOD_SQSH sha256 $kmod_sum"
	echo "kmod tar          $KMOD_TAR sha256 $ktar_sum"
	echo "settings          $SETTINGS"
	echo "squashfs          $sq_bytes bytes, $SQSH_COMP -b $SQSH_BLOCK"
	echo "ubi image         $img_bytes bytes = $img_pebs PEBs of $PEB (2 layout + $lebs data); volume 0 '$VOL_NAME' static, $lebs LEBs of $((PEB - 4096)), skip-check=$UBI_SKIP_CHECK"
	echo "mtd6              $PART_PEBS PEBs; reserved by UBI 4 (layout 2, WL 1, EBA 1) + bad-block reserve"
	echo "  with the 6.12 default reserve 20: $((PART_PEBS - 4 - 20)) PEBs for volumes, $((PART_PEBS - 4 - 20 - lebs)) spare = $(( (PART_PEBS - 4 - 20 - lebs) * (PEB - 4096) )) bytes"
	echo "  with the stock reserve 8:         $((PART_PEBS - 4 - 8)) PEBs for volumes, $((PART_PEBS - 4 - 8 - lebs)) spare"
	echo "  file vs partition:                $img_pebs of $PART_PEBS PEBs written by U-Boot, $((PART_PEBS - img_pebs)) left blank"
	echo "  addon cap (p2000-addon = last 160): $img_pebs of $ROOT_CAP_PEBS PEBs; volume $lebs of $((ROOT_CAP_PEBS - 4 - 20)) LEBs with the reserve 20"
	if [ "$DSP_EQ" = 1 ]; then echo "DSP EQ switch     /$DSP_FLAG present (DSP_EQ=1: the Equalizer sends to the MCU)"; else echo "DSP EQ switch     none (DSP_EQ=0: Equalizer in preview)"; fi
	if [ "$MCU_READY" = 1 ]; then
		echo "MCU ready switch  /$MCU_FLAG present (MCU_READY=1: the autostart sends the ready frame without a stick file)"
	else
		echo "MCU ready switch  none (MCU_READY=0: only a stick's p2000-mcu-ready.enable enables the frame)"
	fi
	if [ "$GST_REGISTRY" != none ]; then
		echo "gst registry      /$GST_REGFILE from $GST_REGISTRY sha256 $gst_reg_sum (made on the unit)"
	else
		echo "gst registry      none (scanned at every boot, kept in RAM)"
	fi
	if [ -s "$OUT/stock-files.txt" ]; then
		echo "Dropbear          $DROPBEAR sha256 $dropbear_sum (the project's build: ssh/owner/build.sh)"
		echo "access point      template $AP_TEMPLATE, DHCP $AP_DHCP; passphrase: $([ "$ap_pass" = given ] && echo "from AP_PASSPHRASE_FILE (not recorded): THIS IMAGE IS FOR ONE UNIT, do not share it" || echo "none in the image, made on the unit")"
		echo "carry files       in /$STOCK_DIR (sha256, bytes, mode, path; contents not recorded):"
		sed 's/^/  /' "$OUT/stock-files.txt"
		[ "$ap_pass" != given ] || echo "  (the template's hash is left out: it would allow testing guesses of the passphrase)"
	else
		echo "carry files       none (CARRY_FILES=0)"
	fi
	if [ "$STOCK_ZIP" != none ]; then echo "geometry          recorded stock geometry, cross-checked with rootfs.img of $STOCK_ZIP"; else echo "geometry          recorded stock geometry (check-ubi.py STOCK_GEOMETRY)"; fi
} > "$OUT/build-info.txt"
cat "$OUT/build-info.txt"
(cd "$OUT" && shasum -a 256 p2000-root-nand.sqsh rootfs.img > SHA256SUMS && cat SHA256SUMS)
if [ "${CHECK_INSIDE:-0}" = 1 ]; then
	echo "== rootfs/check-inside.sh on the NAND root (qemu)"
	sh "$K/rootfs/check-image.sh" "$SQ" > "$OUT/check-inside.txt" 2>&1 || true
	grep -E '^(FAIL|FAILED CHECKS)' "$OUT/check-inside.txt"
	grep -q '^FAILED CHECKS: 0$' "$OUT/check-inside.txt" || { echo "check-inside.sh failed on the NAND root" >&2; exit 1; }
fi
