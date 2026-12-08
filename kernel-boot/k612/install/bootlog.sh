# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# bootlog.sh (NAND-ROOT install kernel, /lib/p2000/bootlog.sh): what survives a
# boot whose access point failed. Sourced by init (install/init-nand.patch)
# after diag.sh and before wifi-watch.sh; defines functions only. The Wi-Fi
# watcher calls bl_event; /bin/p2000-bootlog shows what was saved.
# research/wifi-no-start-20261209.md.
#
# Everything else the unit records is in RAM (diag.sh) and is gone at power-off,
# so a boot without an access point left nothing to read on the next one. Kept
# here, in the flash state (the UBIFS volume p2000-state at /r/state,
# research/persistent-state.md), in its own 0700 directory diag/ (outside
# root/, so never bound or copied into the Debian root, never touched by
# p2000-state flash-sync):
#
#   history     one line per event, newest last, the last BL_HIST_KEEP kept:
#                 N KIND at=Ts steps=S usb=U cause=CODE k=KERNEL
#               N is the boot number (the last line's number + 1, fixed for
#               the boot at its first write; a boot that wrote nothing is not
#               counted). KIND: ok (the access point came up by itself: the
#               ONLY write of a healthy boot, one appended line of about 60
#               bytes), noap (not up at the watcher's deadline), recovered,
#               failed (a recovery round ended without it), gaveup (the
#               watcher's cap), down (it went away later). T is the uptime, S
#               and U the watcher's steps so far (all, and usb1 re-binds).
#               nosession (the access point is up, but no CarPlay session
#               started within the watcher's WW_SESSION_S; cause: nophone =
#               no phone connected over Bluetooth and none joined the access
#               point, btnosta = a phone connected over Bluetooth but none
#               joined, stanosession = a station joined but no session).
#   sess-N.txt  the record of a nosession boot: the newest BL_KEEP_SESS only,
#               in a slot of its own, so that a drive without the phone never
#               pushes out the record of a boot whose access point failed.
#   rec-N.txt   the record of boot N, written only for a KIND other than ok,
#               rewritten in place when the same boot has more to say (at most
#               BL_BOOT_RECS times), at most BL_REC_MAX bytes; the newest
#               BL_KEEP boots' records are kept. Contents: the event, the
#               watcher's status, carry/network status, which daemons run,
#               wlan0's state and the stations seen on it (a count), the
#               USB devices and their drivers, Bluetooth (adapters, bluetoothd,
#               powered/discoverable/pairable), LIVI's processes, the tails of
#               the autostart status, net.log, hostapd's logs, the RAM
#               record's events.log, LIVI's core log (its own stricter drop
#               rule) and the MCU log, and the kernel log filtered for
#               USB/musb/rtw88/UBI/NAND/Wi-Fi/Bluetooth/error lines.
#
# Never in it: the carry, LIVI's files, the flash state's own contents. Every
# line goes through diag.sh's diag_mask with the unit's live secrets loaded
# (lines holding the passphrase, a PSK or the credential are dropped, lines of
# the key=value secret form are dropped, IPv4/IPv6/MAC addresses are masked),
# then the network name's suffix (four digits of the MAC) and SSH key
# fingerprints are masked too.
#
# Write and wear budget. A healthy boot: one append (one 4 KiB data node, one
# inode node, flushed by the mount's -o sync: about three 2 KiB pages), and
# once in BL_HIST_TRIM - BL_HIST_KEEP boots a rewrite of at most 8 KiB. A
# failed boot: at most BL_BOOT_LINES lines and BL_BOOT_RECS records of at most
# BL_REC_MAX bytes (text, which UBIFS compresses). A boot with the access
# point up but no CarPlay session (also every drive without the phone): the ok
# line, one nosession line and one record. In all at most
# (BL_KEEP + BL_KEEP_SESS) x BL_REC_MAX + 8 KiB = 72 KiB of the volume, plus one record while
# it is replaced; nothing is written with less than BL_MIN_FREE_KB free, so the
# settings the volume exists for always have room. Every file is written as
# NAME.new, synced and renamed (as p2000-state does). Nothing is written
# without a flash state mounted read-write (no opt-in: no record), or with
# /run/p2000-bootlog.off or p2000-bootlog.off on a stick.
#
# BusyBox sh has no local variables and init sources this file into PID 1:
# every function that sets a variable has a SUBSHELL body, so nothing here can
# change a variable of init or of the watcher (nand-root.sh's state_migrate
# once overwrote init's loop counter that way).

