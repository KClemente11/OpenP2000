# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# diag.sh (NAND-ROOT install kernel, /lib/p2000/diag.sh): a diagnostic record
# kept in RAM from boot, and its copy to any FAT stick plugged in while the
# unit runs. Sourced by init (install/init-nand.patch) after flash-carry.sh;
# defines functions only. research/wifi-recovery-and-diag.md (2026-12-06).
#
# Without a stick the unit has nowhere to keep a log (NAND is read-only for
# us, RAM is lost at power-off). So:
#
#   record   /run/p2000-diag/ (RAM, 0700): events.log (the Wi-Fi watcher's
#            causes and actions, and init's notes; at most DIAG_MAX bytes,
#            one older generation kept), kmsg-*.txt (the kernel log taken at
#            the watcher's deadline and before each recovery action, so the
#            boot survives the 128 KiB ring).
#   dump     diag_save DIR: the record plus the current state (kernel log,
#            autostart status and log, the start's timing record
#            /run/p2000-boot-times as boot-times.txt, net.log, hostapd/Dropbear logs, the
#            Wi-Fi driver's state, USB devices, the LIVI core/key/UI log
#            tails) into DIR (p2000-diag/runN/ on the stick), done.txt last.
#            init calls it when a stick is plugged in after the root is in
#            use (hot plug, polled every DIAG_POLL_S while quiet), and for a
#            stick present at start once the autostart is done.
#
# Never written: the carry directory (/carry: host key, credential,
# hostapd.conf with the passphrase, Dropbear), /data/p2000-ssh, /run/p2000-ssh
# and the flash state's ssh/ (password hash, host key), LIVI's
# config.json, its CarPlay identity and pairings (root/.config/LIVI/cp/),
# the flash state (/r/state; only its diag/ directory, the boot history and
# the records of failed boots that bootlog.sh keeps there, already masked, go
# into the dump as bootlog.txt), /tmp/hostapd-essential.conf. Every text that is written goes
# through diag_mask: IPv4/IPv6/MAC addresses masked (openp2000-carplay's rules),
# lines that look like they carry a secret dropped (openp2000-carplay's rule for
# the LIVI logs; for the system logs the key=value form of it), and any line
# holding the unit's live passphrase or credential dropped (the values are
# read into a 0600 file in RAM for grep -F only, never printed, removed after).

# ---- PARAMETERS ---------------------------------------------------------------
DIAG_DIR=${DIAG_DIR:-/run/p2000-diag}
DIAG_MAX=${DIAG_MAX:-65536}		# bytes per events.log generation
DIAG_SNAPS=${DIAG_SNAPS:-8}		# kernel log snapshots kept in RAM
DIAG_POLL_S=${DIAG_POLL_S:-5}		# hot-plug poll while init is quiet
DIAG_STATUS=${DIAG_STATUS:-/run/p2000-diag.status}
DIAG_CARRY=${DIAG_CARRY:-/carry}
DIAG_ROOT=${DIAG_ROOT:-/newroot}
DIAG_LOGS=${DIAG_LOGS:-/var/log}
DIAG_TMPROOT=${DIAG_TMPROOT:-/tmp}
DIAG_RUN=${DIAG_RUN:-/run}
DIAG_SYS=${DIAG_SYS:-/sys}
DIAG_MNT=${DIAG_MNT:-/mnt}
DIAG_DEV=${DIAG_DEV:-/dev}
# ---------------------------------------------------------------------------------

diag_up() { dg_u=; read -r dg_u _ 2>/dev/null < /proc/uptime; echo "${dg_u:-0}"; }
diag_init() { mkdir -p "$DIAG_DIR" && chmod 700 "$DIAG_DIR"; }

# diag_note MSG: one line in the record (RAM). No secrets, by the callers.
diag_note() {
	dg_f=$DIAG_DIR/events.log
	[ -d "$DIAG_DIR" ] || diag_init
	echo "$(diag_up) $*" >> "$dg_f"
	dg_sz=$(wc -c < "$dg_f" 2>/dev/null); dg_sz=$((dg_sz + 0))
	[ "$dg_sz" -le "$DIAG_MAX" ] || mv -f "$dg_f" "$dg_f.1"
	return 0
}

