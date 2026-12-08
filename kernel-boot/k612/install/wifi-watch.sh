# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# wifi-watch.sh (NAND-ROOT install kernel, /lib/p2000/wifi-watch.sh): the
# access point's watcher and bounded self-recovery. Sourced by init
# (install/init-nand.patch) after flash-carry.sh and diag.sh; init starts
# wifi_watch once, in the background, before the network start. Defines
# functions only. research/wifi-recovery-and-diag.md (2026-12-06).
#
# Healthy = wlan0 exists, hostapd (pid file) is alive, the access point is
# up (wlan0's operstate "up": mac80211 turns the carrier on once the AP
# beacons; or, as a second opinion, hostapd's last AP event is AP-ENABLED),
# udhcpd runs, and Dropbear too while SSH is on (/bin/p2000-ssh's
# /run/p2000-ssh/want; off by default, Settings > SSH access). A good cold start reached that at 12.4 s (wlan0 8.2 s, access
# point 12.2 s, SSH 12.4 s); WW_DEADLINE_S (30 s) leaves 2.5 times that.
#
# Until healthy or the deadline: a check every 2 s (reads only, no action).
# At the deadline, and afterwards every WW_PERIOD_S (10 s) with two unhealthy
# checks in a row: the cause is classified and logged (ww_classify), and the
# cheapest step that applies is taken, then the next one if the cause stays:
#
#   1 hostapd   kill and restart hostapd (wlan0 present, net step done)
#   2 net       the network step again: wlan0 address, hostapd, udhcpd and
#               (SSH on) Dropbear through "p2000-ssh ensure", each only if it
#               is not running (net_up's commands)
#   3 driver    rtw88's USB interface unbound and bound again (firmware
#               loaded anew, a new wlan0); authorized 0/1 if it will not bind
#   4 usb1      the usb1 controller (e0400000.usb) re-initialised through its
#               driver: musb-hdrc unbound and bound, so the glue's set_mode
#               soft-resets the controller and power-cycles VBUS (GPIO 117,
#               10 ms low, 300 ms settle), exactly as at boot. GPIO 117 is
#               never touched directly (the glue owns it).
#
# Bounded: WW_MAX_ACTIONS (6) steps per boot in all, at most WW_MAX_USB (2) of
# them step 4. When every step that applies has been tried, the next round
# starts WW_RETRY_S (60 s) later at the earliest; once the cap is reached the
# watcher only records state changes. Steps 1 and 2 never run while init's
# own network start is still running (it would race them); steps 3 and 4
# may (they only make the wlan0 it waits for appear). Nothing here writes
# NAND or sends anything to the MCU. After a recovery, if the autostart had
# skipped LIVI for want of the carry, it is started late (p2000-autostart
# livi-late). Off: /run/p2000-wifi-watch.off, or p2000-wifi-watch.off on a
# stick (checked before every step; the state is still recorded).
# Everything goes to the RAM record (diag_note) and /run/p2000-wifi.status.
#
# A network start that never finishes (research/wifi-no-start-20261209.md):
# while init's net_up runs, no step applies, and before 2026-12-09 that stayed
# so for the whole run if net_up hung in "ifconfig wlan0 up" (rtw88's power-on
# and firmware download over usb1) or in hostapd before it went to the
# background. Now, WW_NETSTUCK_S (60 s; a good start needs 8 s) after the
# network start was first seen running, the cause becomes "netstuck" and ONE
# step per boot is allowed for it: the ifconfig, and a hostapd that has no
# live pid file, are killed (never anything else), so that net_up carries on
# to its own failure handling and writes its status; the ladder above then
# applies as for any failed start. Nothing is started by that step, so there
# is still never a second hostapd.
#
# What survives the boot (bootlog.sh, the flash state, only if it is mounted
# read-write): one history line when the access point first comes up by
# itself (the only write of a healthy boot), and for a boot whose access
# point was not up at the deadline, or went away later, a history line and
# the record at the deadline and again after each recovery round that changes
# the outcome (ww_persist; bounded there). The watcher itself writes no NAND.
#
# Up, but nobody came (ww_session_check): once per boot, WW_SESSION_S (240 s)
# after the start, with the access point healthy, LIVI's core log is looked at
# (reads only). Without an "active session" line the fact is noted and one
# "nosession" history line and record are kept, with the cause: nophone (no
# "phone connected" over Bluetooth, no station on wlan0), btnosta (a phone
# connected over Bluetooth, no station joined) or stanosession (a station
# joined, no session). No step is taken for it: a drive without the phone looks
# the same. A station = an AP-STA-CONNECTED line in hostapd's log or a
# complete ARP entry on wlan0.

