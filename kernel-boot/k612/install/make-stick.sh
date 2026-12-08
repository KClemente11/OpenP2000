#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Prepare a USB stick for the P2000 vendor U-Boot power-on updater.
#
#   make-stick.sh [--dry-run] [--force] install  <volume> <zImage> [runtime-file...]
#   make-stick.sh [--dry-run] [--force] recovery <volume>
#   make-stick.sh [--dry-run] [--force] --allow-rootfs install-root  <volume> <zImage> <rootfs.img> [runtime-file...]
#   make-stick.sh [--dry-run] [--force] --allow-rootfs recovery-root <volume>
#   make-stick.sh [--dry-run] [--force] logo       <volume> [bootlogo.jpg]
#   make-stick.sh [--dry-run] [--force] logo-stock <volume> <mtd8 dump or stock JPEG>
#
# install:  <zImage> becomes the stick's `zImage`, `update` = "kernel\r\n" (8 bytes), and each
#           runtime file (p2000-root.sqsh, p2000-openmmi.conf, ...) is copied to the stick root
#           under its own name.
# recovery: the stock 3.4 kernel from the vendor update package (pinned SHA-256) + the same
#           `update`. The package is not in this repository: the user supplies it,
#           P2000_STOCK_ZIP=/path/to/vendor-update-v20221121.zip.
# install-root (only with --allow-rootfs): a NAND install kernel as `zImage` and OUR root image
#           as `rootfs.img`, `update` = "kernel\r\nfilesystem\r\n" (20 bytes): U-Boot rewrites the
#           kernel partition, then the whole root partition (mtd6), in one power-on. The kernel
#           must carry its id (p2000,kernel-id) and match its own p2000,zimage-sha256; rootfs.img
#           must pass rootfs-nand/check-ubi.py (geometry against the recorded stock geometry;
#           with P2000_STOCK_ZIP also against that package's rootfs.img), stay
#           below OUR root's cap of 688 PEBs (volume within 664 = 688 - 4 - 20 bad-block reserve:
#           the last 160 PEBs of mtd6 are the p2000-addon partition the NAND driver splits off,
#           research/ota-updates.md option A3) and hold usr/lib/p2000-kmod/<that id>/.
#           recovery-root keeps the stock limits (848 PEBs, volume 824): the stock root fills
#           mtd6, and the driver then does not split it.
# recovery-root (only with --allow-rootfs): the stock 3.4 kernel (pinned) and the root the unit
#           ran on 2026-12-06 (rootfs.img of the 2026-11-19 r10 package, zip and image pinned),
#           with the same 20-byte `update`, plus that package's msn_factory_configs/ (pinned).
#           Puts the unit back to that system; userdata is not touched. Neither package is in
#           this repository: P2000_STOCK_ZIP and P2000_UNIT_ROOT_ZIP name the user's copies.
# logo:     the boot logo U-Boot shows (bootlogo partition, mtd8): the file (default
#           ../branding/bootlogo.jpg, the OpenP2000 logo) becomes the stick's `bootlogo`, `update` =
#           "bootlogo\r\n" (10 bytes); nothing else. The file must pass
#           branding/make-bootlogo.py check (U-Boot's JPEG form: baseline 4:2:0 as the stock
#           logo, at most its 400x240 pixels, at most 64 KiB; the partition is 512 KiB and
#           U-Boot does not check the size). No kernel, no other token.
# logo-stock: the same with the vendor's own logo, taken from a dump of the unit's bootlogo
#           partition (or the JPEG cut from it) and checked against its pinned SHA-256; the
#           vendor package carries no bootlogo file. Restores mtd8 and bootlogo_size (0x3b33).
#
# An install zImage built by install/build.sh names, in its appended device tree, the SHA-256
# of the p2000-modules.sqsh built with it (p2000,modules-sha256). install then requires that
# exact p2000-modules.sqsh: given as a runtime file, or already on the stick; any other copy is
# refused (its modules would not load into this kernel). p2000-carry.cpio (per-unit, private,
# provisioned by the user) is never written or deleted by this script.
#
# Why only `kernel` (and `filesystem` in the two root modes): U-Boot strstr()s the first 200
# bytes of `update` for each partition token and flashes every token it finds, kernel before
# filesystem (kernel-boot/k612/research/uboot-recovery.md, sections 1 and 7). This script never
# writes any other token (the two logo modes write `bootlogo` alone) and refuses a stick that
# could select one.
# Nothing is formatted, repartitioned or ejected. macOS only (diskutil, PlistBuddy).
#
# TEST ONLY: P2000_STICK_TEST_ALLOW_IMAGE=1 skips the "internal / not removable / virtual disk"
# gates so a hdiutil disk image can be used. Never set it for a real stick.
set -eu