# diag_snap NAME: the kernel log now, as kmsg-NN-NAME.txt (at most DIAG_SNAPS).
diag_snap() {
	[ -d "$DIAG_DIR" ] || diag_init
	dg_k=0
	for dg_s in "$DIAG_DIR"/kmsg-*.txt; do [ -f "$dg_s" ] && dg_k=$((dg_k + 1)); done
	[ "$dg_k" -lt "$DIAG_SNAPS" ] || return 0
	dmesg > "$DIAG_DIR/kmsg-$(printf %02d $((dg_k + 1)))-$1.txt" 2>/dev/null
	return 0
}

# ---- masking ------------------------------------------------------------------------
# The address rules of openp2000-carplay's mask() (rootfs/files/usr/local/sbin/
# openp2000-carplay; install/wifi-test.sh checks that they stay the same).
DIAG_ADDR_RE='s/[0-9]{1,3}(\.[0-9]{1,3}){3}/<ip4>/g; s/[Ff][Ee]80:[0-9A-Fa-f:.]*(%[A-Za-z0-9._-]+)?/<ip6>/g; s/[0-9A-Fa-f]{0,4}(:[0-9A-Fa-f]{0,4}){3,7}/<addr>/g'
# openp2000-carplay's drop rule, for the LIVI logs ...
DIAG_DROP_RE='pass(word|phrase)|psk|secret|wifiPassword|private'
# ... and its key=value form for the system logs (kernel, init, autostart,
# hostapd), whose own messages say "passphrase" in prose ("same network name
# and passphrase as the stock system") but never print one.
DIAG_DROP_KV_RE='(pass(word|phrase)|psk|secret|credential)[^[:space:]]*[[:space:]]*[=:]|wifiPassword|private'

# diag_secrets: the live secret values (passphrase, PSK, credential) into a
# 0600 file in RAM, one per line, for grep -v -F. Values under 6 characters
# are not used (they would drop ordinary lines; hostapd needs 8 anyway).
diag_secrets() {
	dg_sec=$DIAG_DIR/.secrets
	(umask 077; : > "$dg_sec")
	for dg_f in "$DIAG_CARRY/hostapd.conf" "$DIAG_TMPROOT/hostapd-essential.conf"; do
		[ -f "$dg_f" ] && sed -n -E 's/^[[:space:]]*(wpa_passphrase|wpa_psk|sae_password)=//p' "$dg_f" 2>/dev/null >> "$dg_sec"
	done
	for dg_f in "$DIAG_CARRY/owner.credential" /data/p2000-ssh/owner.credential; do
		[ -f "$dg_f" ] && cat "$dg_f" >> "$dg_sec" 2>/dev/null
	done
	# keep values of 6 characters or more, one per line, without CR
	(umask 077; tr -d '\r' < "$dg_sec" | while IFS= read -r dg_v; do [ "${#dg_v}" -ge 6 ] && printf '%s\n' "$dg_v"; done > "$dg_sec.n") 2>/dev/null
	mv -f "$dg_sec.n" "$dg_sec"
}
diag_secrets_drop() { rm -f "$DIAG_DIR/.secrets" "$DIAG_DIR/.secrets.n"; }

# diag_mask [livi]: stdin to stdout, secrets dropped, addresses masked.
diag_mask() {
	dg_re=$DIAG_DROP_KV_RE
	[ "${1:-}" = livi ] && dg_re=$DIAG_DROP_RE
	dg_sec=$DIAG_DIR/.secrets
	if [ -s "$dg_sec" ]; then grep -a -v -F -f "$dg_sec"; else cat; fi |
		grep -a -v -i -E "$dg_re" | sed -E "$DIAG_ADDR_RE"
}

# ---- the dump -------------------------------------------------------------------------
# diag_put NAME [livi] < text: one masked file in the RAM staging directory.
diag_put() { diag_mask "${2:-}" > "$DIAG_DIR/out/$1"; }
diag_tail() { [ -f "$1" ] && tail -n "$2" "$1" 2>/dev/null; }
# diag_times: the start's timing record (in the root's /run; /run/p2000-boot-times links it)
diag_times() { diag_tail "$DIAG_ROOT/run/p2000-boot-times" 400 || diag_tail "$DIAG_RUN/p2000-boot-times" 400; }

