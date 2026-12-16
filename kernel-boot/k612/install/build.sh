#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build the INSTALL variant of the 6.12 spike: the kernel U-Boot writes to the
# unit's NAND kernel partition from a USB stick and boots cold with bootz,
#
#   rtk proxy sh kernel-boot/k612/install/build.sh
#   MCU_TX=1 rtk proxy sh kernel-boot/k612/install/build.sh   (also zImage-install-mcutx)
#   NAND=1 rtk proxy sh kernel-boot/k612/install/build.sh     (also the NAND-root variant)
#
# WITHOUT touching the spike's build (same pattern as perf/build.sh):
# - The spike's source volume p2000-k612-src is mounted read-only and copied
#   into p2000-k612-install-scratch, but only if it still holds the spike image
#   named by BASE below. kernel-boot/build/k612/ is only read.
# - In the copy: the spike's exact .config with LOCALVERSION "-install" (its
#   modules can never be loaded into the spike or perf kernels, nor theirs into
#   it), the size trims of install/inner.sh, then install/config.fragment if it
#   exists (Kconfig lines "CONFIG_X=y", "# CONFIG_X is not set", or
#   scripts/config arguments "--enable X", "--set-str X v", ...).
# - The module groups the autostart loads (bt i2c audio media) and the
#   Bluetooth firmware are NOT in the initramfs: they go into
#   p2000-modules.sqsh, which must sit in the stick's top directory next to
#   p2000-root.sqsh. The initramfs keeps their load orders and SHA256SUMS and
#   an id; the install autostart (install/p2000-autostart) mounts the file,
#   refuses one from another build, and renames a kernel-only `update` to
#   `update.done` once the stick's zImage is the running kernel.
# - Out-of-tree modules listed in install/extra-modules.txt (one directory per
#   line, relative to the worktree) are built and embedded in the initramfs
#   under /lib/modules/p2000/extra/ (load order = file order). Nothing loads
#   them automatically.
# - The install device tree (k612/ark1668-p2000-install.dts) is appended, and
#   src/ark1668-coldboot.c is built in (research/cold-boot-contract.md); /init
#   is initramfs/init with install/init.patch.
# - MCU_TX=1 adds zImage-install-mcutx: the same kernel with
#   install/ark1668-p2000-install-mcutx.dts (the MCU UART may transmit, for
#   the 13/59 ready command). Default 0: uart2 stays receive-only and
#   p2000-mcu-ready refuses to send.
# - Output: kernel-boot/build/k612/install/ (ignored by Git): zImage-install
#   (zImage + appended DTB; written only if it is at most 0x3E0000 bytes),
#   p2000-modules.sqsh, verify.txt (install/verify.sh), SHA256SUMS.
# - NAND=1 (default 0) then builds the NAND-ROOT variant in a second run
#   (install/inner.sh with VARIANT=nand, its own build tree /src/out-nand):
#   kernel-boot/build/k612/install/nand/zImage-install-nand (+ -mcutx with
#   MCU_TX=1), p2000-modules-nand.sqsh (stick fallback), p2000-kmod-nand.tar
#   (modules for the root image), verify.txt, SHA256SUMS. The default outputs
#   above are built exactly as without NAND=1.
#   research/install-nand-kernel.md.
# See kernel-boot/k612/research/install-kernel-size.md.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
K612=$(cd "$HERE/.." && pwd)
WT=$(cd "$K612/../.." && pwd)
SPIKE_OUT="$K612/../build/k612"
OUT="$SPIKE_OUT/install"
IMAGE=p2000-k419:0.3		# gcc 12 arm-linux-gnueabihf, as kernel-boot/k612/build.sh
SRC=${K612_SRC_VOLUME:-p2000-k612-src}	# release/build-release.sh uses volumes of its own
SCRATCH=${K612_INSTALL_SCRATCH:-p2000-k612-install-scratch}
# The spike image (zImage + ark1668-p2000-spike.dtb) the variant is derived
# from: the same one perf/build.sh pins.
BASE=5ddd2252de0c883d4623ed9763b5007368bcc2417b47759968702e15c5fd95c9
docker volume inspect "$SRC" >/dev/null 2>&1 || { echo "run kernel-boot/k612/build.sh first ($SRC missing)" >&2; exit 1; }
[ "$(shasum -a 256 "$SPIKE_OUT/zImage-spike" | cut -d' ' -f1)" = "$BASE" ] ||
  { echo "kernel-boot/build/k612/zImage-spike is not $BASE; update BASE deliberately" >&2; exit 1; }