# ---- PARAMETERS ---------------------------------------------------------------
WW_DEADLINE_S=${WW_DEADLINE_S:-30}
WW_PERIOD_S=${WW_PERIOD_S:-10}
WW_BOOT_POLL_S=${WW_BOOT_POLL_S:-2}
WW_MAX_ACTIONS=${WW_MAX_ACTIONS:-6}
WW_MAX_USB=${WW_MAX_USB:-2}
WW_SETTLE_S=${WW_SETTLE_S:-15}		# per step: wait for health before the next
WW_WLAN_S=${WW_WLAN_S:-20}		# after steps 3/4: wait for wlan0
WW_CTRL=${WW_CTRL:-e0400000.usb}	# usb1, the soldered Wi-Fi chip's controller
WW_DRV=${WW_DRV:-rtw_8821cu}
WW_SYS=${WW_SYS:-/sys}
WW_CARRY=${WW_CARRY:-/carry}
WW_RUN=${WW_RUN:-/run}
WW_VARRUN=${WW_VARRUN:-/var/run}
WW_LOGS=${WW_LOGS:-/var/log}
WW_TMP=${WW_TMP:-/tmp}
WW_HOSTAPD_BIN=${WW_HOSTAPD_BIN:-/run/p2000-modules/bin/hostapd}
WW_STICK=${WW_STICK:-/mnt}
WW_DATA=${WW_DATA:-/data}		# net_up's paths for the leases and the credential
WW_HOME=${WW_HOME:-/root}
WW_LEASES=${WW_LEASES:-/var/lib/misc}
WW_RETRY_S=${WW_RETRY_S:-60}		# after every step failed: a new round this much later
WW_SSHRUN=${WW_SSHRUN:-/run/p2000-ssh}	# p2000-ssh's RAM state: "want" while SSH is on
WW_SSH=${WW_SSH:-p2000-ssh}		# starts Dropbear (ensure: only if SSH is on)
WW_NETSTUCK_S=${WW_NETSTUCK_S:-60}	# init's network start running this long: stuck
WW_SESSION_S=${WW_SESSION_S:-240}	# no CarPlay session by then: recorded (no step)
WW_ROOT=${WW_ROOT:-/newroot}		# the Debian root (LIVI's core log in its /tmp)
WW_PROC=${WW_PROC:-/proc}
# ---------------------------------------------------------------------------------

ww_actions=0 ww_usb=0 ww_step=0 ww_gave_up= ww_last= ww_livi_done= ww_retry_at=0 ww_net_before=0
ww_netwait_at= ww_unstuck= ww_pers= ww_before=0 ww_sess_done=

ww_up() { wv_u=; read -r wv_u _ 2>/dev/null < /proc/uptime; echo "${wv_u%%.*}"; }
ww_log() { diag_note "wifi: $*"; }
ww_status() { echo "$*" > "$WW_RUN/p2000-wifi.status"; }
ww_alive() { wv_p=; read -r wv_p 2>/dev/null < "$1"; [ -n "$wv_p" ] && kill -0 "$wv_p" 2>/dev/null; }
ww_read() { wv_v=; read -r wv_v 2>/dev/null < "$1"; echo "$wv_v"; }
ww_running() { pidof "$1" > /dev/null 2>&1; }
ww_off() { [ -e "$WW_RUN/p2000-wifi-watch.off" ] || [ -e "$WW_STICK/p2000-wifi-watch.off" ]; }