KERNEL_MAX=4063232                 # 0x3E0000, as the kernel partition less the safety margin
STOCK_SHA=04dc369f6fa30443a5c4353467cb5f8994af3a95798824e3f2815d360a46f9fc
STOCK_SIZE=3255848
STOCK_NAME=vendor-update-v20221121.zip
# recovery-root: the package whose root the unit runs (research/stick-free-install.md, section 1)
UNIT_ZIP_NAME=P2000-SSH2-USB-Free.zip
UNIT_ZIP_SHA=d733cb00636f44e70bc828c9ae0ea722645a88c49e79f60110bff1037800efff
UNIT_ROOT_SHA=54ba3d1c68ff2fdd85a5173c6963b64a011ef94db9396f5e3e9d53beb106031e
UNIT_ROOT_SIZE=102367232
# its vehicle files (BMW CIC group; the unit's msnprofile holds the same FactoryConfig.ini)
UNIT_MSN="FactoryConfig.ini:5260d03743a72c6a39012bce680d3a070587b4b0e24f3d575b205bce9bf7061e MsnProductInfo.ini:000d32528abfbacf2cee6fe067483d8b80bbc74299fd8d2cd2308465b0ba9ad1 carplay_120x120.png:6822c5c2554c79960cba0aa34cfba003ecb45991f451085649a86ef3a495d718"
# mtd6: 848 PEBs of 128 KiB (U-Boot does not check the size); UBI needs 4 + 20 of them
ROOT_PEBS=848 PEB=131072 ROOT_VOL_MAX=824
# OUR root (install-root): the last 160 PEBs of mtd6 are p2000-addon (ark_nand_ro's split)
OWN_ROOT_PEBS=688 OWN_ROOT_VOL_MAX=664
# every token U-Boot's updater knows (uboot-recovery.md section 1) and the files it loads
FORBIDDEN_TOKENS="nboot uboot arkdata filesystem userdata uuiddata bootlogo bootanimation reversingtrack"
TOKEN_FILES="nboot.bin stepldr.bin uboot.bin uboot-env.bin rootfs.img userdata.img arkdata.ini uuiddata uuidcode.ini bootlogo bootanimation reversingtrack arkdata"

die() { echo "make-stick: ERROR: $*" >&2; exit 1; }
say() { echo "make-stick: $*"; }
usage() {
  sed -n '4,38p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

DRY=0 FORCE=0 ALLOW_ROOTFS=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1; shift;;
    --force) FORCE=1; shift;;
    --allow-rootfs) ALLOW_ROOTFS=1; shift;;
    -h|--help) usage;;
    --) shift; break;;
    -*) die "unknown option $1";;
    *) break;;
  esac
done
[ $# -ge 2 ] || usage
MODE=$1 VOL=$2; shift 2

lower() { printf %s "$1" | tr 'A-Z' 'a-z'; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
fsize() { wc -c < "$1" | tr -d ' '; }

SRC_KERNEL="" SRC_ROOT="" ROOTMODE=0 LOGOMODE=0 SRC_LOGO=""
case "$MODE" in
  install)
    [ $# -ge 1 ] || die "install needs <zImage> [runtime files...]"
    SRC_KERNEL=$1; shift
    [ -f "$SRC_KERNEL" ] || die "kernel image not found: $SRC_KERNEL"
    ;;
  recovery)
    [ $# -eq 0 ] || die "recovery takes no further arguments"
    ;;
  install-root)
    ROOTMODE=1
    [ $# -ge 2 ] || die "install-root needs <zImage> <rootfs.img> [runtime files...]"
    SRC_KERNEL=$1 SRC_ROOT=$2; shift 2
    [ -f "$SRC_KERNEL" ] || die "kernel image not found: $SRC_KERNEL"
    [ -f "$SRC_ROOT" ] || die "root image not found: $SRC_ROOT"
    ;;
  recovery-root)
    ROOTMODE=1
    [ $# -eq 0 ] || die "recovery-root takes no further arguments"
    ;;
  logo)
    LOGOMODE=1
    [ $# -le 1 ] || die "logo takes at most one file (the boot logo JPEG); no runtime files"
    SRC_LOGO=${1:-$(cd "$(dirname "$0")/../branding" 2>/dev/null && pwd)/bootlogo.jpg}; shift $#
    [ -f "$SRC_LOGO" ] || die "boot logo not found: $SRC_LOGO"
    ;;
  logo-stock)
    LOGOMODE=1
    [ $# -eq 1 ] || die "logo-stock needs the bootlogo partition dump (or the stock JPEG cut from it)"
    SRC_LOGO=$1; shift
    [ -f "$SRC_LOGO" ] || die "not found: $SRC_LOGO"
    ;;
  *) usage;;
esac
if [ "$ROOTMODE" = 1 ] && [ "$ALLOW_ROOTFS" != 1 ]; then
  die "$MODE also rewrites the WHOLE root file system partition (mtd6, token 'filesystem'); give --allow-rootfs to confirm"
fi
[ "$ROOTMODE" = 1 ] || [ "$ALLOW_ROOTFS" = 0 ] || die "--allow-rootfs only goes with install-root or recovery-root"
# The runtime file list is word-split below: a path with blanks (for example a
# checkout under a directory whose name has a space) would be taken apart, so refuse it with a clear message.
for f in "$@"; do
  case "$f" in *[[:space:]]*) die "runtime file path has blanks: '$f' (give it relative to a directory without blanks, e.g. the repository root)";; esac
