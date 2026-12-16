# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# nand-root.sh (NAND-ROOT install kernel, /lib/p2000/nand-root.sh): the root
# file system from NAND, sourced by init (install/init-nand.patch) after all
# of init's own functions, and by p2000-state for NAND_STATE_PATHS. Defines
# functions only; init calls nand_boot once and nand_tick every round.
# research/install-nand-kernel.md (2026-12-06).
#
# The kernel (install/nand.fragment) has, before init runs:
#   - registered the read-only MTD partitions (ark_nand_ro, built in; mtd6 =
#     "rootfs", MTD_WRITEABLE masked on every partition),
#   - attached UBI on mtd6 (ubi.mtd=rootfs) in read-only mode,
#   - created /dev/ubiblock0_N for the volume named by ubi.block=0,NAME.
# nand_root_up checks all of that from sysfs, mounts the squashfs read-only
# at /r/ro and builds /newroot exactly as the stick root does (same RAM
# overlay, same /dev, /proc, /sys, /run, /tmp, /dev/shm). Nothing here writes
# to NAND, and nothing could: every write path ends in EROFS (notes, section 3).
#
# root_up (replaces init's; init's own is stick_root_up, unchanged):
#   1. root already in use this boot: nothing (returns 1, no second autostart);
#   2. p2000-nand-root.off on a mounted stick: the stick root (development);
#   3. the NAND root, tried once per boot (the reason it failed is kept);
#   4. the stick root exactly as the install kernel (stick_root_up), once a
#      stick is mounted; without one, the main loop keeps looking (banner).
# Persistence (research/persistent-state.md): the NAND partition p2000-state
# (mtd12, the first 25 blocks after the last stock partition, the only one
# the NAND driver can program or erase, and only after the run-time switch
# state_write) can hold one UBI volume with UBIFS. OFF BY DEFAULT: only with
# an opt-in, p2000-state-flash.on on the stick (rehearsal; a first line
# "switch-only" switches writing on and does nothing else, for p2000-statefs
# blocktest) or /etc/openp2000/state-flash.enable in the root image
# (rootfs-nand/build.sh STATE_FLASH=1), does init switch writing on and run
# p2000-statefs up (format only an erased area or one already ours), mount
# it -o sync at /r/state, bind NAND_STATE_BIND directories into the root and
# copy NAND_STATE_COPY files in, before the autostart; p2000-state
# flash-sync copies those files back on change. p2000-state-flash.off on the
# stick overrides both opt-ins. Without an opt-in nothing is switched on,
# attached or written, and the state stays in RAM as before.
# p2000-state.tar in the stick's top directory, if present when the root
# comes up, is restored into the overlay (allow-listed paths only) unless
# the flash state is in use and not new.
#
# USB storage at start (nand_boot, nand_tick): a stick whose mass-storage
# interface is there when init starts (one look, NAND_STICK_GRACE_S=0; the USB
# disk enumerates during the UBI scans, about 1 s before init: 1.63 s vs
# 2.68 s on the unit, research/carplay-startup.md) is waited for, so that its
# switches apply; a stick that comes later is the hot-plug stick (diagnostic
# record, p2000-state save) and its start switches wait for the next start. init mounts it
# as soon as its partition appears (polled every 0.25 s while waiting) and
# then mounts the root at once (boot logs come later: init-nand.patch). The
# wait ends early when the USB disk has a block device but no FAT file system
# init can mount within NAND_NOFAT_S, or after NAND_STICK_WAIT_S at most.
# With our root in NAND and a stick in, the NAND root wins (root_up below)
# unless the stick holds p2000-nand-root.off: its p2000-root.sqsh is not used.
#
# nand_update_hygiene: init's update rule. "kernel" alone is stick_hygiene
# (stick-hygiene.sh, unchanged). "kernel" + "filesystem" (make-stick.sh
# install-root) is renamed to update.done only when the stick's zImage is the
# running kernel AND the NAND root is in use AND its volume is the stick's
# rootfs.img (nand_volume_is_stick_image), so that U-Boot does not write
# kernel and root again at every cold start.

