# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# stick-hygiene.sh (INSTALL kernel, /lib/p2000/stick-hygiene.sh): the rule
# that renames the flash stick's `update` to `update.done`, loaded as a library
# by the install init (at every stick mount, whatever the autostart switches
# say) and by the install autostart. research/install-kernel-size.md.
#
# The vendor U-Boot re-writes the kernel partition at EVERY cold start while
# `update` is on the stick. stick_hygiene renames it only if
#   - it holds exactly the token `kernel` (blanks and line ends aside, at most
#     64 bytes: U-Boot strstr()s the first 200 bytes for every partition token),
#   - and the stick's zImage is the running kernel: the SHA-256 of the zImage
#     proper that U-Boot booted is in this kernel's device tree
#     (/proc/device-tree/p2000,zimage-sha256) and in the device tree appended
#     to the stick's zImage (its last bytes). A stick zImage of another build is
#     a pending flash and keeps its `update`.
# A read-only stick is opened for the one rename and closed again, never after
# FAT errors; a write-protected one keeps the file. It prints one result line
# ("renamed to update.done", "kept (...)", "none on the stick", "failed (...)")
# and returns 1 only for "failed". No secrets, no file contents are printed.
STICK=${STICK:-/mnt}
DT_ZIMAGE_ID=/proc/device-tree/p2000,zimage-sha256

# ---- primitives (the test harnesses replace these) ------------------------------
running_zimage_id() { tr -d '\000' < "$DT_ZIMAGE_ID" 2>/dev/null; }
# NULs become line ends so that grep sees the property string whole.
stick_zimage_has() { [ -f "$STICK/zImage" ] && tail -c 65536 "$STICK/zImage" | tr '\000' '\n' | grep -qF "$1"; }
# stick_mode: rw, ro or none, from the stick's mount options
stick_mode() {
	while read -r _dev mp _fs opts _rest; do
		[ "$mp" = "$STICK" ] && { case $opts in rw,* | rw) echo rw ;; *) echo ro ;; esac; return 0; }
	done < /proc/mounts
	echo none
}
stick_remount() { mount -o "remount,$1" "$STICK"; }
fat_errors() { dmesg 2>/dev/null | grep -q 'FAT-fs .*error'; }
stick_rename() { mv -f "$STICK/update" "$STICK/update.done" && sync; }

stick_hygiene() {
	u=$STICK/update
	[ -f "$u" ] || { echo "none on the stick"; return 0; }
	n=$(wc -c < "$u"); n=$((n))
	if [ "$n" -gt 64 ] || [ "$(tr -d ' \t\r\n' < "$u")" != kernel ]; then
		echo "kept (not kernel-only)"; return 0
	fi
	id=$(running_zimage_id)
	[ -n "$id" ] || { echo "kept (this kernel has no zImage id)"; return 0; }
	stick_zimage_has "$id" || { echo "kept (the stick's zImage is not the running kernel)"; return 0; }
	if [ -e "$STICK/update.done" ] && [ ! -f "$STICK/update.done" ]; then
		echo "kept (update.done is not a file)"; return 0
	fi
	if [ "$(stick_mode)" = rw ] && stick_rename 2>/dev/null; then
		echo "renamed to update.done"; return 0
	fi
	# Read-only: init remounts the stick read-only once start-up is over (it
	# may do so between the check above and the rename).
	case $(stick_mode) in
	ro)
		if fat_errors; then echo "kept (stick read-only after FAT errors)"
		elif ! stick_remount rw 2>/dev/null; then echo "kept (stick read-only, write-protected?)"
		else
			if stick_rename 2>/dev/null; then msg="renamed to update.done (stick read-write for the rename)"; r=0
			else msg="failed (rename refused)"; r=1; fi
			stick_remount ro 2>/dev/null || { msg="failed (stick left read-write; ${msg})"; r=1; }
			echo "$msg"; return $r
		fi ;;
	rw) echo "failed (rename refused)"; return 1 ;;
	*) echo "kept (stick not mounted)" ;;
	esac
	return 0
}