done
RUNTIME_FILES="$*"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/make-stick.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

# ---------------------------------------------------------------- gate 1: the volume
[ "$(uname -s)" = Darwin ] || die "this script needs macOS (diskutil)"
[ -d "$VOL" ] || die "not a directory: $VOL"
VOL=$(cd "$VOL" && pwd -P)
diskutil info -plist "$VOL" > "$TMP/vol.plist" 2>/dev/null || die "diskutil cannot describe $VOL (is it a mounted volume?)"
pb() { /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true; }
MP=$(pb "$TMP/vol.plist" MountPoint)
[ "$MP" = "$VOL" ] || die "$VOL is not the top of a mounted volume (mount point is '${MP:-none}')"
DEV=$(pb "$TMP/vol.plist" DeviceIdentifier)
WHOLE=$(pb "$TMP/vol.plist" ParentWholeDisk)
FSTYPE=$(pb "$TMP/vol.plist" FilesystemType)
FSNAME=$(pb "$TMP/vol.plist" FilesystemName)
INTERNAL=$(pb "$TMP/vol.plist" Internal)
REMOVABLE=$(pb "$TMP/vol.plist" RemovableMediaOrExternalDevice)
WRITABLE=$(pb "$TMP/vol.plist" WritableVolume)
[ -n "$DEV" ] && [ -n "$WHOLE" ] || die "could not read the device of $VOL from diskutil"

diskutil info -plist "$WHOLE" > "$TMP/whole.plist" 2>/dev/null || die "diskutil cannot describe $WHOLE"
CONTENT=$(pb "$TMP/whole.plist" Content)
VIRTUAL=$(pb "$TMP/whole.plist" VirtualOrPhysical)
BUS=$(pb "$TMP/whole.plist" BusProtocol)
WINTERNAL=$(pb "$TMP/whole.plist" Internal)
TEST_OVERRIDE=
if [ "${P2000_STICK_TEST_ALLOW_IMAGE:-}" = 1 ]; then
  TEST_OVERRIDE=1
  say "WARNING: P2000_STICK_TEST_ALLOW_IMAGE=1 (test only): internal/removable/virtual gates are skipped"
fi
if [ -z "$TEST_OVERRIDE" ]; then
  [ "$INTERNAL" = false ] && [ "$WINTERNAL" != true ] || die "$VOL ($DEV) is on an internal disk; refusing"
  [ "$REMOVABLE" = true ] || die "$VOL ($DEV) is not an external/removable device; refusing"
  [ "$VIRTUAL" != Virtual ] && [ "$BUS" != "Disk Image" ] || die "$VOL ($DEV) is a disk image / virtual device; refusing"
  [ "$BUS" = USB ] || say "note: bus protocol of /dev/$WHOLE is '${BUS:-unknown}', not USB"
fi
[ "$FSTYPE" = msdos ] || die "$VOL is '$FSNAME' (type ${FSTYPE:-unknown}), not FAT32; refusing (this script never formats)"
case "$FSNAME" in *FAT32*) ;; *) die "$VOL is '$FSNAME', not FAT32 (FAT12/16 and exFAT are not accepted); refusing";; esac
[ "$WRITABLE" = true ] || die "$VOL is mounted read-only"
case "$DEV" in "${WHOLE}"s1) ;; *) die "$VOL is $DEV; the updater reads partition 1 of an MBR stick (${WHOLE}s1)";; esac
[ "$CONTENT" = FDisk_partition_scheme ] || die "$WHOLE has partition scheme '${CONTENT:-none}', not MBR (FDisk_partition_scheme); refusing"
say "volume $VOL = /dev/$DEV, FAT32 on MBR disk /dev/$WHOLE, MBR/FAT32 gates passed${TEST_OVERRIDE:+ (internal/removable/virtual gates SKIPPED, test override)}"