# ---- PARAMETERS ---------------------------------------------------------------
# USB storage: how long init looks for a mass-storage interface before it
# starts from NAND (0 = one look, no wait), and how long it then waits for
# that stick to be mounted.
NAND_STICK_GRACE_S=${NAND_STICK_GRACE_S:-0}
NAND_STICK_WAIT_S=${NAND_STICK_WAIT_S:-15}
# A USB disk whose block device is there but not mountable as FAT this long
# (seconds, in 0.25 s polls) is not waited for any further.
NAND_NOFAT_S=${NAND_NOFAT_S:-3}
NAND_STICK=${NAND_STICK:-/mnt}
# UBI geometry of mtd6 images (rootfs-nand/build.sh: PEB 128 KiB, VID header at
# 2048, data at 4096, layout volume in PEBs 0-1, the volume's LEB 0 in PEB 2).
NAND_PEB=131072
# Saved state (p2000-state.tar): at most this size, only under these paths of
# the root (Bluetooth bonds, PipeWire/WirePlumber volume state). Never the
# carry archive, SSH material or LIVI's config (it holds the AP passphrase).
NAND_STATE_MAX=4194304
NAND_STATE_PATHS="var/lib/bluetooth root/.local/state/wireplumber"
# The flash state: MTD partition, UBI device number, volume (= the marker
# p2000-statefs looks for), mount point, tool.
NAND_STATE_FLASH_MTD=p2000-state
NAND_STATE_FLASH_UBI=2
NAND_STATE_FLASH_VOL=p2000-state
NAND_STATE_FLASH_DIR=${NAND_STATE_FLASH_DIR:-/r/state}
NAND_STATE_FLASH_TOOL=${NAND_STATE_FLASH_TOOL:-/bin/p2000-statefs}
# The driver's run-time write switch (root only) and the root image's opt-in.
NAND_STATE_SWITCH=${NAND_STATE_SWITCH:-/sys/module/ark_nand_ro/parameters/state_write}
NAND_STATE_ENABLE=etc/openp2000/state-flash.enable
# Kept in the flash state: directories bind-mounted over the root's (BlueZ
# bonds and device cache; wired CarPlay pair records; WirePlumber volumes and
# default devices) and single files copied in at start and back by
# p2000-state flash-sync every NAND_STATE_SYNC_S seconds when they change
# (LIVI's known phones; its writer replaces the file by rename, which a
# bind-mounted file would not survive; likewise the six MCU car settings the
# UI's Car Setting page writes, research/reverse-camera.md section 9; and
# LIVI's CarPlay accessory identity: cp/identity.json (the accessory's
# Ed25519 key pair and pairing id, per unit and private: the same class as
# the BlueZ link keys, kept with the user's approval 2026-12-07),
# cp/pairings.json (the paired phones' public keys) and cp/accessory-id, all
# written by rename (livi-cp identity.rs/pairings.rs), so that a known phone
# does pair-verify instead of a full pair-setup at every start,
# research/carplay-startup.md). Their directories are made 0700 here and in
# the flash state; never logged, never in the diagnostic dump. NOT LIVI's config.json nor its backup
# (~/.local/share/LIVI): they hold the access point passphrase and are
# written at every start from p2000-openmmi.conf and the carry; the eight
# settings of it that a settings page can change (auto connect, phone
# appearance, four volumes, driving side, camera on reverse gear) are kept in
# the UI's own ui-settings.conf instead, which carplay-config.sh reads with a
# whitelist (research/settings-simplify-and-persist.md); the web interface
# rewrites its hand= line too. The name and pictures of CarPlay's button back
# to the car that the web interface stores (carplay-label.conf and
# carplay-icon-{120,180,256}.png, at most 24 KB each, 72 KB of the state's
# ~244 KiB at worst; research/carplay-hand-and-button-20261216.md). The owner's Wi-Fi country
# (wifi-country.conf, one line country=XX, written by the web interface; the
# flash carry reads the flash state's copy at the next start:
# research/wifi-country-20261212.md; the UI's first-start setup writes it too)
# and the setup's record (setup.conf, done=1: the setup shows at a start until
# then; research/first-start-setup-20261215.md). Never the
# carry, SSH material or anything from userdata: state_path_ok refuses such
# names here too.
NAND_STATE_BIND="var/lib/bluetooth var/lib/lockdown root/.local/state/wireplumber"
NAND_STATE_COPY="root/.config/LIVI/devices.json var/lib/openp2000/car-settings.conf var/lib/openp2000/call-audio.conf root/.config/LIVI/cp/identity.json root/.config/LIVI/cp/pairings.json root/.config/LIVI/cp/accessory-id var/lib/openp2000/dsp-eq.conf var/lib/openp2000/dsp-eq.conf.sent var/lib/openp2000/webui.conf var/lib/openp2000/ui-settings.conf var/lib/openp2000/wifi-country.conf var/lib/openp2000/setup.conf var/lib/openp2000/carplay-label.conf var/lib/openp2000/carplay-icon-120.png var/lib/openp2000/carplay-icon-180.png var/lib/openp2000/carplay-icon-256.png"
NAND_STATE_SYNC_S=${NAND_STATE_SYNC_S:-5}
# The rename OpenMMI -> OpenP2000 (2026-12-08): files a flash state saved under the
# old names move to the new ones once, before they are copied in (state_migrate).
# OLD:NEW pairs below the flash state's root/; nothing else in it is touched.
NAND_STATE_RENAMED="var/lib/openmmi/car-settings.conf:var/lib/openp2000/car-settings.conf var/lib/openmmi/call-audio.conf:var/lib/openp2000/call-audio.conf var/lib/openmmi/dsp-eq.conf:var/lib/openp2000/dsp-eq.conf var/lib/openmmi/webui.conf:var/lib/openp2000/webui.conf"
# Where the kernel's objects appear (the offline harnesses point these elsewhere).
NAND_CMDLINE=${NAND_CMDLINE:-/proc/cmdline}
NAND_SYS_MTD=${NAND_SYS_MTD:-/sys/class/mtd}
NAND_SYS_UBI=${NAND_SYS_UBI:-/sys/class/ubi}
NAND_SYS_USB=${NAND_SYS_USB:-/sys/bus/usb/devices}
NAND_DEV=${NAND_DEV:-/dev}
NAND_SRC=${NAND_SRC:-/run/p2000-root.src}
# ---------------------------------------------------------------------------------