# ---- PARAMETERS ---------------------------------------------------------------
BL_STATE=${BL_STATE:-/r/state}
BL_DIR=${BL_DIR:-$BL_STATE/diag}
BL_MOUNTS=${BL_MOUNTS:-/proc/mounts}
BL_RUN=${BL_RUN:-/run}
BL_STICK=${BL_STICK:-/mnt}
BL_KEEP=${BL_KEEP:-3}			# boots whose record is kept
BL_KEEP_SESS=${BL_KEEP_SESS:-1}		# nosession boots whose record is kept
BL_ROOT=${BL_ROOT:-/newroot}		# the Debian root (LIVI's core log)
# Bluetooth adapter state, asked of bluetoothd in the root (read only, bounded)
BL_BTSHOW=${BL_BTSHOW:-timeout 5 p2000-root bluetoothctl show}
BL_REC_MAX=${BL_REC_MAX:-16384}		# bytes per record
BL_HIST_KEEP=${BL_HIST_KEEP:-64}	# history lines kept at a trim
BL_HIST_TRIM=${BL_HIST_TRIM:-96}	# trim once there are more lines than this
BL_HIST_MAX=${BL_HIST_MAX:-8192}	# ... or more bytes than this
BL_BOOT_LINES=${BL_BOOT_LINES:-6}	# history lines one boot may add
BL_BOOT_RECS=${BL_BOOT_RECS:-3}		# record writes one boot may make
BL_MIN_FREE_KB=${BL_MIN_FREE_KB:-96}	# free space below which nothing is written
BL_PROC=${BL_PROC:-/proc}
# kernel log lines kept in a record (case-insensitive)
BL_KMSG_RE='usb|musb|rtw|ubi|nand|hostapd|wlan|cfg80211|bluetooth|hci|regulat|firmware|p2000-612|random:|panic|oops|error|fail|timed out|timeout|reset|unable'
# ---------------------------------------------------------------------------------

bl_off() { [ -e "$BL_RUN/p2000-bootlog.off" ] || [ -e "$BL_STICK/p2000-bootlog.off" ]; }
# the flash state is mounted read-write (the test p2000-state and flash-carry.sh use)
bl_mounted() { grep -q " $BL_STATE ubifs rw" "$BL_MOUNTS" 2>/dev/null && [ -d "$BL_STATE" ]; }
# bl_ready: writing is allowed and the directory is there (0700, not a link)
bl_ready() {
	bl_off && return 1
	bl_mounted || return 1
	[ ! -L "$BL_DIR" ] || return 1
	[ -d "$BL_DIR" ] || mkdir -m 700 "$BL_DIR" 2>/dev/null || return 1
	return 0
}
# free space in the flash state, KiB (df's "available")
bl_free_kb() { df -k "$BL_STATE" 2>/dev/null | sed -n '2p' | tr -s ' ' | cut -d' ' -f4; }
bl_free_ok() (
	bl_k=$(bl_free_kb)
	case $bl_k in '' | *[!0-9]*) exit 1 ;; esac
	[ "$bl_k" -ge "$BL_MIN_FREE_KB" ]
)
# bl_num TEXT: TEXT if it is 1..9 digits, else 0
bl_num() { case $1 in '' | *[!0-9]* | ??????????*) echo 0 ;; *) echo "$1" ;; esac; }