# ---------------------------------------------------------------- gate 2: the payload
HERE=$(cd "$(dirname "$0")" && pwd)
CHECK_UBI=$HERE/../rootfs-nand/check-ubi.py
BOOTLOGO_TOOL=$HERE/../branding/make-bootlogo.py
PART_LOGO=524288                    # mtd8 (512 KiB); U-Boot writes the file size without a check
PAYLOAD_LOGO=
if [ "$LOGOMODE" = 1 ]; then
  command -v python3 > /dev/null || die "python3 is needed for the boot logo checks"
  [ -f "$BOOTLOGO_TOOL" ] || die "branding/make-bootlogo.py not found"
  if [ "$MODE" = logo-stock ]; then
    python3 -I "$BOOTLOGO_TOOL" extract-stock "$SRC_LOGO" "$TMP/bootlogo" > "$TMP/logo.txt" 2>&1 || die "$(cat "$TMP/logo.txt")"
    say "$(cat "$TMP/logo.txt")"
  else
    cp "$SRC_LOGO" "$TMP/bootlogo"
  fi
  PAYLOAD_LOGO=$TMP/bootlogo
  L_SIZE=$(fsize "$PAYLOAD_LOGO")
  [ "$L_SIZE" -gt 0 ] && [ "$L_SIZE" -le "$PART_LOGO" ] || die "boot logo is $L_SIZE bytes; the bootlogo partition holds $PART_LOGO (U-Boot would write on into bootanimation)"
  [ "$(dd if="$PAYLOAD_LOGO" bs=1 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')" = ffd8 ] || die "boot logo does not start with FF D8 (JPEG SOI): U-Boot would show nothing"
  python3 -I "$BOOTLOGO_TOOL" check "$PAYLOAD_LOGO" > "$TMP/logo-check.txt" 2>&1 ||
    { grep '^FAIL' "$TMP/logo-check.txt" >&2; die "$SRC_LOGO is not in the form U-Boot decodes (branding/make-bootlogo.py check, above)"; }
  say "boot logo: $(sed -n 's/^file:  //p' "$TMP/logo-check.txt"); make-bootlogo.py check passed"