# The USB root hub of usb1 (usbN) and the devices on it.
ww_bus() {
	for wv_h in "$WW_SYS"/bus/usb/devices/usb[0-9]*; do
		case $(readlink -f "$wv_h" 2>/dev/null) in */"$WW_CTRL"/*) echo "${wv_h##*usb}"; return 0 ;; esac
	done
	return 1
}
# ww_dev: sets ww_d (the first device on usb1, e.g. 2-1) and ww_if (its first
# interface, 2-1:1.0) and ww_ids (vendor:product); 1 if there is none.
ww_dev() {
	ww_d= ww_if= ww_ids=
	wv_b=$(ww_bus) || return 1
	for wv_d in "$WW_SYS"/bus/usb/devices/"$wv_b"-*; do
		case ${wv_d##*/} in *:*) continue ;; esac
		[ -f "$wv_d/idVendor" ] || continue
		ww_d=${wv_d##*/} ww_ids="$(ww_read "$wv_d/idVendor"):$(ww_read "$wv_d/idProduct")"
		ww_if=$ww_d:1.0
		return 0
	done
	return 1
}
ww_bound() { [ "$(readlink "$WW_SYS/bus/usb/devices/$ww_if/driver" 2>/dev/null | sed 's#.*/##')" = "$WW_DRV" ]; }

# ww_classify: sets ww_cause (a code) and ww_why (one line); 0 = healthy.
# ww_first: the cheapest step for that cause (0 = none can help).
ww_classify() {
	ww_first=0
	wv_net_done=0; [ -f "$WW_RUN/p2000-net.status" ] && wv_net_done=1
	if [ ! -e "$WW_SYS/class/net/wlan0" ]; then
		if ! ww_dev; then
			ww_cause=nousb ww_why="no USB device on usb1 ($WW_CTRL): the Wi-Fi chip did not enumerate" ww_first=4
		elif ww_bound; then
			ww_cause=nowlan ww_why="$WW_DRV bound to $ww_if ($ww_ids) but no wlan0" ww_first=3
		else
			ww_cause=unbound ww_why="Wi-Fi chip $ww_d ($ww_ids) present, $WW_DRV not bound (probe or firmware failed: kernel log)" ww_first=3
		fi
		return 1
	fi
	if [ ! -d "$WW_CARRY" ]; then
		if [ "$wv_net_done" = 1 ]; then
			ww_cause=nocarry ww_why="no carry: $(ww_read "$WW_RUN/p2000-carry.why")"
		else
			ww_cause=carrywait ww_why="the carry is still being built"
		fi
		return 1
	fi
	if [ ! -x "$WW_HOSTAPD_BIN" ]; then
		ww_cause=nohostapd ww_why="no hostapd yet: the modules image is not attached (autostart status)"
		return 1
	fi
	if [ "$wv_net_done" = 0 ]; then
		[ -n "$ww_netwait_at" ] || ww_netwait_at=$(ww_up)
		if [ $(($(ww_up) - ww_netwait_at)) -ge "$WW_NETSTUCK_S" ]; then
			ww_cause=netstuck ww_why="init's network start has not finished $WW_NETSTUCK_S s after it began (running:$(ww_net_children))"
			# one step per boot: stop what it hangs in (ww_step_unstick)
			[ -n "$ww_unstuck" ] || ww_first=1
			return 1
		fi
		ww_cause=netwait ww_why="init's network start is still running"
		return 1
	fi
	if ! ww_alive "$WW_VARRUN/hostapd.pid"; then
		ww_cause=hostapd ww_why="hostapd is not running (last: $(ww_hostapd_last))" ww_first=1
		return 1
	fi
	wv_os=$(ww_read "$WW_SYS/class/net/wlan0/operstate")
	if [ "$wv_os" != up ] && [ "$wv_os" != unknown ] && ! ww_ap_enabled; then
		ww_cause=apdown ww_why="hostapd runs but the access point is not up (wlan0 $wv_os; last: $(ww_hostapd_last))" ww_first=1
		return 1
	fi
	if ! ww_running udhcpd; then
		ww_cause=dhcp ww_why="udhcpd is not running" ww_first=2
		return 1
	fi
	if [ -e "$WW_SSHRUN/want" ] && ! ww_alive "$WW_VARRUN/dropbear.pid"; then
		ww_cause=ssh ww_why="SSH is on but Dropbear is not running" ww_first=2
		return 1
	fi
	ww_cause=ok ww_why="access point up"
	return 0
}
# the last AP event in hostapd's log is AP-ENABLED (a second opinion before
# a running hostapd is called down: operstate "up" is inferred, not measured)
ww_ap_enabled() {
	[ "$(grep -o -E 'AP-ENABLED|AP-DISABLED|INTERFACE-DISABLED|CTRL-EVENT-TERMINATING' "$WW_LOGS/hostapd.log" 2>/dev/null | tail -n 1)" = AP-ENABLED ]
}
# the last hostapd event or error line (no addresses: masked in the dump anyway)
ww_hostapd_last() {
	wv_l=$(grep -E 'AP-ENABLED|AP-DISABLED|INTERFACE-DISABLED|TERMINATING|[Ff]ail|[Ee]rror|not allowed|[Cc]ould not' "$WW_LOGS/hostapd.log" 2>/dev/null | tail -n 1 | cut -c1-160)
	echo "${wv_l:-no hostapd log}"
}