root_src=	# nand | stick, once a root is in use
nand_why=	# why the NAND root is not used ("" = not tried yet)
nand_deadline=	# uptime (s) until which init waits for a stick before NAND
nand_nofat=0	# 0.25 s polls with a USB block device but no FAT mount

nand_up_s() { u=$(cut -d' ' -f1 /proc/uptime); echo "${u%%.*}"; }
nand_cat() { c=; read -r c 2>/dev/null < "$1"; echo "$c"; }
# The volume named on the command line (ubi.block=0,NAME).
nand_volume_name() {
	for a in $(cat "$NAND_CMDLINE"); do
		case $a in ubi.block=0,*) echo "${a#ubi.block=0,}"; return 0 ;; esac
	done
}

# nand_check: sets nand_blk (the ubiblock device) or nand_why. Reads sysfs and
# the first 4 bytes of the volume only.
nand_check() {
	nand_blk=
	vname=$(nand_volume_name)
	[ -n "$vname" ] || { nand_why="no ubi.block=0,NAME on the command line"; return 1; }
	m=
	for d in "$NAND_SYS_MTD"/mtd[0-9]*; do
		case ${d##*/} in *ro) continue ;; esac
		[ "$(nand_cat "$d/name")" = rootfs ] && { m=$d; break; }
	done
	[ -n "$m" ] || { nand_why="no MTD partition rootfs (NAND driver not registered)"; return 1; }
	fl=$(nand_cat "$m/flags")
	case $fl in 0x[0-9a-fA-F]*) ;; *) nand_why="MTD rootfs: unreadable flags"; return 1 ;; esac
	# MTD_WRITEABLE (0x400) must be clear; ark_nand_ro refuses to register otherwise.
	[ $((fl & 0x400)) -eq 0 ] || { nand_why="MTD rootfs is writeable: refused"; return 1; }
	u=$NAND_SYS_UBI/ubi0
	[ -d "$u" ] || { nand_why="UBI did not attach the rootfs partition"; return 1; }
	[ "$(nand_cat "$u/mtd_num")" = "${m##*/mtd}" ] || { nand_why="ubi0 is not on the rootfs partition"; return 1; }
	[ "$(nand_cat "$u/ro_mode")" = 1 ] || { nand_why="ubi0 is not read-only: refused"; return 1; }
	v=
	for d in "$NAND_SYS_UBI"/ubi0_*; do
		[ "$(nand_cat "$d/name")" = "$vname" ] && { v=$d; break; }
	done
	[ -n "$v" ] || { nand_why="no UBI volume $vname"; return 1; }
	t=$(nand_cat "$v/type")
	[ "$t" = static ] || { nand_why="volume $vname is $t, not static (stock UBIFS?)"; return 1; }
	[ "$(nand_cat "$v/upd_marker")" = 0 ] || { nand_why="volume $vname: interrupted update"; return 1; }
	[ "$(nand_cat "$v/corrupted")" = 0 ] || { nand_why="volume $vname is corrupted (missing LEBs)"; return 1; }
	nand_blk=$NAND_DEV/ubiblock0_${v##*_}
	i=0
	while [ ! -b "$nand_blk" ] && [ "$i" -lt 20 ]; do sleep 0.1; i=$((i + 1)); done
	[ -b "$nand_blk" ] || { nand_why="no ${nand_blk##*/} (ubiblock)"; return 1; }
	# The first open checks the data CRC of a static volume unless the image
	# sets skip-check (kapi.c:193-206); a bad CRC marks it corrupted.
	mg=$(dd if="$nand_blk" bs=4 count=1 2>/dev/null)
	[ "$(nand_cat "$v/corrupted")" = 0 ] || { nand_why="volume $vname is corrupted (CRC)"; return 1; }
	[ "$mg" = hsqs ] || { nand_why="volume $vname holds no squashfs"; return 1; }
	return 0
}