grep -q '^VERIFIED$' "$SPIKE_OUT/verify.txt" || { echo "kernel-boot/build/k612/verify.txt is not VERIFIED" >&2; exit 1; }
# extra-modules.txt: every listed directory must exist inside the worktree.
if [ -f "$HERE/extra-modules.txt" ]; then
  sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$HERE/extra-modules.txt" | while IFS= read -r d; do
    case "$d" in /* | *..*) echo "extra-modules.txt: '$d' must be relative to the worktree, without '..'" >&2; exit 1 ;; esac
    [ -d "$WT/$d" ] || { echo "extra-modules.txt: $d is not a directory in $WT" >&2; exit 1; }
  done
fi
mkdir -p "$OUT"
MCU_TX=${MCU_TX:-0}
case "$MCU_TX" in 0 | 1) ;; *) echo "MCU_TX is 0 or 1" >&2; exit 1 ;; esac
NAND=${NAND:-0}
case "$NAND" in 0 | 1) ;; *) echo "NAND is 0 or 1" >&2; exit 1 ;; esac
rm -f "$OUT/zImage-install" "$OUT/zImage-install.oversize" "$OUT/zImage-install-mcutx" "$OUT/zImage-install-mcutx.oversize" \
  "$OUT/p2000-modules.sqsh" "$OUT/verify.txt" "$OUT/SHA256SUMS"
# /k419 beside /k612, as in kernel-boot/k612/build.sh: verify.sh's wifi-test.sh reads
# $K/../k419/hostapd/hostapd.config (the CONFIG_DEBUG_FILE check).
docker volume create "$SCRATCH" >/dev/null
docker run --rm -v "$SRC":/orig:ro -v "$SCRATCH":/src -v "$K612":/k612:ro -v "$K612/../k419":/k419:ro -v "$WT":/wt:ro -v "$SPIKE_OUT":/spike:ro -v "$OUT":/out \
  -e BASE="$BASE" -e MCU_TX="$MCU_TX" "$IMAGE" sh /k612/install/inner.sh
echo "default zImage-spike sha256 (unchanged): $(shasum -a 256 "$SPIKE_OUT/zImage-spike" | cut -d' ' -f1)"
tail -n 1 "$OUT/verify.txt"
[ -f "$OUT/zImage-install" ] || { echo "no zImage-install (see $OUT/verify.txt)" >&2; exit 1; }
[ "$MCU_TX" = 0 ] || [ -f "$OUT/zImage-install-mcutx" ] || { echo "no zImage-install-mcutx (see verify.txt)" >&2; exit 1; }
IMGS=zImage-install
[ "$MCU_TX" = 0 ] || IMGS="$IMGS zImage-install-mcutx"
(cd "$OUT" && shasum -a 256 $IMGS p2000-modules.sqsh > SHA256SUMS && cat SHA256SUMS)
for f in $IMGS; do
  printf '%s: %d bytes, limit 4063232 (0x3E0000), %d bytes to spare\n' "$f" \
    "$(wc -c < "$OUT/$f")" "$((4063232 - $(wc -c < "$OUT/$f")))"
done
printf 'p2000-modules.sqsh: %d bytes\n' "$(wc -c < "$OUT/p2000-modules.sqsh")"
grep -q '^VERIFIED$' "$OUT/verify.txt"
[ "$NAND" = 1 ] || exit 0

# ---- the NAND-root variant (second run, its own tree) ----------------------------
N=$OUT/nand
mkdir -p "$N"
rm -f "$N/zImage-install-nand" "$N/zImage-install-nand.oversize" "$N/zImage-install-nand-mcutx" "$N/zImage-install-nand-mcutx.oversize" \
  "$N/p2000-modules-nand.sqsh" "$N/p2000-kmod-nand.tar" "$N/verify.txt" "$N/SHA256SUMS"
docker run --rm -v "$SRC":/orig:ro -v "$SCRATCH":/src -v "$K612":/k612:ro -v "$K612/../k419":/k419:ro -v "$WT":/wt:ro -v "$SPIKE_OUT":/spike:ro -v "$OUT":/out \
  -e BASE="$BASE" -e MCU_TX="$MCU_TX" -e VARIANT=nand "$IMAGE" sh /k612/install/inner.sh
tail -n 1 "$N/verify.txt"
[ -f "$N/zImage-install-nand" ] || { echo "no zImage-install-nand (see $N/verify.txt)" >&2; exit 1; }
NIMGS=zImage-install-nand
[ "$MCU_TX" = 0 ] || NIMGS="$NIMGS zImage-install-nand-mcutx"
(cd "$N" && shasum -a 256 $NIMGS p2000-modules-nand.sqsh p2000-kmod-nand.tar > SHA256SUMS && cat SHA256SUMS)
for f in $NIMGS; do
  printf '%s: %d bytes, limit 4063232 (0x3E0000), %d bytes to spare\n' "$f" \
    "$(wc -c < "$N/$f")" "$((4063232 - $(wc -c < "$N/$f")))"
done
printf 'kernel id (the root image needs usr/lib/p2000-kmod/<id>/): %s\n' "$(cat "$N/p2000-kernel-id")"
grep -q '^VERIFIED$' "$N/verify.txt"