# bl_boot_n: this boot's number; fixed at its first use (a file in RAM).
bl_boot_n() (
	bl_n=; read -r bl_n 2>/dev/null < "$BL_RUN/p2000-bootlog.n"
	bl_n=$(bl_num "$bl_n")
	if [ "$bl_n" = 0 ]; then
		bl_l=$(tail -n 1 "$BL_DIR/history" 2>/dev/null)
		bl_n=$(bl_num "${bl_l%% *}")
		# a history that was lost: stay above the records that are there
		for bl_x in $(bl_recs rec) $(bl_recs sess); do
			[ "$bl_x" -le "$bl_n" ] || bl_n=$bl_x
		done
		bl_n=$((bl_n + 1))
		echo "$bl_n" > "$BL_RUN/p2000-bootlog.n"
	fi
	echo "$bl_n"
)

# bl_take NAME MAX: one of this boot's MAX writes of that kind (counted in
# RAM); 1 once they are used up.
bl_take() (
	bl_c=; read -r bl_c 2>/dev/null < "$BL_RUN/p2000-bootlog.$1"
	bl_c=$(bl_num "$bl_c")
	[ "$bl_c" -lt "$2" ] || exit 1
	echo $((bl_c + 1)) > "$BL_RUN/p2000-bootlog.$1"
)

# bl_line KIND AT STEPS USB CAUSE: one history line (codes and numbers only).
bl_line() (
	bl_ready || exit 1
	bl_h=$BL_DIR/history
	[ ! -L "$bl_h" ] || exit 1
	bl_take lines "$BL_BOOT_LINES" || exit 1
	bl_kind=$(printf '%s' "$1" | tr -c -d 'a-z' | cut -c1-12)
	bl_cause=$(printf '%s' "${5:-}" | tr -c -d 'a-z0-9' | cut -c1-16)
	bl_k=$(uname -r 2>/dev/null | tr -c -d 'A-Za-z0-9._-' | cut -c1-40)
	(umask 077; echo "$(bl_boot_n) ${bl_kind:-event} at=$(bl_num "${2:-}")s steps=$(bl_num "${3:-}") usb=$(bl_num "${4:-}") cause=${bl_cause:-none} k=${bl_k:-unknown}" >> "$bl_h") || exit 1
	sync
	bl_l=$(wc -l < "$bl_h" 2>/dev/null); bl_l=$((bl_l + 0))
	bl_b=$(wc -c < "$bl_h" 2>/dev/null); bl_b=$((bl_b + 0))
	if [ "$bl_l" -gt "$BL_HIST_TRIM" ] || [ "$bl_b" -gt "$BL_HIST_MAX" ]; then
		if (umask 077; tail -n "$BL_HIST_KEEP" "$bl_h" | tail -c "$BL_HIST_MAX" > "$bl_h.new") && sync && mv -f "$bl_h.new" "$bl_h"; then sync
		else rm -f "$bl_h.new"; fi
	fi
	exit 0
)

# ---- the record ---------------------------------------------------------------------
bl_cat() ( bl_v=; read -r bl_v 2>/dev/null < "$1"; echo "${bl_v:-$2}" )
bl_tail() { [ -f "$2" ] && tail -n "$1" "$2" 2>/dev/null; }
# bl_mask: diag.sh's rules (with the live secrets the caller loaded), then the
# network name's suffix and key fingerprints; long lines cut.
bl_mask() { diag_mask | sed -E 's/carplay_[0-9A-Fa-f]{4}/carplay_<id>/g; s/SHA256:[A-Za-z0-9+\/=]+/SHA256:<fp>/g' | cut -c1-240; }