# which of net_up's commands are running now (names only)
ww_net_children() {
	wv_c=
	for wv_n in ifconfig hostapd udhcpd p2000-ssh; do ww_running "$wv_n" && wv_c="$wv_c $wv_n"; done
	echo "${wv_c:- none of ifconfig, hostapd, udhcpd, p2000-ssh}"
}

# ww_persist KIND: the flash state's boot history and record (bootlog.sh), if
# init sourced it; ww_pers keeps the last kind. Never fails the watcher.
ww_persist() {
	ww_pers=$1
	type bl_event > /dev/null 2>&1 || return 0
	bl_event "$1" "$(ww_up)" "$ww_actions" "$ww_usb" "$ww_cause" "$ww_why"
	return 0
}

# LIVI's core log holds a line matching $1
ww_core_has() { cat "$WW_ROOT/tmp/livi-core.log.1" "$WW_ROOT/tmp/livi-core.log" 2>/dev/null | grep -q -a -E "$1"; }
# a station joined the access point at some time this boot
ww_sta_seen() {
	grep -q 'AP-STA-CONNECTED' "$WW_LOGS/hostapd.log" 2>/dev/null && return 0
	[ -r "$WW_PROC/net/arp" ] || return 1
	while read -r wv_a wv_b wv_f wv_c wv_d wv_e; do
		[ "$wv_e" = wlan0 ] && [ "$wv_f" != 0x0 ] && return 0
	done < "$WW_PROC/net/arp"
	return 1
}
# ww_session_check: once per boot, with the access point healthy (see the top).
ww_session_check() {
	[ -z "$ww_sess_done" ] && [ "$(ww_up)" -ge "$WW_SESSION_S" ] || return 0
	ww_sess_done=1
	ww_core_has 'active session' && { ww_log "a CarPlay session started within $WW_SESSION_S s"; return 0; }
	if ww_sta_seen; then wv_k=stanosession wv_w="a station joined the access point but no CarPlay session started"
	elif ww_core_has 'phone connected'; then wv_k=btnosta wv_w="a phone connected over Bluetooth but none joined the access point"
	else wv_k=nophone wv_w="no phone connected over Bluetooth and none joined the access point"; fi
	ww_log "access point up, but no CarPlay session $WW_SESSION_S s after the start: $wv_w (recorded; no step)"
	type bl_event > /dev/null 2>&1 || return 0
	bl_event nosession "$(ww_up)" "$ww_actions" "$ww_usb" "$wv_k" "$wv_w"
	return 0
}