# nand_root_up: the NAND root at /newroot, as stick_root_up does it for the
# stick image; on any failure everything mounted here is undone.
nand_root_up() {
	nand_check || { say "NAND root not used: $nand_why"; return 1; }
	mkdir -p /r/ro /r/rw /newroot
	if ! mount -t squashfs -o ro "$nand_blk" /r/ro; then
		nand_why="mounting ${nand_blk##*/} FAILED"; say "NAND root not used: $nand_why"; return 1
	fi
	if [ ! -f /r/ro/etc/p2000-root ]; then
		umount /r/ro; nand_why="no /etc/p2000-root in the NAND image"; say "NAND root not used: $nand_why"; return 1
	fi
	if ! { mount -t tmpfs -o size=48m,mode=755 tmpfs /r/rw && mkdir -p /r/rw/upper /r/rw/work &&
		mount -t overlay -o lowerdir=/r/ro,upperdir=/r/rw/upper,workdir=/r/rw/work overlay /newroot; }; then
		umount /r/rw 2>/dev/null; umount /r/ro
		nand_why="overlay FAILED"; say "NAND root not used: $nand_why"; return 1
	fi
	[ -f /lib/p2000/addon-root.sh ] && . /lib/p2000/addon-root.sh && addon_root_up
	mount -o bind /dev /newroot/dev && mount -o bind /dev/pts /newroot/dev/pts
	mount -t proc proc /newroot/proc
	mount -t sysfs sysfs /newroot/sys
	mount -t tmpfs -o mode=755 tmpfs /newroot/run
	mount -t tmpfs -o mode=1777 tmpfs /newroot/tmp
	mkdir -p /newroot/dev/shm && mount -t tmpfs -o mode=1777 tmpfs /newroot/dev/shm 2>/dev/null
	say "NAND root mounted at /newroot from ${nand_blk##*/} ($(cat /newroot/etc/p2000-root 2>/dev/null))"
}

# One line on the screen and in /run/p2000-root.src: which root is in use.
root_banner() {
	echo "$1" > "$NAND_SRC"
	echo
	echo "==== OpenP2000 root: $1 ===="
	echo
	say "root: $1"
	mirror
}

# ---- the flash state (research/persistent-state.md) -----------------------------
state_src=	# flash, once the flash state is bound into the root
state_new=	# 1 when the flash state was created this boot
state_why=	# why it is not used
state_optin=	# where the opt-in came from

# A path that must never go to the flash state.
state_path_ok() {
	case /$1/ in
	*/../* | */./* | *carry* | *ssh* | *dropbear* | */hostapd* | */LIVI/config.json/* | */.local/share/LIVI/* | */data/*) return 1 ;;
	esac
	return 0
}

# The MTD of the flash state (mtdN), from sysfs.
state_flash_mtd() {
	for d in "$NAND_SYS_MTD"/mtd[0-9]*; do
		case ${d##*/} in *ro) continue ;; esac
		[ "$(nand_cat "$d/name")" = "$NAND_STATE_FLASH_MTD" ] && { echo "${d##*/}"; return 0; }
	done
	return 1
}