elif [ "$MODE" = install ] || [ "$MODE" = install-root ]; then
  K_SIZE=$(fsize "$SRC_KERNEL")
  [ "$K_SIZE" -le "$KERNEL_MAX" ] || die "$SRC_KERNEL is $K_SIZE bytes; the limit is $KERNEL_MAX (0x3E0000). The updater does not check the partition size and a larger file overwrites the rootfs"
  [ "$K_SIZE" -gt 0 ] || die "$SRC_KERNEL is empty"
  MAGIC=$(dd if="$SRC_KERNEL" bs=1 skip=36 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n')
  [ "$MAGIC" = 18286f01 ] || die "$SRC_KERNEL has no ARM zImage magic 0x016F2818 at offset 0x24 (found bytes ${MAGIC:-none}, expected 18 28 6f 01)"
  PAYLOAD_KERNEL=$SRC_KERNEL
else
  ZIP=${P2000_STOCK_ZIP:-}
  [ -n "$ZIP" ] && [ -f "$ZIP" ] || die "the vendor package $STOCK_NAME is not part of this repository: set P2000_STOCK_ZIP=/path/to/your copy"
  unzip -p "$ZIP" zImage > "$TMP/zImage" 2>/dev/null || die "cannot extract zImage from $ZIP"
  [ "$(fsize "$TMP/zImage")" = "$STOCK_SIZE" ] || die "stock zImage from $ZIP is $(fsize "$TMP/zImage") bytes, expected $STOCK_SIZE"
  [ "$(sha "$TMP/zImage")" = "$STOCK_SHA" ] || die "stock zImage from $ZIP has SHA-256 $(sha "$TMP/zImage"), expected $STOCK_SHA"
  PAYLOAD_KERNEL=$TMP/zImage
  say "stock kernel from $ZIP verified ($STOCK_SIZE bytes, SHA-256 $STOCK_SHA)"
fi

# the root image (root modes): U-Boot writes it raw over mtd6 after erasing all of mtd6
PAYLOAD_ROOT=
if [ "$ROOTMODE" = 1 ]; then
  command -v python3 > /dev/null || die "python3 is needed for the root image checks"
  [ -f "$CHECK_UBI" ] || die "rootfs-nand/check-ubi.py not found next to this script"
  # the geometry reference is check-ubi.py's recorded stock geometry; a vendor package the
  # user supplies (P2000_STOCK_ZIP) is read as a cross-check only
  STOCK_ARG=
  SZIP=${P2000_STOCK_ZIP:-}
  if [ -n "$SZIP" ]; then
    [ -f "$SZIP" ] || die "P2000_STOCK_ZIP=$SZIP not found"
    mkdir -p "$TMP/vendor" && unzip -p "$SZIP" rootfs.img > "$TMP/vendor/rootfs.img" 2>/dev/null || die "cannot extract rootfs.img from $SZIP"
    STOCK_ARG="--stock $TMP/vendor/rootfs.img"
  fi
fi
if [ "$MODE" = install-root ]; then
  # the kernel's appended device tree: its id, and its own zImage hash (a damaged or
  # re-assembled file fails here)
  python3 -I - "$SRC_KERNEL" > "$TMP/kid" 2> "$TMP/kid.err" <<'PY' || die "$SRC_KERNEL: $(cat "$TMP/kid.err")"
import hashlib, struct, sys
d = open(sys.argv[1], "rb").read()
o = d.rfind(b"\xd0\x0d\xfe\xed", max(0, len(d) - 262144))
while o >= 0 and struct.unpack(">I", d[o + 4:o + 8])[0] != len(d) - o:
    o = d.rfind(b"\xd0\x0d\xfe\xed", max(0, len(d) - 262144), o)
if o < 0:
    sys.exit("no device tree appended at the end of the file")
dtb = d[o:]
off_struct, off_str = struct.unpack(">II", dtb[8:16])
props, depth, p = {}, 0, off_struct
while True:
    tag = struct.unpack(">I", dtb[p:p + 4])[0]; p += 4
    if tag == 1:
        e = dtb.index(b"\0", p); p = (e + 4) & ~3; depth += 1
    elif tag == 2:
        depth -= 1
    elif tag == 3:
        ln, no = struct.unpack(">II", dtb[p:p + 8]); p += 8
        name = dtb[off_str + no:dtb.index(b"\0", off_str + no)].decode()
        if depth == 1:
            props[name] = dtb[p:p + ln].rstrip(b"\0").decode("ascii", "replace")
        p = (p + ln + 3) & ~3
    elif tag == 4:
        continue
    else:
        break
kid, zs = props.get("p2000,kernel-id", ""), props.get("p2000,zimage-sha256", "")
if len(kid) != 64 or any(c not in "0123456789abcdef" for c in kid):
    sys.exit("no p2000,kernel-id in its device tree: not a NAND install kernel (install/build.sh NAND=1)")
if hashlib.sha256(d[:o]).hexdigest() != zs:
    sys.exit("the zImage proper does not have the SHA-256 its device tree names (p2000,zimage-sha256): damaged or re-assembled")
print(kid)
PY
  KID=$(cat "$TMP/kid")
  say "kernel: NAND install kernel, id $KID, zImage hash matches its device tree"
  PAYLOAD_ROOT=$SRC_ROOT
  ROOT_PEBS=$OWN_ROOT_PEBS ROOT_VOL_MAX=$OWN_ROOT_VOL_MAX
  python3 -I "$CHECK_UBI" "$SRC_ROOT" $STOCK_ARG --volume rootfs --kmod-id "$KID" --max-pebs "$OWN_ROOT_PEBS" --json "$TMP/ubi.json" > "$TMP/ubi.txt" 2>&1 ||
    { grep -E '^(FAIL|FAILED)' "$TMP/ubi.txt" >&2; die "$SRC_ROOT does not pass rootfs-nand/check-ubi.py (above)"; }
elif [ "$MODE" = recovery-root ]; then
  UZIP=${P2000_UNIT_ROOT_ZIP:-}
  [ -n "$UZIP" ] && [ -f "$UZIP" ] || die "the unit's root package ($UNIT_ZIP_NAME of 2026-11-19 r10) is not part of this repository: set P2000_UNIT_ROOT_ZIP=/path/to/your copy"
  [ "$(sha "$UZIP")" = "$UNIT_ZIP_SHA" ] || die "$UZIP has SHA-256 $(sha "$UZIP"), pinned $UNIT_ZIP_SHA"
  unzip -p "$UZIP" rootfs.img > "$TMP/rootfs.img" 2>/dev/null || die "cannot extract rootfs.img from $UZIP"
  [ "$(fsize "$TMP/rootfs.img")" = "$UNIT_ROOT_SIZE" ] && [ "$(sha "$TMP/rootfs.img")" = "$UNIT_ROOT_SHA" ] ||
    die "rootfs.img in $UZIP is not the pinned one ($UNIT_ROOT_SIZE bytes, SHA-256 $UNIT_ROOT_SHA)"
  mkdir -p "$TMP/msn"
  for e in $UNIT_MSN; do
    n=${e%%:*} h=${e#*:}
    unzip -p "$UZIP" "msn_factory_configs/$n" > "$TMP/msn/$n" 2>/dev/null && [ "$(sha "$TMP/msn/$n")" = "$h" ] ||
      die "msn_factory_configs/$n in $UZIP is not the pinned file"
  done
  PAYLOAD_ROOT=$TMP/rootfs.img
  python3 -I "$CHECK_UBI" "$PAYLOAD_ROOT" $STOCK_ARG --json "$TMP/ubi.json" > "$TMP/ubi.txt" 2>&1 ||
    { grep -E '^(FAIL|FAILED)' "$TMP/ubi.txt" >&2; die "the unit's rootfs.img does not pass rootfs-nand/check-ubi.py (above)"; }
  say "unit root from $UZIP verified (rootfs.img $UNIT_ROOT_SIZE bytes, SHA-256 $UNIT_ROOT_SHA; msn_factory_configs pinned)"
fi
if [ "$ROOTMODE" = 1 ]; then
  # fits mtd6: the file (U-Boot does not check it) and the volume with UBI's 4 + 20 PEBs
  python3 -I - "$TMP/ubi.json" "$ROOT_PEBS" "$ROOT_VOL_MAX" "$PEB" "$MODE" > "$TMP/fit" 2>&1 <<'PY' || die "$(cat "$TMP/fit")"
import json, sys
j = json.load(open(sys.argv[1])); pebs, vmax, peb, mode = int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
v = j["volumes"].get("rootfs")
if j["failed"] or v is None or len(j["volumes"]) != 1:
    sys.exit("root image: check-ubi.py failed or no single volume 'rootfs'")
if j["bytes"] % peb or j["pebs"] > pebs:
    sys.exit("root image is %d bytes = %.1f PEBs; the limit is %d (%s)" % (j["bytes"], j["bytes"] / peb, pebs,
             "our root's cap: the last 160 PEBs of mtd6 are p2000-addon" if mode == "install-root" else "mtd6: U-Boot would write into userdata"))
if mode == "install-root" and (v["type"] != "static" or v["reserved"] > vmax):
    sys.exit("root image volume: %s, %d PEBs reserved; needs static and at most %d" % (v["type"], v["reserved"], vmax))
print("root image: %d bytes = %d of %d PEBs; volume 'rootfs' %s, %d PEBs reserved%s"
      % (j["bytes"], j["pebs"], pebs, v["type"], v["reserved"], " (limit %d)" % vmax if mode == "install-root" else ""))
PY
  say "$(cat "$TMP/fit")"
fi

# update: exactly "kernel\r\n" (root modes: "kernel\r\nfilesystem\r\n"), never any other token
ALLOWED=kernel
if [ "$LOGOMODE" = 1 ]; then
  printf 'bootlogo\r\n' > "$TMP/update"; UPD_SIZE=10 ALLOWED=bootlogo
elif [ "$ROOTMODE" = 1 ]; then
  printf 'kernel\r\nfilesystem\r\n' > "$TMP/update"; UPD_SIZE=20 ALLOWED="kernel filesystem"
else
  printf 'kernel\r\n' > "$TMP/update"; UPD_SIZE=8
fi
[ "$(fsize "$TMP/update")" = "$UPD_SIZE" ] || die "internal error: update is not $UPD_SIZE bytes"
for t in $FORBIDDEN_TOKENS; do
  case " $ALLOWED " in *" $t "*) continue;; esac
  if grep -qi "$t" "$TMP/update"; then die "internal error: update mentions forbidden token $t"; fi
done

# runtime files: regular files, unique names, no name that an updater token would load
RT_NAMES=""
for f in $RUNTIME_FILES; do
  [ -f "$f" ] || die "runtime file not found: $f"
  b=$(basename "$f"); lb=$(lower "$b")
  case "$lb" in
    zimage|update|update.done|._*|.ds_store) die "runtime file name '$b' is reserved";;
    p2000-carry.cpio) die "p2000-carry.cpio is per-unit private material; this script never writes it";;
  esac
  for tf in $TOKEN_FILES; do
    [ "$lb" != "$tf" ] || die "runtime file '$b' has the name of an updater payload file; refusing"
  done
  case " $RT_NAMES " in *" $lb "*) die "two runtime files named '$b'";; esac
  RT_NAMES="$RT_NAMES $lb"