# ---- the steps ----------------------------------------------------------------------
ww_kill() {	# ww_kill NAME PIDFILE: stop it, at most ~3 s
	wv_p=; read -r wv_p 2>/dev/null < "$2"
	[ -n "$wv_p" ] && kill "$wv_p" 2>/dev/null
	for wv_q in $(pidof "$1" 2>/dev/null); do kill "$wv_q" 2>/dev/null; done
	wv_i=0; while ww_running "$1" && [ "$wv_i" -lt 6 ]; do sleep 0.5; wv_i=$((wv_i + 1)); done
	for wv_q in $(pidof "$1" 2>/dev/null); do kill -9 "$wv_q" 2>/dev/null; done
	rm -f "$2"
}
ww_ifup() {
	read -r addr mask < "$WW_CARRY/wlan0.addr" && ifconfig wlan0 "$addr" netmask "$mask" up
}
# hostapd as net_up starts it (same arguments, same fallback to the essential
# settings; install/wifi-test.sh checks that the command lines match init's).
ww_hostapd_start() {
	c=$WW_CARRY
	mkdir -p "$WW_VARRUN/hostapd"
	# (its messages before it goes to the background: the watcher's own output
	# goes nowhere, so they are kept in RAM; diag_mask covers them in a dump)
	hostapd -B -t -f /var/log/hostapd.log -P /var/run/hostapd.pid $c/hostapd.conf >> "$WW_LOGS/hostapd-watch.log" 2>&1 && return 0
	(umask 077; grep -E '^(interface|driver|ctrl_interface|ssid|hw_mode|channel|ieee80211n|ht_capab|wmm_enabled|auth_algs|wpa|wpa_passphrase|wpa_key_mgmt|wpa_pairwise|rsn_pairwise|ignore_broadcast_ssid|dtim_period|preamble)=' \
		$c/hostapd.conf > /tmp/hostapd-essential.conf)
	hostapd -B -t -f /var/log/hostapd.log -P /var/run/hostapd.pid /tmp/hostapd-essential.conf >> "$WW_LOGS/hostapd-watch.log" 2>&1
}
# init's network start is stuck: stop the command it hangs in, start nothing.
# Only ifconfig, and hostapd while it has no live pid file (still in the
# foreground of net_up); a hostapd that is serving is left alone.
ww_step_unstick() {
	ww_unstuck=1
	wv_k=
	if ww_running ifconfig; then ww_kill ifconfig "$WW_VARRUN/ifconfig.none"; wv_k="$wv_k ifconfig"; fi
	if ww_running hostapd && ! ww_alive "$WW_VARRUN/hostapd.pid"; then ww_kill hostapd "$WW_VARRUN/hostapd.pid"; wv_k="$wv_k hostapd"; fi
	if [ -z "$wv_k" ]; then ww_log "step unstick: nothing to stop (running:$(ww_net_children))"; return 1; fi
	ww_log "step unstick: stopped$wv_k; init's network start carries on by itself"
	return 0
}
ww_step_hostapd() {
	ww_kill hostapd "$WW_VARRUN/hostapd.pid"
	ww_ifup || { ww_log "step hostapd: ifconfig wlan0 failed"; return 1; }
	ww_hostapd_start || { ww_log "step hostapd: hostapd did not start (last: $(ww_hostapd_last))"; return 1; }
}
# The network step: what net_up does after wlan0 appeared, each part only if
# it is not running ($1 = new: wlan0 is a new device, restart hostapd and udhcpd).
ww_step_net() {
	c=$WW_CARRY
	ww_ifup || { ww_log "step net: ifconfig wlan0 failed"; return 1; }
	if [ "${1:-}" = new ] || ! ww_alive "$WW_VARRUN/hostapd.pid" ||
	   [ "$(ww_read "$WW_SYS/class/net/wlan0/operstate")" != up ]; then
		ww_kill hostapd "$WW_VARRUN/hostapd.pid"
		ww_hostapd_start || { ww_log "step net: hostapd did not start (last: $(ww_hostapd_last))"; return 1; }
	fi
	# a new wlan0: udhcpd's socket belonged to the old one
	[ "${1:-}" = new ] && ww_kill udhcpd "$WW_VARRUN/udhcpd.none"
	if ! ww_running udhcpd; then
		mkdir -p "$WW_DATA" "$WW_LEASES" && touch "$WW_LEASES/udhcpd.leases" "$WW_DATA/udhcpd.leases"
		udhcpd $c/udhcpd.conf || ww_log "step net: udhcpd did not start"
	fi
	# SSH only while it is on (p2000-ssh decides and starts it, as at boot)
	if [ -e "$WW_SSHRUN/want" ] && ! ww_alive "$WW_VARRUN/dropbear.pid"; then
		"$WW_SSH" ensure > /dev/null 2>&1 || ww_log "step net: dropbear did not start (p2000-ssh ensure)"
	fi
	return 0
}
ww_wait_wlan() {
	wv_i=0
	while [ ! -e "$WW_SYS/class/net/wlan0" ] && [ "$wv_i" -lt "$WW_WLAN_S" ]; do sleep 1; wv_i=$((wv_i + 1)); done
	[ -e "$WW_SYS/class/net/wlan0" ]
}
# after steps 3/4: wlan0 back, then the network step if init's had already
# finished before the step (otherwise init's own start, which was still
# waiting for wlan0, carries on by itself: no second hostapd).
ww_after_usb() {
	ww_wait_wlan || { ww_log "$1: no wlan0 within $WW_WLAN_S s"; return 1; }
	ww_log "$1: wlan0 back at $(ww_up) s"
	[ -d "$WW_CARRY" ] && [ "$ww_net_before" = 1 ] || return 0
	ww_step_net new
}
ww_step_driver() {
	if ! ww_dev; then ww_log "step driver: no USB device on usb1"; return 1; fi
	wv_drv=$WW_SYS/bus/usb/drivers/$WW_DRV
	if ww_bound; then echo "$ww_if" > "$wv_drv/unbind" 2>/dev/null; sleep 1; fi
	if ! echo "$ww_if" > "$wv_drv/bind" 2>/dev/null; then
		# will not bind: let the USB core re-read the device and re-probe
		ww_log "step driver: bind $ww_if refused; authorized 0/1 on $ww_d"
		echo 0 > "$WW_SYS/bus/usb/devices/$ww_d/authorized" 2>/dev/null
		sleep 1
		echo 1 > "$WW_SYS/bus/usb/devices/$ww_d/authorized" 2>/dev/null
	fi
	ww_after_usb "step driver"
}
# the musb-hdrc device of usb1 (musb-hdrc.N.auto under e0400000.usb)
ww_musb() {
	for wv_m in "$WW_SYS"/bus/platform/devices/musb-hdrc.*; do
		case $(readlink -f "$wv_m" 2>/dev/null) in */"$WW_CTRL"/*) echo "${wv_m##*/}"; return 0 ;; esac
	done
	return 1
}
ww_step_usb() {
	wv_m=$(ww_musb) || { ww_log "step usb1: no musb-hdrc device under $WW_CTRL"; return 1; }
	wv_p=$WW_SYS/bus/platform/drivers/musb-hdrc
	ww_usb=$((ww_usb + 1))
	echo "$wv_m" > "$wv_p/unbind" 2>/dev/null || ww_log "step usb1: unbind $wv_m refused"
	sleep 1
	echo "$wv_m" > "$wv_p/bind" 2>/dev/null || { ww_log "step usb1: bind $wv_m refused (usb1 is now off until a restart)"; return 1; }
	ww_after_usb "step usb1"
}

