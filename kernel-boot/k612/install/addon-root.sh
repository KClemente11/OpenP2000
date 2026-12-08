# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# addon-root.sh (NAND-ROOT install kernel, /lib/p2000/addon-root.sh): the
# addon partition as an extra overlay lower layer above the NAND root
# (research/ota-updates.md, option A3 and "Implementation (offline)").
# Defines functions only. Sourced, and addon_root_up called, by ONE line in
# install/nand-root.sh's nand_root_up, right after the plain overlay is
# mounted on /newroot and before /dev, /proc, ... are bound into it:
#
#   [ -f /lib/p2000/addon-root.sh ] && . /lib/p2000/addon-root.sh && addon_root_up
#
# addon_root_up never fails the root: on any refusal /newroot stays the
# plain overlay (RAM upper layer over /r/ro) and the reason is logged.
#
# The addon is used only when ALL of these hold:
#   - the root image carries the owner's public key /etc/openp2000/ota-pubkey.ed25519
#     (rootfs-nand/build.sh OTA_PUBKEY=; without it nothing here runs at all);
#   - no p2000-addon.off on the stick and no /etc/openp2000/addon.disable in the root;
#   - the NAND driver split rootfs (MTD partition p2000-addon exists);
#   - p2000-ota check (attaches it READ-ONLY as ubi3): one static volume
#     p2000-addon, its update complete (no update marker: an install cut by a
#     power loss is refused), the trailer valid, the manifest signed with the
#     root's key, version >= the root's /etc/openp2000/ota-version, kernel id =
#     this kernel, the root has this kernel's module tree;
#   - the failure counter is below ADDON_MAX_FAILS (below);
#   - the squashfs mounts and holds only directories, regular files and
#     symbolic links below opt/openp2000, usr/share/openp2000, usr/lib/openp2000
#     (no device nodes: no overlay whiteouts can hide root files).
# Then /newroot is remounted with lowerdir=/r/addon:/r/ro (the addon's files
# win over the root's), the same RAM upper and work directories.
#
# Installing from a stick at boot (the only time the volume is not in use):
# p2000-addon.pkg AND the opt-in p2000-addon-flash.on on the stick (and no
# p2000-addon.off): p2000-ota install --switch, which switches the driver's
# addon_write on for the write and off again, writes only after the package
# verified, and does nothing when the same package is installed already.
#
# Failure counter (minimal): only with the flash state (p2000-state, mounted
# read-write at /r/state by state_flash_up). Before the overlay is built, the
# counter openmmi-addon/boots ("VERSION COUNT") is read from p2000-state
# attached READ-ONLY as ubi4 (UBIFS -o ro; the state's write switch is still
# off at this point) and detached again. COUNT >= ADDON_MAX_FAILS for the
# installed version: the addon is skipped (the plain root boots) until the
# file is removed or another version is installed. When the addon is used, a
# background watcher waits for the flash state, adds 1 for this boot, and
# sets it back to 0 once "running" is reached: the autostart finished
# ("done" in /run/p2000-autostart.status) and ADDON_RUNNING_S seconds later
# openp2000-ui (if the autostart started it) and livi-core (if started) are
# still alive. Without a flash state there is no counter (logged); the stick
# file p2000-addon.off is then the way back.