# state_migrate DIR: NAND_STATE_RENAMED in the mounted flash state DIR. Safe against
# a power cut at any point: the old file is copied to NEW.migrate, synced, renamed to
# NEW (atomic on UBIFS, mounted -o sync), synced, and only then is the old one
# removed. A NEW.migrate left by a cut is a partial copy and is discarded first; when
# NEW exists it is complete and wins (the old file is only removed). After a full
# pass no old name is left, so later boots do nothing. The log names paths only.
# A subshell body: init sources this file into PID 1, and BusyBox sh has no
# local variables; its loop names (m, o, n) once overwrote init's main-loop
# counter n and panicked the first boot after the rename (divide by zero).
state_migrate() (
	for m in $NAND_STATE_RENAMED; do
		o=${m%%:*} n=${m#*:}
		[ ! -e "$1/root/$n.migrate" ] || rm -f "$1/root/$n.migrate"
		[ -f "$1/root/$o" ] || continue
		if [ -f "$1/root/$n" ]; then
			say "state: renamed: /$n kept, /$o (older name) removed"
		elif (umask 077; mkdir -p "$1/root/${n%/*}") && cp -p "$1/root/$o" "$1/root/$n.migrate" && sync &&
			mv -f "$1/root/$n.migrate" "$1/root/$n" && sync; then
			say "state: renamed: /$o moved to /$n"
		else
			rm -f "$1/root/$n.migrate"
			say "state: renamed: moving /$o to /$n FAILED (both kept as they were)"
			continue
		fi
		rm -f "$1/root/$o" && sync
	done
	# the old directory, once empty (rmdir leaves it if anything else is in it)
	[ ! -d "$1/root/var/lib/openmmi" ] || rmdir "$1/root/var/lib/openmmi" 2>/dev/null
	return 0
)

# state_flash_up: with an opt-in, switch NAND writing on for p2000-state,
# attach (on first use create) the flash state, mount it, bind it into
# /newroot. Never fatal: on any failure the state stays in RAM.
state_flash_up() {
	state_src= state_new= state_why= state_optin=
	D=$NAND_STATE_FLASH_DIR
	mode=full
	if [ -n "$dir" ] && [ -e /mnt/p2000-state-flash.off ]; then
		state_why="p2000-state-flash.off on the stick"
	elif [ -n "$dir" ] && [ -f /mnt/p2000-state-flash.on ]; then
		state_optin="p2000-state-flash.on on the stick"
		l=; read -r l < /mnt/p2000-state-flash.on 2>/dev/null
		case $(printf '%s' "$l" | tr -d '\r \t') in switch-only) mode=switch-only ;; esac
	elif [ -f "/newroot/$NAND_STATE_ENABLE" ]; then
		state_optin="/$NAND_STATE_ENABLE in the root"
	else
		state_why="no opt-in (p2000-state-flash.on on a stick or /$NAND_STATE_ENABLE in the root): NAND writing stays off"
	fi
	if [ -z "$state_why" ]; then
		if ! m=$(state_flash_mtd); then
			state_why="no $NAND_STATE_FLASH_MTD partition (NAND driver without it)"
		elif [ ! -x "$NAND_STATE_FLASH_TOOL" ]; then
			state_why="no $NAND_STATE_FLASH_TOOL"
		fi
	fi
	for p in $NAND_STATE_BIND $NAND_STATE_COPY; do
		state_path_ok "$p" || state_why="path $p may not be kept in flash"
	done
	[ -z "$state_why" ] || { say "state: in RAM only ($state_why)"; return 1; }
	echo 1 > "$NAND_STATE_SWITCH" 2>/dev/null
	sw=$(nand_cat "$NAND_STATE_SWITCH")
	if [ "$sw" != Y ] && [ "$sw" != 1 ]; then
		state_why="the NAND driver refused to switch writing on"
		say "state: in RAM only ($state_why; opt-in: $state_optin)"
		return 1
	fi
	say "state: NAND writing switched on for $NAND_STATE_FLASH_MTD only ($m; opt-in: $state_optin)"
	if [ "$mode" = switch-only ]; then
		state_why="switch-only: nothing attached or formatted (p2000-statefs blocktest by hand)"
		say "state: in RAM only ($state_why)"
		return 1
	fi
	out=$("$NAND_STATE_FLASH_TOOL" up "$NAND_STATE_FLASH_MTD" "$NAND_STATE_FLASH_UBI" "$NAND_STATE_FLASH_VOL" 2>&1)
	rc=$?
	printf '%s\n' "$out" | while IFS= read -r l; do say "$l"; done
	if [ "$rc" != 0 ]; then
		state_why="p2000-statefs: $(printf '%s\n' "$out" | tail -n 1)"
		say "state: in RAM only (flash state not attached, exit $rc)"
		return 1
	fi
	case $out in *"(new)"*) state_new=1 ;; esac
	mkdir -p "$D"
	if ! mount -t ubifs -o sync "ubi$NAND_STATE_FLASH_UBI:$NAND_STATE_FLASH_VOL" "$D"; then
		state_why="mounting ubi$NAND_STATE_FLASH_UBI:$NAND_STATE_FLASH_VOL FAILED"
		say "state: in RAM only ($state_why)"
		return 1
	fi
	[ -f "$D/.p2000-state" ] || { echo "p2000-state 1" > "$D/.p2000-state"; state_new=1; }
	state_migrate "$D"
	# BlueZ caches every device it has seen (cache/<address>); keep only the bonded ones'
	# entries so that the cache cannot grow without bound in a small partition
	for c in "$D/root/var/lib/bluetooth"/*/cache/*; do
		[ -f "$c" ] || continue
		a=${c%/cache/*}
		[ -d "$a/${c##*/}" ] || rm -f "$c"
	done
	nb=0
	for p in $NAND_STATE_BIND; do
		if [ ! -d "$D/root/$p" ]; then
			mkdir -p "$D/root/$p"
			# a new directory gets the image's mode and content (0700 if the image has none)
			if [ -d "/newroot/$p" ]; then
				cp -a "/newroot/$p/." "$D/root/$p/" 2>/dev/null
				chmod "$(stat -c %a "/newroot/$p")" "$D/root/$p"
			else
				chmod 700 "$D/root/$p"
			fi
		fi
		mkdir -p "/newroot/$p"
		if mount -o bind "$D/root/$p" "/newroot/$p"; then nb=$((nb + 1)); else say "state: binding $p FAILED (it stays in RAM)"; fi
	done
	nc=0
	for f in $NAND_STATE_COPY; do
		[ -f "$D/root/$f" ] || continue
		# new directories 0700 (LIVI's cp/ holds the accessory's private key); files keep their mode
		(umask 077; mkdir -p "/newroot/${f%/*}") && cp -p "$D/root/$f" "/newroot/$f" && nc=$((nc + 1))
	done
	state_src=flash
	say "state: flash ubi$NAND_STATE_FLASH_UBI:$NAND_STATE_FLASH_VOL on $m${state_new:+ (new)}: $nb directories bound, $nc files copied in, $(df -k "$D" | sed -n 2p | tr -s ' ' | cut -d' ' -f4) KiB free"
	# the copied files go back to the flash when they change
	p2000-state flash-sync > /dev/null 2>&1 &
	return 0
}