# ww_act STEP: one step, counted; logged with the kernel log before it.
ww_act() {
	ww_actions=$((ww_actions + 1))
	ww_net_before=0; [ -f "$WW_RUN/p2000-net.status" ] && ww_net_before=1
	diag_snap "before-step-$ww_actions-$1"
	ww_log "action $ww_actions/$WW_MAX_ACTIONS at $(ww_up) s: step $1 for '$ww_cause' ($ww_why)"
	say "wifi: $ww_why; recovery step $1 ($ww_actions of at most $WW_MAX_ACTIONS)"
	case $1 in
	1) if [ "$ww_cause" = netstuck ]; then ww_step_unstick; else ww_step_hostapd; fi ;;
	2) ww_step_net ;;
	3) ww_step_driver ;;
	4) ww_step_usb ;;
	esac
	wv_r=$?
	ww_log "step $1 returned $wv_r"
	return $wv_r
}

# ww_recover: one episode. From the cause's cheapest step upwards until
# healthy, a cause no step can help, every step tried, or the cap.
ww_recover() {
	ww_step=0
	while :; do
		ww_classify && return 0
		# (netstuck has a first step only until its one step ran: never step 2,
		# which would start a second hostapd beside init's)
		if [ "$ww_first" = 0 ]; then ww_log "cause '$ww_cause': $ww_why (no recovery step applies)"; return 1; fi
		wv_s=$ww_first; [ "$wv_s" -gt "$ww_step" ] || wv_s=$((ww_step + 1))
		[ "$wv_s" = 4 ] && [ "$ww_usb" -ge "$WW_MAX_USB" ] && wv_s=5
		if [ "$wv_s" -gt 4 ]; then
			ww_retry_at=$(($(ww_up) + WW_RETRY_S))
			ww_log "every step that applies was tried for '$ww_cause' ($ww_why); next round after $ww_retry_at s"
			say "wifi: no access point after recovery steps ($ww_why); next round in $WW_RETRY_S s"
			return 1
		fi
		if [ "$ww_actions" -ge "$WW_MAX_ACTIONS" ]; then
			ww_gave_up="the cap of $WW_MAX_ACTIONS steps is reached"; break
		fi
		if ww_off; then ww_log "cause '$ww_cause': $ww_why; recovery off (p2000-wifi-watch.off)"; return 1; fi
		ww_step=$wv_s
		ww_status "recovering: step $wv_s for $ww_cause ($ww_actions/$WW_MAX_ACTIONS steps, $ww_usb usb1)"
		ww_act "$wv_s"
		# settle: healthy within WW_SETTLE_S, else the next step
		wv_i=0
		while [ "$wv_i" -lt "$WW_SETTLE_S" ]; do
			ww_classify && { ww_log "recovered by step $wv_s at $(ww_up) s"; say "wifi: access point back after recovery step $wv_s"; return 0; }
			case $ww_cause in netwait | netstuck | carrywait | nohostapd) ;; *) [ "$wv_i" -ge 5 ] && [ "$wv_s" -lt "$ww_first" ] && break ;; esac
			sleep 1; wv_i=$((wv_i + 1))
		done
	done
	ww_log "giving up at $(ww_up) s: $ww_gave_up; last cause '$ww_cause': $ww_why"
	say "wifi: no access point; recovery stopped ($ww_gave_up): $ww_why"
	return 1
}