# ---- PARAMETERS ---------------------------------------------------------------
ADDON_MTD=${ADDON_MTD:-p2000-addon}
ADDON_UBI=${ADDON_UBI:-3}
ADDON_DIR=${ADDON_DIR:-/r/addon}
ADDON_RO=${ADDON_RO:-/r/ro}
ADDON_RW=${ADDON_RW:-/r/rw}
ADDON_NEWROOT=${ADDON_NEWROOT:-/newroot}
ADDON_STICK=${ADDON_STICK:-/mnt}
ADDON_TOOL=${ADDON_TOOL:-/bin/p2000-ota}
ADDON_SWITCH=${ADDON_SWITCH:-/sys/module/ark_nand_ro/parameters/addon_write}
ADDON_KEY=etc/openp2000/ota-pubkey.ed25519
ADDON_DISABLE=etc/openp2000/addon.disable
ADDON_PATHS="opt/openp2000 usr/share/openp2000 usr/lib/openp2000"
ADDON_SRC=${ADDON_SRC:-/run/p2000-addon.src}
ADDON_MAX_FAILS=${ADDON_MAX_FAILS:-3}
ADDON_RUNNING_S=${ADDON_RUNNING_S:-30}
ADDON_WATCH_MAX_S=${ADDON_WATCH_MAX_S:-600}
ADDON_STATE_WAIT_S=${ADDON_STATE_WAIT_S:-180}
ADDON_STATUS=${ADDON_STATUS:-/run/p2000-autostart.status}
ADDON_STATE_MTD=${ADDON_STATE_MTD:-p2000-state}
ADDON_STATE_VOL=${ADDON_STATE_VOL:-p2000-state}
ADDON_STATE_DIR=${ADDON_STATE_DIR:-${NAND_STATE_FLASH_DIR:-/r/state}}
ADDON_PEEK_UBI=${ADDON_PEEK_UBI:-4}
ADDON_PEEK_DIR=${ADDON_PEEK_DIR:-/r/addon-peek}
# (a path in the flash state: it keeps its pre-OpenP2000 name; the rename moves no state but
# nand-root.sh NAND_STATE_RENAMED)
ADDON_COUNT=openmmi-addon/boots
ADDON_SYS_MTD=${ADDON_SYS_MTD:-${NAND_SYS_MTD:-/sys/class/mtd}}
# ---------------------------------------------------------------------------------

addon_src=	# "addon" once the overlay uses it
addon_why=	# why not
addon_version=
addon_block=

addon_say() { say "addon: $*"; }

addon_mtd_present() {
	for d in "$ADDON_SYS_MTD"/mtd[0-9]*; do
		case ${d##*/} in *ro) continue ;; esac
		c=; read -r c 2>/dev/null < "$d/name"
		[ "$c" = "$1" ] && return 0
	done
	return 1
}

# the tool, its output lines logged; sets addon_out and addon_rc
addon_tool() {
	addon_out=$("$ADDON_TOOL" "$@" 2>&1)
	addon_rc=$?
	printf '%s\n' "$addon_out" | while IFS= read -r l; do [ -n "$l" ] && say "$l"; done
	return $addon_rc
}

# the stick's package, with the stick's opt-in only
addon_stick_install() {
	[ -n "${dir:-}" ] && [ -f "$ADDON_STICK/p2000-addon-flash.on" ] && [ -f "$ADDON_STICK/p2000-addon.pkg" ] || return 0
	addon_say "installing p2000-addon.pkg from the stick (opt-in: p2000-addon-flash.on)"
	addon_tool --root "$ADDON_RO" --ubi "$ADDON_UBI" install --switch "$ADDON_STICK/p2000-addon.pkg"
	r=$addon_rc
	# the tool switches writing off itself; once more, in case it was killed
	[ -w "$ADDON_SWITCH" ] && echo 0 > "$ADDON_SWITCH" 2>/dev/null
	addon_say "install from the stick: exit $r"
	return 0
}

# the counter in p2000-state for $addon_version: prints COUNT, or nothing without a flash state
addon_fails_read() {
	addon_mtd_present "$ADDON_STATE_MTD" || return 0
	"$ADDON_TOOL" --ubi "$ADDON_PEEK_UBI" attach-ro "$ADDON_STATE_MTD" > /dev/null 2>&1 || return 0
	mkdir -p "$ADDON_PEEK_DIR"
	c=
	if mount -t ubifs -o ro "ubi$ADDON_PEEK_UBI:$ADDON_STATE_VOL" "$ADDON_PEEK_DIR" 2>/dev/null; then
		v=; n=
		[ -f "$ADDON_PEEK_DIR/$ADDON_COUNT" ] && read -r v n < "$ADDON_PEEK_DIR/$ADDON_COUNT"
		c=0
		[ "$v" = "$addon_version" ] && case $n in ''|*[!0-9]*) ;; *) c=$n ;; esac
		umount "$ADDON_PEEK_DIR"
	fi
	"$ADDON_TOOL" --ubi "$ADDON_PEEK_UBI" detach-ubi > /dev/null 2>&1
	echo "$c"
}