# diag_state: the state now (summary.txt). Names and states only.
diag_state() {
	echo "== uptime $(diag_up) s; $(uname -r 2>/dev/null)"
	echo "== root: $(cat "$DIAG_RUN/p2000-root.src" 2>/dev/null || echo none)"
	echo "== carry: $([ -d "$DIAG_CARRY" ] && echo present || echo absent); started: $([ -e "$DIAG_RUN/p2000-carry.started" ] && echo yes || echo no); net status: $(cat "$DIAG_RUN/p2000-net.status" 2>/dev/null || echo 'not finished'); flash carry: $(cat "$DIAG_RUN/p2000-carry.why" 2>/dev/null || echo ok)"
	# SSH (/bin/p2000-ssh's status: names and states only, no secret in it)
	echo "== ssh: $(grep -E '^(enabled|running|reason|saved|password|hostkey|available)=' "$DIAG_RUN/p2000-ssh/status" 2>/dev/null | tr '\n' ' ')"
	echo "== Wi-Fi watcher: $(cat "$DIAG_RUN/p2000-wifi.status" 2>/dev/null || echo 'no status')"
	echo "== update: $(cat "$DIAG_RUN/p2000-update.status" 2>/dev/null || echo none)"
	echo "== autostart status"; cat "$DIAG_RUN/p2000-autostart.status" 2>/dev/null
	echo "== boot times (uptime, who, step)"; diag_times
	echo "== wlan0"
	for dg_a in operstate carrier flags; do echo "$dg_a $(cat "$DIAG_SYS/class/net/wlan0/$dg_a" 2>/dev/null || echo -)"; done
	ifconfig wlan0 2>&1
	echo "== wireless"; cat /proc/net/wireless 2>/dev/null
	for dg_p in "$DIAG_SYS"/class/ieee80211/*; do [ -e "$dg_p" ] && echo "${dg_p##*/} -> $(readlink "$dg_p/device" 2>/dev/null)"; done
	echo "== usb devices (bus-port vendor:product driver)"
	for dg_d in "$DIAG_SYS"/bus/usb/devices/*; do
		[ -f "$dg_d/idVendor" ] || continue
		echo "${dg_d##*/} $(cat "$dg_d/idVendor"):$(cat "$dg_d/idProduct") $(cat "$dg_d/product" 2>/dev/null) -> $(readlink -f "$dg_d" 2>/dev/null | sed 's#.*/platform/##')"
	done
	for dg_i in "$DIAG_SYS"/bus/usb/devices/*:*; do
		[ -e "$dg_i" ] || continue
		dg_dr=$(readlink "$dg_i/driver" 2>/dev/null); echo "${dg_i##*/} class $(cat "$dg_i/bInterfaceClass" 2>/dev/null) driver ${dg_dr##*/}"
	done
	echo "== musb"; for dg_d in "$DIAG_SYS"/bus/platform/devices/musb-hdrc.*; do [ -e "$dg_d" ] && echo "${dg_d##*/} -> $(readlink -f "$dg_d" | sed 's#.*/platform/##') driver $(readlink "$dg_d/driver" 2>/dev/null | sed 's#.*/##')"; done
	echo "== processes"; ps 2>/dev/null
	echo "== sockets"; netstat -ln 2>/dev/null
	echo "== memory"; grep -E '^(MemTotal|MemFree|MemAvailable|Cached|Slab):' /proc/meminfo 2>/dev/null
	echo "== mounts"; cat /proc/mounts 2>/dev/null
	echo "== interrupts"; cat /proc/interrupts 2>/dev/null
}