# bl_state: names, states and log tails (masked by the caller). $1: the RAM
# record's directory (events.log).
bl_state() (
	bl_r=$DIAG_RUN bl_s=$DIAG_SYS bl_l=$DIAG_LOGS
	echo "== status"
	echo "root: $(cat "$bl_r/p2000-root.src" 2>/dev/null || echo none)"
	echo "carry: $([ -d "$DIAG_CARRY" ] && echo present || echo absent); started: $([ -e "$bl_r/p2000-carry.started" ] && echo yes || echo no); net status: $(cat "$bl_r/p2000-net.status" 2>/dev/null || echo 'not finished'); flash carry: $(cat "$bl_r/p2000-carry.why" 2>/dev/null || echo ok)"
	echo "watcher: $(cat "$bl_r/p2000-wifi.status" 2>/dev/null || echo 'no status')"
	echo "ssh wanted: $([ -e "$bl_r/p2000-ssh/want" ] && echo yes || echo no)"
	bl_p=
	for bl_n in hostapd udhcpd dropbear ifconfig p2000-ssh p2000-autostart livi-core livi-helperd livi-gst-host bluetoothd avahi-daemon avahi-publish-service openp2000-ui; do
		bl_c=0; for bl_q in $(pidof "$bl_n" 2>/dev/null); do bl_c=$((bl_c + 1)); done
		bl_p="$bl_p $bl_n=$bl_c"
	done
	echo "running:$bl_p"
	bl_q=; read -r bl_q 2>/dev/null < "${WW_VARRUN:-/var/run}/hostapd.pid"
	if [ -z "$bl_q" ]; then echo "hostapd pid file: none"
	elif kill -0 "$bl_q" 2>/dev/null; then echo "hostapd pid file: alive"
	else echo "hostapd pid file: stale (hostapd exited)"; fi
	echo "hostapd binary: $([ -x "${WW_HOSTAPD_BIN:-/run/p2000-modules/bin/hostapd}" ] && echo present || echo absent)"
	echo "entropy_avail: $(bl_cat "$BL_PROC/sys/kernel/random/entropy_avail" -)"
	grep -E '^(MemFree|MemAvailable):' "$BL_PROC/meminfo" 2>/dev/null | tr -s ' ' | tr '\n' ' '; echo
	echo "== wlan0"
	if [ -e "$bl_s/class/net/wlan0" ]; then
		for bl_a in operstate carrier flags; do echo "$bl_a $(cat "$bl_s/class/net/wlan0/$bl_a" 2>/dev/null || echo -)"; done
		ifconfig wlan0 2>&1 | head -n 8
		tail -n +3 "$BL_PROC/net/wireless" 2>/dev/null
		bl_c=0
		while read -r bl_a bl_b bl_f bl_d bl_e bl_i; do
			[ "$bl_i" = wlan0 ] && [ "$bl_f" != 0x0 ] && bl_c=$((bl_c + 1))
		done < "$BL_PROC/net/arp" 2>/dev/null
		echo "stations with an address on wlan0 (ARP): $bl_c; hostapd.log station events: $(grep -c -E 'AP-STA-(CONNECTED|DISCONNECTED)' "$bl_l/hostapd.log" 2>/dev/null || echo 0)"
	else
		echo "no wlan0"
	fi
	echo "== bluetooth"
	bl_c=
	for bl_d in "$bl_s"/class/bluetooth/hci*; do [ -e "$bl_d" ] && bl_c="$bl_c ${bl_d##*/}"; done
	echo "adapters:${bl_c:- none}"
	for bl_d in "$bl_s"/class/rfkill/rfkill*; do
		[ -e "$bl_d" ] && echo "rfkill ${bl_d##*/} $(cat "$bl_d/type" 2>/dev/null) soft $(cat "$bl_d/soft" 2>/dev/null) hard $(cat "$bl_d/hard" 2>/dev/null)"
	done
	if pidof bluetoothd > /dev/null 2>&1; then
		$BL_BTSHOW 2>&1 < /dev/null | grep -E 'Powered|Discoverable:|Pairable:|Discovering|No default controller|not available|rror' | sed 's/^[[:space:]]*//' | head -n 8
	else
		echo "bluetoothd is not running"
	fi
	echo "== LIVI"
	for bl_a in 'phone connected' 'active session' 'MFi auth' 'published _airplay'; do
		echo "core log has '$bl_a': $({ cat "$BL_ROOT/tmp/livi-core.log.1" "$BL_ROOT/tmp/livi-core.log"; } 2>/dev/null | grep -a -c "$bl_a")"
	done
	echo "== usb (bus-port vendor:product, interface driver)"
	for bl_d in "$bl_s"/bus/usb/devices/*; do
		[ -f "$bl_d/idVendor" ] || continue
		echo "${bl_d##*/} $(cat "$bl_d/idVendor"):$(cat "$bl_d/idProduct") speed $(cat "$bl_d/speed" 2>/dev/null || echo -) -> $(readlink -f "$bl_d" 2>/dev/null | sed 's#.*/platform/##')"
	done
	for bl_i in "$bl_s"/bus/usb/devices/*:*; do
		[ -e "$bl_i" ] || continue
		bl_dr=$(readlink "$bl_i/driver" 2>/dev/null); echo "${bl_i##*/} class $(cat "$bl_i/bInterfaceClass" 2>/dev/null) driver ${bl_dr##*/}"
	done
	for bl_d in "$bl_s"/bus/platform/devices/musb-hdrc.*; do
		[ -e "$bl_d" ] || continue
		echo "${bl_d##*/} -> $(readlink -f "$bl_d" | sed 's#.*/platform/##') driver $(readlink "$bl_d/driver" 2>/dev/null | sed 's#.*/##')"
	done
	echo "== autostart status (tail)"; bl_tail 12 "$bl_r/p2000-autostart.status"
	echo "== net.log (tail)"; bl_tail 25 "$bl_l/net.log"
	echo "== hostapd.log (tail)"; bl_tail 25 "$bl_l/hostapd.log"
	echo "== hostapd started by the watcher (tail)"; bl_tail 15 "$bl_l/hostapd-watch.log"
	echo "== events (tail)"; { cat "$1/events.log.1" "$1/events.log"; } 2>/dev/null | tail -n 60
	echo "== LIVI core log (tail)"; bl_tail 40 "$BL_ROOT/tmp/livi-core.log" | diag_mask livi
	echo "== bluetoothd log (tail)"; bl_tail 8 "$BL_ROOT/tmp/bluetoothd.log"
	echo "== mcu (tail)"; bl_tail 6 "$bl_l/mcu.log"
)