# every entry of the mounted addon: a directory on the way to an allowed
# prefix, or a directory, regular file or symbolic link below one
addon_paths_ok() {
	bad=$(find "$1" -type c -o -type b -o -type p -o -type s 2>/dev/null | head -n 1)
	[ -z "$bad" ] || { addon_why="special file ${bad#"$1"/} in the addon (no device nodes or whiteouts)"; return 1; }
	find "$1" 2>/dev/null | while IFS= read -r p; do
		[ "$p" = "$1" ] && continue
		r=${p#"$1"/}
		ok=
		for a in $ADDON_PATHS; do
			case $r in "$a"/*) ok=1 ;; esac
			case $a/ in "$r"/*) [ -d "$p" ] && [ ! -L "$p" ] && ok=1 ;; esac
		done
		[ -n "$ok" ] || { echo "$r"; break; }
	done > /tmp/addon-bad-path 2>/dev/null
	r=$(head -n 1 /tmp/addon-bad-path 2>/dev/null); rm -f /tmp/addon-bad-path
	[ -z "$r" ] || { addon_why="$r is outside $ADDON_PATHS"; return 1; }
	return 0
}

addon_undo() {
	umount "$ADDON_DIR" 2>/dev/null
	"$ADDON_TOOL" --ubi "$ADDON_UBI" detach > /dev/null 2>&1
}

addon_root_up() {
	addon_src= addon_why= addon_version= addon_block=
	rm -f "$ADDON_SRC"
	if [ ! -f "$ADDON_RO/$ADDON_KEY" ]; then
		addon_why="no OTA public key in the root (/$ADDON_KEY)"
	elif [ -n "${dir:-}" ] && [ -e "$ADDON_STICK/p2000-addon.off" ]; then
		addon_why="p2000-addon.off on the stick"
	elif [ -e "$ADDON_RO/$ADDON_DISABLE" ]; then
		addon_why="/$ADDON_DISABLE in the root"
	elif [ ! -x "$ADDON_TOOL" ]; then
		addon_why="no $ADDON_TOOL"
	elif ! addon_mtd_present "$ADDON_MTD"; then
		addon_why="no $ADDON_MTD partition (rootfs not split by the NAND driver)"
	fi
	if [ -n "$addon_why" ]; then addon_say "not used ($addon_why)"; return 0; fi
	addon_stick_install
	if ! addon_tool --root "$ADDON_RO" --ubi "$ADDON_UBI" check --block; then
		addon_why=$(printf '%s\n' "$addon_out" | tail -n 1)
		addon_why=${addon_why#ota: }
		addon_why=${addon_why#not used: }
		addon_say "not used (exit $addon_rc: $addon_why)"
		return 0
	fi
	l=$(printf '%s\n' "$addon_out" | grep '^ota: result ok ' | tail -n 1)
	addon_version=$(printf '%s' "$l" | sed -n 's/.* version=\([0-9]*\).*/\1/p')
	addon_block=$(printf '%s' "$l" | sed -n 's/.* block=\([^ ]*\).*/\1/p')
	if [ -z "$addon_version" ] || [ ! -b "$addon_block" ]; then
		addon_why="p2000-ota check gave no version or block device"
		addon_say "not used ($addon_why)"; addon_undo; return 0
	fi
	counter=1
	n=$(addon_fails_read)
	if [ -z "$n" ]; then
		counter=
		addon_say "no failure counter (no flash state to read it from)"
	elif [ "$n" -ge "$ADDON_MAX_FAILS" ]; then
		addon_why="skipped: $n boots with addon version $addon_version did not reach running (remove $ADDON_COUNT in the flash state, or install another version, to try again)"
		addon_say "not used ($addon_why)"; addon_undo; return 0
	fi
	mkdir -p "$ADDON_DIR"
	if ! mount -t squashfs -o ro "$addon_block" "$ADDON_DIR"; then
		addon_why="mounting $addon_block FAILED"; addon_say "not used ($addon_why)"; addon_undo; return 0
	fi
	if ! addon_paths_ok "$ADDON_DIR"; then
		addon_say "not used ($addon_why)"; addon_undo; return 0
	fi
	# /newroot: nothing is open in it yet (nand_root_up binds /dev, /proc, ... after this)
	if ! umount "$ADDON_NEWROOT"; then
		addon_why="cannot unmount the plain overlay"; addon_say "not used ($addon_why)"; addon_undo; return 0
	fi
	if mount -t overlay -o "lowerdir=$ADDON_DIR:$ADDON_RO,upperdir=$ADDON_RW/upper,workdir=$ADDON_RW/work" overlay "$ADDON_NEWROOT"; then
		addon_src=addon
		echo "addon version $addon_version" > "$ADDON_SRC"
		addon_say "version $addon_version in use: $addon_block at $ADDON_DIR, overlay lowerdir=$ADDON_DIR:$ADDON_RO${counter:+ (failure counter $n of $ADDON_MAX_FAILS)}"
		[ -n "$counter" ] && { addon_watch "$addon_version" < /dev/null & }
		return 0
	fi
	addon_why="the overlay with the addon FAILED"
	mount -t overlay -o "lowerdir=$ADDON_RO,upperdir=$ADDON_RW/upper,workdir=$ADDON_RW/work" overlay "$ADDON_NEWROOT" ||
		addon_say "THE PLAIN OVERLAY FAILED TOO"
	addon_say "not used ($addon_why)"
	addon_undo
	return 0
}

# addon_watch VERSION: the background half of the failure counter
addon_watch() {
	v=$1
	f=$ADDON_STATE_DIR/$ADDON_COUNT
	i=0
	while ! grep -q " $ADDON_STATE_DIR ubifs rw" /proc/mounts; do
		[ "$i" -lt "$ADDON_STATE_WAIT_S" ] || { say "addon: no flash state mounted read-write: failure counter not kept this boot"; return 0; }
		sleep 1; i=$((i + 1))
	done
	o=; n=0
	[ -f "$f" ] && read -r o n < "$f"
	if [ "$o" = "$v" ]; then case $n in ''|*[!0-9]*) n=0 ;; esac; else n=0; fi
	mkdir -p "${f%/*}" && echo "$v $((n + 1))" > "$f.tmp" && mv "$f.tmp" "$f" && sync
	say "addon: failure counter $((n + 1)) of $ADDON_MAX_FAILS until this boot reaches running"
	i=0
	while ! grep -q '^[0-9.]* done ' "$ADDON_STATUS" 2>/dev/null; do
		[ "$i" -lt "$ADDON_WATCH_MAX_S" ] || { say "addon: the autostart did not finish: failure counter stays at $((n + 1))"; return 0; }
		sleep 1; i=$((i + 1))
	done
	sleep "$ADDON_RUNNING_S"
	alive=1
	if grep -q -E '^[0-9.]* ui (started|already running)' "$ADDON_STATUS"; then pidof openp2000-ui > /dev/null || alive=; fi
	if grep -q '^[0-9.]* livi started' "$ADDON_STATUS"; then pidof livi-core > /dev/null || alive=; fi
	if [ -n "$alive" ]; then
		echo "$v 0" > "$f.tmp" && mv "$f.tmp" "$f" && sync
		say "addon: running reached: failure counter back to 0"
	else
		say "addon: the UI or LIVI died after the autostart: failure counter stays at $((n + 1))"
	fi
}