# LIVI late: the autostart skipped LIVI because the carry was not there yet.
ww_livi() {
	[ -z "$ww_livi_done" ] || return 0
	grep -q '^[0-9.]* done ' "$WW_RUN/p2000-autostart.status" 2>/dev/null || return 0
	grep -q -E '^[0-9.]* (config skipped|livi not started)' "$WW_RUN/p2000-autostart.status" 2>/dev/null || return 0
	ww_livi_done=1
	ww_log "the autostart skipped LIVI (no carry then): starting it late"
	p2000-autostart livi-late >> "$WW_LOGS/p2000-autostart.log" 2>&1 < /dev/null
	ww_log "livi-late returned $?"
}

# ww_note_state: record a change of the classification (once per change).
ww_note_state() {
	[ "$ww_cause" = "$ww_last" ] && return 0
	ww_last=$ww_cause
	ww_log "state at $(ww_up) s: $ww_cause ($ww_why)"
}

# ww_persist_round STEPS_BEFORE: after a recovery round, its outcome, once per
# change of outcome; a round that took no step and changed nothing says nothing
# new (the state before it is already recorded).
ww_persist_round() {
	if [ "$ww_cause" = ok ]; then wv_k=recovered
	elif [ -n "$ww_gave_up" ]; then wv_k=gaveup
	else wv_k=failed; [ "$ww_actions" != "$1" ] || return 0; fi
	[ "$wv_k" = "$ww_pers" ] || ww_persist "$wv_k"
	return 0
}