# bl_compose KIND AT STEPS USB CAUSE WHY: the whole record on stdout, masked,
# at most BL_REC_MAX bytes: the head and the state first, then as much of the
# filtered kernel log's end as still fits. Writes only into the RAM record's
# directory (a private 0700 one for the secrets list, removed again).
bl_compose() (
	bl_ev=$DIAG_DIR
	[ -d "$bl_ev" ] || mkdir -m 700 -p "$bl_ev" 2>/dev/null
	bl_t=$bl_ev/bl.${BL_TAG:-watch}
	rm -rf "$bl_t"; (umask 077; mkdir "$bl_t") || exit 1
	# diag_secrets and diag_mask keep their list in $DIAG_DIR: a private one
	# here, so that a dump init makes at the same moment is not disturbed
	DIAG_DIR=$bl_t
	diag_secrets
	if [ -f "$BL_STATE/wifi/passphrase" ] && [ ! -L "$BL_STATE/wifi/passphrase" ]; then
		bl_v=$(head -n 1 "$BL_STATE/wifi/passphrase" 2>/dev/null | tr -d '\r\n')
		[ "${#bl_v}" -lt 6 ] || printf '%s\n' "$bl_v" >> "$bl_t/.secrets"
		bl_v=
	fi
	{
		echo "P2000 boot record (masked: no addresses, no secrets). research/wifi-no-start-20261209.md"
		echo "boot ${BL_N:-?}: $(printf '%s' "$1" | tr -c -d 'a-z') at $(bl_num "${2:-}") s (uptime now $(diag_up) s); steps $(bl_num "${3:-}"), usb1 re-binds $(bl_num "${4:-}"); kernel $(uname -r 2>/dev/null)"
		echo "cause: ${5:-none}: ${6:-}"
		bl_state "$bl_ev"
	} 2>&1 | bl_mask | head -c $((BL_REC_MAX * 3 / 4)) > "$bl_t/rec"
	bl_b=$(wc -c < "$bl_t/rec"); bl_b=$((BL_REC_MAX - bl_b - 64))
	if [ "$bl_b" -gt 512 ]; then
		echo "== kernel log (filtered, the end that fits)" >> "$bl_t/rec"
		dmesg 2>/dev/null | grep -a -i -E "$BL_KMSG_RE" | bl_mask | tail -c "$bl_b" >> "$bl_t/rec"
	fi
	diag_secrets_drop
	head -c "$BL_REC_MAX" "$bl_t/rec"
	rm -rf "$bl_t"
)