done

# ---------------------------------------------------------------- gate 3: what is on the stick
find_ci() { # name -> prints the real name of a root entry equal to $1 ignoring case
  want=$(lower "$1")
  for e in "$VOL"/* "$VOL"/.[!.]*; do
    [ -e "$e" ] || continue
    [ "$(lower "$(basename "$e")")" = "$want" ] && { basename "$e"; return 0; }
  done
  return 1
}
describe() { printf '%s (%s bytes, SHA-256 %s)' "$1" "$(fsize "$VOL/$1")" "$(sha "$VOL/$1")"; }

EXIST=""
EXIST_NAMES="zImage update"
[ "$LOGOMODE" = 0 ] || EXIST_NAMES="update bootlogo"
for n in $EXIST_NAMES; do
  if real=$(find_ci "$n"); then
    say "already on the stick: $(describe "$real")"
    EXIST="$EXIST $n"
  fi
done
if real=$(find_ci update); then
  # which tokens would the existing update select? U-Boot reads the first 200 bytes
  head -c 200 "$VOL/$real" > "$TMP/old-update"
  OLDTOK=""
  for t in kernel $FORBIDDEN_TOKENS; do
    grep -qa "$t" "$TMP/old-update" && OLDTOK="$OLDTOK $t"
  done
  say "existing update would select:${OLDTOK:- (no token)}"
  OTHERTOK=
  for t in $OLDTOK; do
    case " $ALLOWED " in *" $t "*) ;; *) OTHERTOK="$OTHERTOK $t";; esac
  done
  if [ -n "$OTHERTOK" ] && [ "$FORCE" = 0 ]; then
    die "the stick's existing update selects other partitions ($OTHERTOK); remove it or use --force to replace it with a '$ALLOWED' update"
  fi
fi
STRAY=""
for tf in $TOKEN_FILES; do
  [ "$ROOTMODE" = 1 ] && [ "$tf" = rootfs.img ] && continue
  [ "$LOGOMODE" = 1 ] && [ "$tf" = bootlogo ] && continue
  real=$(find_ci "$tf") && STRAY="$STRAY $real"
done
if [ "$ROOTMODE" = 1 ] && real=$(find_ci rootfs.img); then
  say "already on the stick: $(describe "$real")"
  EXIST="$EXIST rootfs.img"
fi
if [ "$MODE" = install-root ] && real=$(find_ci p2000-nand-root.off); then
  [ "$FORCE" = 1 ] || die "the stick holds $real: after the flash the unit would boot the stick root, not the new NAND root; remove it (or --force)"
  say "note: $real on the stick (--force): the stick root will be used, not the NAND root"
fi
if [ "$MODE" = install-root ] && real=$(find_ci p2000-carry.cpio); then
  say "note: the stick holds $real; it overrides the carry built from userdata and the root image (cold-start-credentials.md)"
fi
if [ -n "$STRAY" ]; then
  say "files named for other updater tokens on the stick:$STRAY"
  [ "$FORCE" = 1 ] || die "remove those files (an old or edited update could flash them), or use --force; this script never deletes them"
fi
if [ -n "$EXIST" ] && [ "$FORCE" = 0 ]; then
  die "$(echo $EXIST | tr ' ' '/') already on the stick (shown above); use --force to overwrite"
fi

# ---------------------------------------------------------------- gate 4: kernel and modules image
# The install build writes the SHA-256 of its p2000-modules.sqsh into the zImage's appended
# device tree; the hash, as text, is in the image's last bytes.
if [ "$MODE" = install ] && tail -c 65536 "$SRC_KERNEL" | LC_ALL=C tr '\000' '\n' | grep -q '^p2000,modules-sha256$'; then
  zhas() { tail -c 65536 "$SRC_KERNEL" | LC_ALL=C tr '\000' '\n' | grep -qF "$1"; }
  MODS_SRC=
  for f in $RUNTIME_FILES; do
    if [ "$(lower "$(basename "$f")")" = p2000-modules.sqsh ]; then MODS_SRC=$f; fi
  done
  if [ -n "$MODS_SRC" ]; then
    zhas "$(sha "$MODS_SRC")" || die "$MODS_SRC (SHA-256 $(sha "$MODS_SRC")) is not the p2000-modules.sqsh built with $SRC_KERNEL; use the one from the same build"
    say "p2000-modules.sqsh matches the zImage (same build)"
  elif real=$(find_ci p2000-modules.sqsh); then
    zhas "$(sha "$VOL/$real")" || die "the stick's $real is not the one built with $SRC_KERNEL; pass the matching p2000-modules.sqsh as a runtime file"
    say "the stick's $real matches the zImage (same build); kept"
  else
    die "$SRC_KERNEL needs the p2000-modules.sqsh from its build (kernel-boot/build/k612/install/); pass it as a runtime file"
  fi
fi

# free space
if [ "$LOGOMODE" = 1 ]; then NEED=$(( $(fsize "$PAYLOAD_LOGO") + UPD_SIZE )); else NEED=$(( $(fsize "$PAYLOAD_KERNEL") + UPD_SIZE )); fi
[ -z "$PAYLOAD_ROOT" ] || NEED=$((NEED + $(fsize "$PAYLOAD_ROOT")))
for f in $RUNTIME_FILES; do NEED=$((NEED + $(fsize "$f"))); done
FREE=$(( $(df -k "$VOL" | awk 'NR==2{print $4}') * 1024 ))
[ "$FREE" -gt "$NEED" ] || say "note: only $FREE bytes free; files being replaced may free more (need up to $NEED)"

# ---------------------------------------------------------------- plan
say "plan ($MODE):"
if [ "$LOGOMODE" = 1 ]; then
  echo "  $VOL/bootlogo <- $SRC_LOGO ($(fsize "$PAYLOAD_LOGO") bytes, SHA-256 $(sha "$PAYLOAD_LOGO"))"
  echo "  $VOL/update   <- 'bootlogo' CR LF (10 bytes, SHA-256 $(sha "$TMP/update"))"
else
echo "  $VOL/zImage   <- $PAYLOAD_KERNEL ($(fsize "$PAYLOAD_KERNEL") bytes, SHA-256 $(sha "$PAYLOAD_KERNEL"))"
fi
if [ "$LOGOMODE" = 1 ]; then :
elif [ "$ROOTMODE" = 1 ]; then
  echo "  $VOL/rootfs.img <- $PAYLOAD_ROOT ($(fsize "$PAYLOAD_ROOT") bytes, SHA-256 $(sha "$PAYLOAD_ROOT"))"
  echo "  $VOL/update   <- 'kernel' CR LF 'filesystem' CR LF (20 bytes, SHA-256 $(sha "$TMP/update"))"
else
  echo "  $VOL/update   <- 'kernel' CR LF (8 bytes, SHA-256 $(sha "$TMP/update"))"
fi
if [ "$MODE" = recovery-root ]; then
  for e in $UNIT_MSN; do n=${e%%:*}; echo "  $VOL/msn_factory_configs/$n <- the r10 package ($(fsize "$TMP/msn/$n") bytes, SHA-256 ${e#*:})"; done
fi
for f in $RUNTIME_FILES; do
  echo "  $VOL/$(basename "$f") <- $f ($(fsize "$f") bytes, SHA-256 $(sha "$f"))"
done
if [ "$DRY" = 1 ]; then
  say "dry run: all checks passed, nothing written"
  exit 0
fi

# ---------------------------------------------------------------- write
# a real existing name with different case must be replaced under that name, not duplicated
put() { # src logical-name
  real=$(find_ci "$2" || true)
  [ -n "$real" ] || real=$2
  cp "$1" "$VOL/$real"
}
if [ "$LOGOMODE" = 1 ]; then put "$PAYLOAD_LOGO" bootlogo; else put "$PAYLOAD_KERNEL" zImage; fi
[ -z "$PAYLOAD_ROOT" ] || put "$PAYLOAD_ROOT" rootfs.img
if [ "$MODE" = recovery-root ]; then
  md=$(find_ci msn_factory_configs || true); [ -n "$md" ] || md=msn_factory_configs
  mkdir -p "$VOL/$md"
  for e in $UNIT_MSN; do n=${e%%:*}; cp "$TMP/msn/$n" "$VOL/$md/$n"; rm -f "$VOL/$md/._$n"; done
fi
put "$TMP/update" update
for f in $RUNTIME_FILES; do put "$f" "$(basename "$f")"; done
# macOS may add AppleDouble sidecars on FAT; remove the ones for names written here
for n in zImage update rootfs.img bootlogo $(for f in $RUNTIME_FILES; do basename "$f"; done); do
  rm -f "$VOL/._$n"
done
sync
sleep 1
sync

# ---------------------------------------------------------------- verify
BAD=0
check() { # src logical-name
  real=$(find_ci "$2" || true)
  if [ -z "$real" ]; then echo "  MISSING $2"; BAD=1; return; fi
  want=$(sha "$1"); got=$(sha "$VOL/$real")
  if [ "$want" = "$got" ] && [ "$(fsize "$1")" = "$(fsize "$VOL/$real")" ]; then
    echo "  ok  $real  $(fsize "$VOL/$real") bytes  $got"
  else
    echo "  MISMATCH $real: wanted $want, read $got"; BAD=1
  fi
}
say "verifying (re-read from the volume):"
if [ "$LOGOMODE" = 1 ]; then check "$PAYLOAD_LOGO" bootlogo; else check "$PAYLOAD_KERNEL" zImage; fi
[ -z "$PAYLOAD_ROOT" ] || check "$PAYLOAD_ROOT" rootfs.img
if [ "$MODE" = recovery-root ]; then
  for e in $UNIT_MSN; do
    n=${e%%:*} f=$VOL/$md/${e%%:*}
    if [ -f "$f" ] && [ "$(sha "$f")" = "${e#*:}" ]; then echo "  ok  $md/$n  $(fsize "$f") bytes  ${e#*:}"; else echo "  MISMATCH $md/$n"; BAD=1; fi
  done
fi
for f in $RUNTIME_FILES; do check "$f" "$(basename "$f")"; done
[ "$BAD" = 0 ] || die "verification FAILED; do not use this stick"
[ "$(fsize "$VOL/$(find_ci update)")" = "$UPD_SIZE" ] || die "update on the stick is not $UPD_SIZE bytes"
say "done ($MODE). The stick is NOT ejected; when ready:  diskutil eject /dev/$WHOLE"
if [ "$LOGOMODE" = 1 ]; then
  say "reminder: a cold start (full power off, not reverse) rewrites the bootlogo partition (512 KiB) on EVERY power-on while update is present; nothing renames a bootlogo update: take the stick out (or delete update) after the first start. Proof of the write: fw_printenv bootlogo_size = $(printf '0x%x' "$(fsize "$PAYLOAD_LOGO")")."
elif [ "$ROOTMODE" = 1 ]; then
  say "reminder: cold start (full power off, not reverse) flashes the kernel AND the whole root partition on EVERY power-on while update is present."
  if [ "$MODE" = recovery-root ]; then
    say "the stock system never renames update: take the stick out as soon as the stock system is up."
  else
    say "the NAND kernel renames update to update.done once the NAND root in use is this rootfs.img."
  fi
else
  say "reminder: cold start (full power off, not reverse) flashes the kernel on EVERY power-on while update is present."
fi