wifi_watch() {
	ww_status "booting"
	# boot: reads only, until healthy or the deadline
	while ! ww_classify && [ "$(ww_up)" -lt "$WW_DEADLINE_S" ]; do
		ww_note_state; sleep "$WW_BOOT_POLL_S"
	done
	ww_note_state
	diag_snap "deadline-$(ww_up)s"
	if [ "$ww_cause" = ok ]; then
		ww_log "access point up by $(ww_up) s"
		ww_persist ok
	else
		# a start still in progress gets up to 30 s more before anything is done
		wv_i=0
		while ! ww_classify && [ "$wv_i" -lt 15 ]; do
			case $ww_cause in netwait | carrywait | nohostapd) ;; *) break ;; esac
			sleep 2; wv_i=$((wv_i + 1))
		done
		ww_note_state
		if [ "$ww_cause" = ok ]; then
			ww_persist ok
		else
			ww_log "not up at the deadline ($(ww_up) s): $ww_cause ($ww_why)"
			ww_persist noap
			ww_before=$ww_actions
			ww_recover
			ww_persist_round "$ww_before"
		fi
	fi
	[ "$ww_cause" = ok ] && ww_livi
	wv_bad=0
	while :; do
		if [ -n "$ww_gave_up" ]; then ww_status "gave up: $ww_gave_up; now $ww_cause ($ww_why)"
		elif [ "$ww_cause" = ok ]; then ww_status "ok at $(ww_up) s ($ww_actions steps taken)"
		else ww_status "not ok: $ww_cause ($ww_why)"; fi
		sleep "$WW_PERIOD_S"
		if ww_classify; then
			wv_bad=0; ww_note_state; ww_livi; ww_session_check
			# up by itself after a failure that was recorded
			case $ww_pers in ok | recovered) ;; *) ww_persist recovered ;; esac
			continue
		fi
		ww_note_state
		wv_bad=$((wv_bad + 1))
		# (a cause no step can help is recorded by ww_note_state only)
		[ "$wv_bad" -ge 2 ] && [ "$ww_first" != 0 ] && [ -z "$ww_gave_up" ] && [ "$(ww_up)" -ge "$ww_retry_at" ] || continue
		ww_log "unhealthy twice in a row: $ww_cause ($ww_why)"
		# it was up and went away: the state before any step
		case $ww_pers in ok | recovered) ww_persist down ;; esac
		ww_before=$ww_actions
		ww_recover && ww_livi
		ww_persist_round "$ww_before"
		wv_bad=0
	done
}

# init: start it once, in the background, its output in the record only.
wifi_watch_start() {
	[ -e "$WW_RUN/p2000-wifi.watch" ] && return 0
	: > "$WW_RUN/p2000-wifi.watch"
	(wifi_watch > /dev/null 2>&1 < /dev/null) &
}