# state_restore: p2000-state.tar from the stick into the overlay. Refused
# whole: over NAND_STATE_MAX, unreadable, any entry that is not a directory or
# a regular file, or any name outside NAND_STATE_PATHS (or with ..). With a
# flash state in use it is restored only when that state is new (it then
# lands in the flash through the bind mounts).
state_restore() {
	f=/mnt/p2000-state.tar
	[ -n "$dir" ] && [ -f "$f" ] || return 0
	if [ "$state_src" = flash ] && [ -z "$state_new" ]; then
		say "state: p2000-state.tar not restored (the flash state is in use; remove the file from the stick)"
		return 0
	fi
	n=$(wc -c < "$f"); n=$((n))
	[ "$n" -le "$NAND_STATE_MAX" ] || { say "state: p2000-state.tar is over $NAND_STATE_MAX bytes: not restored"; return 0; }
	names=$(tar -tf "$f" 2>/dev/null) && kinds=$(tar -tvf "$f" 2>/dev/null) ||
		{ say "state: p2000-state.tar unreadable: not restored"; return 0; }
	re=
	for p in $NAND_STATE_PATHS; do re="$re${re:+|}$(printf '%s' "$p" | sed 's/[.]/\\./g')"; done
	if printf '%s\n' "$names" | grep -qvE "^($re)(/[^/]+)*/?\$" ||
	   printf '%s\n' "$names" | grep -qE '(^|/)\.\.?(/|$)' ||
	   printf '%s\n' "$kinds" | grep -qv '^[-d]'; then
		say "state: p2000-state.tar holds entries outside the saved paths or not plain: not restored"; return 0
	fi
	if tar -x -C /newroot -f "$f" 2>/dev/null; then
		say "state: p2000-state.tar restored ($(printf '%s\n' "$names" | grep -c .) entries)"
	else
		say "state: restoring p2000-state.tar FAILED"
	fi
}