# diag_save DIR: everything into DIR (made here), done.txt last. Sets diag_files.
diag_save() {
	dg_d=$1
	[ -d "$DIAG_DIR" ] || diag_init
	rm -rf "$DIAG_DIR/out"; mkdir -m 700 "$DIAG_DIR/out" || return 1
	diag_secrets
	dg_o=$DIAG_DIR/out
	diag_state 2>&1 | diag_put summary.txt
	{ cat "$DIAG_DIR/events.log.1" "$DIAG_DIR/events.log"; } 2>/dev/null | diag_put events.log
	for dg_s in "$DIAG_DIR"/kmsg-*.txt; do [ -f "$dg_s" ] && diag_put "${dg_s##*/}" < "$dg_s"; done
	dmesg 2>/dev/null | diag_put kmsg-now.txt
	dmesg 2>/dev/null | grep 'p2000-coldboot' | diag_put coldboot.txt
	diag_tail "$DIAG_LOGS/net.log" 300 | diag_put net.log
	diag_tail "$DIAG_LOGS/hostapd.log" 400 | diag_put hostapd.log
	diag_tail "$DIAG_LOGS/dropbear.log" 200 | diag_put dropbear.log
	diag_tail "$DIAG_LOGS/p2000-autostart.log" 400 | diag_put autostart.log
	diag_times | diag_put boot-times.txt
	diag_tail "$DIAG_LOGS/mcu.log" 200 | diag_put mcu.log
	diag_tail "$DIAG_TMPROOT/openp2000-ui/log" 200 | diag_put ui.log livi
	{ diag_tail "$DIAG_ROOT/tmp/livi-core.log.1" 200; diag_tail "$DIAG_ROOT/tmp/livi-core.log" 600; } | diag_put livi-core.log livi
	diag_tail "$DIAG_ROOT/tmp/openp2000-keys.log" 200 | diag_put openp2000-keys.log livi
	# the boot history and the records of earlier failed boots (bootlog.sh;
	# masked when they were written, and once more here)
	diag_tail "$DIAG_LOGS/hostapd-watch.log" 100 | diag_put hostapd-watch.log
	if type bl_show > /dev/null 2>&1; then bl_show 2>/dev/null | diag_put bootlog.txt; fi
	diag_secrets_drop
	echo "P2000 diagnostic record (RAM, masked: no addresses, no secrets). research/wifi-recovery-and-diag.md" > "$dg_o/README.txt"
	mkdir -p "$dg_d" || { rm -rf "$dg_o"; return 1; }
	diag_files=0
	for dg_f in "$dg_o"/*; do
		cp "$dg_f" "$dg_d/${dg_f##*/}" && diag_files=$((diag_files + 1))
	done
	sync
	echo "saved at $(diag_up) s, $diag_files files" > "$dg_d/done.txt"
	sync
	rm -rf "$dg_o"
	return 0
}

# ---- hot plug (init's main loop) ------------------------------------------------------
# diag_quiet_sleep S: init's quiet pause, polled every DIAG_POLL_S for a stick
# plugged in (none mounted, a USB disk appeared) or the mounted one pulled
# (diag_gone). Returns early on either.
diag_blk() { [ -b "$1" ]; }
diag_quiet_sleep() {
	dg_t=0
	while [ "$dg_t" -lt "$1" ]; do
		sleep "$DIAG_POLL_S"
		dg_t=$((dg_t + DIAG_POLL_S))
		if [ -z "$dir" ]; then
			for dg_b in "$DIAG_DEV"/sd[a-z]*; do diag_blk "$dg_b" && return 0; done
		elif diag_gone; then
			return 0
		fi
	done
	return 0
}

# diag_gone: the stick mounted at /mnt is not in the unit any more and the
# root does not come from it: unmount (lazily: the device is gone) and forget
# it, so the next stick is mounted and gets a dump. Returns 0 if it did.
diag_gone() {
	[ -n "$dir" ] && [ "${root_src:-}" = nand ] || return 1
	[ -e "$DIAG_SYS/block/$disk" ] && return 1
	umount -l "$DIAG_MNT" 2>/dev/null
	say "stick ${dev:-?} removed; the next stick gets the diagnostic record"
	diag_note "init: stick ${dev:-?} removed"
	dir= dev= hot= logs_pending=
	return 0
}

# diag_hot_save: the dump for a stick plugged in after the root is in use;
# then the stick is remounted read-only (safe to pull) and stays mounted
# until it is pulled (p2000-state save still finds it). With p2000-diag.on
# on that stick it stays writable for the kernel log follower.
diag_hot_save() {
	diag_note "init: stick $dev plugged in; saving the record to p2000-diag/${dir##*/}"
	if [ "$(stick_state)" != running ]; then
		say "diag: stick not running, record not saved"; return 0
	fi
	# without -o sync for the copy (about 1 MB; sync and done.txt end it), unless
	# p2000-diag.on's kernel log follower writes to this stick too
	[ "${diag:-0}" = 1 ] || mount -o remount,async "$dev" "$DIAG_MNT" 2>/dev/null
	if diag_save "$dir"; then
		dg_msg="record saved to $dev p2000-diag/${dir##*/} ($diag_files files) at $(diag_up) s"
	else
		dg_msg="saving the record to $dev FAILED at $(diag_up) s"
	fi
	if [ "${diag:-0}" = 1 ]; then dg_msg="$dg_msg; stick kept writable (p2000-diag.on: kernel log follows)"
	elif mount -o remount,ro "$dev" "$DIAG_MNT" 2>/dev/null; then dg_msg="$dg_msg; stick read-only now, safe to remove"
	else dg_msg="$dg_msg; stick still writable (remount refused)"; fi
	echo "$dg_msg" > "$DIAG_STATUS"
	diag_note "init: $dg_msg"
	say "diag: $dg_msg"
	echo "p2000 diag: $dg_msg"
	return 0
}