# bl_recs [PREFIX]: the boot numbers that have a record (rec, or sess),
# oldest first.
bl_recs() (
	for bl_f in "$BL_DIR/${1:-rec}"-*.txt; do
		[ -f "$bl_f" ] && [ ! -L "$bl_f" ] || continue
		bl_x=${bl_f##*/"${1:-rec}"-}; bl_x=$(bl_num "${bl_x%.txt}")
		[ "$bl_x" = 0 ] || echo "$bl_x"
	done | sort -n
)
# bl_prune PREFIX KEEP: keep the newest KEEP records of that kind; drop what a
# power cut left behind.
bl_prune() (
	rm -f "$BL_DIR"/rec-*.txt.new "$BL_DIR"/sess-*.txt.new
	bl_all=$(bl_recs "$1")
	bl_c=0; for bl_x in $bl_all; do bl_c=$((bl_c + 1)); done
	for bl_x in $bl_all; do
		[ "$bl_c" -gt "$2" ] || break
		rm -f "$BL_DIR/$1-$bl_x.txt"; bl_c=$((bl_c - 1))
	done
	exit 0
)

# bl_record KIND AT STEPS USB CAUSE WHY: this boot's record, written or replaced.
bl_record() (
	bl_ready && bl_free_ok || exit 1
	bl_take recs "$BL_BOOT_RECS" || exit 1
	BL_N=$(bl_boot_n)
	bl_p=rec bl_k=$BL_KEEP
	[ "$1" != nosession ] || bl_p=sess bl_k=$BL_KEEP_SESS
	bl_o=$BL_DIR/$bl_p-$BL_N.txt
	[ ! -L "$bl_o" ] || exit 1
	if (umask 077; bl_compose "$@" > "$bl_o.new") && [ -s "$bl_o.new" ] && sync && mv -f "$bl_o.new" "$bl_o"; then sync
	else rm -f "$bl_o.new"; exit 1; fi
	bl_prune "$bl_p" "$bl_k"
	sync
	exit 0
)

# bl_event KIND AT STEPS USB CAUSE WHY: the watcher's one call. "ok" (the access
# point came up by itself) is one history line and nothing else; every other
# kind is a history line and the record. Never fails its caller.
bl_event() {
	case ${1:-} in
	ok) bl_line "$@" ;;
	*) bl_line "$@"; bl_record "$@" ;;
	esac
	return 0
}

# bl_show: the history and every kept record, for the stick dump (diag.sh,
# masked once more there) and p2000-bootlog. Reads only.
bl_show() (
	[ -d "$BL_DIR" ] && [ ! -L "$BL_DIR" ] || { echo "no boot records (no $BL_DIR)"; exit 0; }
	echo "== history (boot kind at steps usb cause kernel; newest last)"
	[ -f "$BL_DIR/history" ] && [ ! -L "$BL_DIR/history" ] && cat "$BL_DIR/history"
	for bl_p in rec sess; do
		for bl_x in $(bl_recs "$bl_p"); do
			echo "== $bl_p-$bl_x.txt"
			cat "$BL_DIR/$bl_p-$bl_x.txt"
		done
	done
)