root_up() {
	if [ -n "$root_src" ]; then
		[ -n "$dir" ] && [ -f /mnt/p2000-state.tar ] &&
			say "state: p2000-state.tar not restored (the stick came after the root was in use)"
		return 1
	fi
	if [ -n "$dir" ] && [ -e /mnt/p2000-nand-root.off ]; then
		[ -n "$nand_why" ] || nand_why="p2000-nand-root.off on the stick"
	elif [ -z "$nand_why" ] && nand_root_up; then
		root_src=nand
		state_flash_up
		state_restore
		root_banner "NAND (UBI volume $(nand_volume_name) on mtd6, read-only)"
		return 0
	fi
	[ -n "$dir" ] || return 1
	stick_root_up || return 1
	[ -f /newroot/etc/p2000-root ] || return 0
	root_src=stick
	state_flash_up
	state_restore
	root_banner "USB stick p2000-root.sqsh (NAND root not used: $nand_why)"
	return 0
}

# A USB mass-storage interface (class 08) within NAND_STICK_GRACE_S.
nand_storage_seen() {
	i=0
	while :; do
		for c in "$NAND_SYS_USB"/*/bInterfaceClass; do
			[ "$(nand_cat "$c")" = 08 ] && return 0
		done
		[ "$i" -lt $((NAND_STICK_GRACE_S * 4)) ] || return 1
		sleep 0.25
		i=$((i + 1))
	done
}

nand_boot() {
	if [ -z "$dir" ] && nand_storage_seen; then
		nand_deadline=$(($(nand_up_s) + NAND_STICK_WAIT_S))
		say "USB storage present: up to $NAND_STICK_WAIT_S s for its stick before the NAND root"
	else
		root_up && autostart
	fi
	return 0
}

# A block device of a USB disk (sd*), whole disk or partition.
nand_usb_disk() {
	for b in "$NAND_DEV"/sd[a-z]*; do [ -e "$b" ] && return 0; done
	return 1
}

# init's loop skips its 2 s pause while nand_tick polls for the stick.
nand_waiting() { [ -z "$root_src" ] && [ -n "$nand_deadline" ] && [ -z "$dir" ]; }

nand_tick() {
	[ -z "$root_src" ] && [ -n "$nand_deadline" ] || return 0
	# Waiting for the stick: try its mount every 0.25 s for one round of
	# init's loop (stick_mount runs root_up itself once it mounts).
	j=0
	while [ -z "$dir" ] && [ "$j" -lt 8 ]; do
		if nand_usb_disk; then
			nand_nofat=$((nand_nofat + 1))
			if [ "$nand_nofat" -gt $((NAND_NOFAT_S * 4)) ]; then
				nand_deadline=
				say "USB disk without a FAT file system init can mount after $NAND_NOFAT_S s: NAND root"
				root_up && autostart
				return 0
			fi
		fi
		sleep 0.25
		j=$((j + 1))
		stick_mount && break
	done
	if [ -n "$dir" ]; then nand_deadline=; return 0; fi
	if [ "$(nand_up_s)" -ge "$nand_deadline" ]; then
		nand_deadline=
		say "no stick mounted within $NAND_STICK_WAIT_S s: NAND root"
		root_up && autostart
	fi
	return 0
}

# nand_volume_is_stick_image: the NAND volume in use is the stick's rootfs.img.
# Reads 2 KiB headers and the squashfs super block (96 bytes: sizes, table
# offsets, inode count, time) of the stick file's first data LEB (PEB 2: EC
# header UBI#, VID header UBI! version 1, static, volume 0, LEB 0) and the
# first 96 bytes of the ubiblock device; equal super blocks name the same build.
nand_hex() { od -An -tx1 | tr -d ' \n'; }
nand_volume_is_stick_image() {
	img=$NAND_STICK/rootfs.img
	[ -f "$img" ] && [ -n "$nand_blk" ] || return 1
	[ "$(dd if="$img" bs=2048 skip=$((2 * NAND_PEB / 2048)) count=1 2>/dev/null | head -c 4)" = 'UBI#' ] || return 1
	[ "$(dd if="$img" bs=2048 skip=$((2 * NAND_PEB / 2048 + 1)) count=1 2>/dev/null | head -c 16 | nand_hex)" = \
		55424921010200000000000000000000 ] || return 1
	a=$(dd if="$img" bs=4096 skip=$((2 * NAND_PEB / 4096 + 1)) count=1 2>/dev/null | head -c 96 | nand_hex)
	b=$(dd if="$nand_blk" bs=4096 count=1 2>/dev/null | head -c 96 | nand_hex)
	[ "${#a}" = 192 ] && [ "$a" = "$b" ] && [ "${a%"${a#????????}"}" = 68737173 ]
}

nand_update_hygiene() {
	u=$NAND_STICK/update
	[ -f "$u" ] || { stick_hygiene; return; }
	n=$(wc -c < "$u"); n=$((n))
	t=$(tr -s ' \t\r\n' '\n\n\n\n' < "$u" | grep . | sort | tr '\n' ' ')
	if [ "$n" -gt 64 ] || [ "$t" != "filesystem kernel " ]; then stick_hygiene; return; fi
	id=$(running_zimage_id)
	[ -n "$id" ] || { echo "kept (this kernel has no zImage id)"; return 0; }
	stick_zimage_has "$id" || { echo "kept (the stick's zImage is not the running kernel)"; return 0; }
	[ "$root_src" = nand ] || { echo "kept (kernel+filesystem: the NAND root is not in use)"; return 0; }
	nand_volume_is_stick_image || { echo "kept (kernel+filesystem: the NAND volume is not the stick's rootfs.img)"; return 0; }
	if [ -e "$NAND_STICK/update.done" ] && [ ! -f "$NAND_STICK/update.done" ]; then
		echo "kept (update.done is not a file)"; return 0
	fi
	# the rename as stick_hygiene does it (stick-hygiene.sh's primitives)
	if [ "$(stick_mode)" = rw ] && stick_rename 2>/dev/null; then
		echo "renamed to update.done (kernel and root flash)"; return 0
	fi
	case $(stick_mode) in
	ro)
		if fat_errors; then echo "kept (stick read-only after FAT errors)"
		elif ! stick_remount rw 2>/dev/null; then echo "kept (stick read-only, write-protected?)"
		else
			if stick_rename 2>/dev/null; then msg="renamed to update.done (kernel and root flash; stick read-write for the rename)"; r=0
			else msg="failed (rename refused)"; r=1; fi
			stick_remount ro 2>/dev/null || { msg="failed (stick left read-write; ${msg})"; r=1; }
			echo "$msg"; return $r
		fi ;;
	rw) echo "failed (rename refused)"; return 1 ;;
	*) echo "kept (stick not mounted)" ;;
	esac
	return 0
}

# init's banner while no root is in use, with the NAND reason.
no_root_banner() {
	echo
	echo "################################################################################"
	echo "####"
	echo "####   OpenP2000 (Linux $(uname -r)) is running from the unit's flash, but no"
	echo "####   root file system is in use."
	echo "####   NAND root: ${nand_why:-not tried yet}"
	echo "####   USB stick with p2000-root.sqsh: not found (stick: ${dir:-not mounted})."
	echo "####"
	echo "####   Insert the OpenP2000 stick: it is picked up within a minute."
	echo "####   Back to the stock system: switch off, insert the RECOVERY stick"
	echo "####   (kernel, and the root file system if it was replaced), switch on."
	echo "####"
	echo "################################################################################"
	echo
}
