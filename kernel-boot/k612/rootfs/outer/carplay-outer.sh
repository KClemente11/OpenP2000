#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# carplay-outer.sh prep | keys | stats - runs ON THE UNIT (BusyBox ash in the
# initramfs, outside the stick root); uploaded and run by unit.sh. Each part is
# safe to repeat.
#   prep   quiet console, fbcon unbound and the screen cleared (once), the
#          network buffer sysctls and the host name
#   keys   bind-mount the MCU key FIFO into the stick root; make sure the key
#          listener runs with the CarPlay key map (restart it only if it differs)
#   stats  read-only: decoded pictures per second over 5 s (vdec interrupts),
#          UDP drops, UART counters, memory
set -u
MAP=03:RotateLeft,04:RotateRight,01:Up,02:Down,0c:Left,0d:Right,05:Enter,06:Back,09:Next,08:Previous,17:Voice
MARK=/tmp/kboot/.fb-cleared

say() { echo "  $*"; }

prep() {
	dmesg -n 1
	n=0
	for v in /sys/class/vtconsole/vtcon*; do
		[ -e "$v/name" ] || continue
		case "$(cat "$v/name")" in
		*"frame buffer"*)
			if [ "$(cat "$v/bind")" = 1 ]; then echo 0 > "$v/bind"; n=$((n + 1)); fi ;;
		esac
	done
	say "console: kernel messages to level 1; $n framebuffer console(s) unbound"
	if [ ! -e "$MARK" ] || [ "$n" -gt 0 ]; then
		# the text console drew over the video layer; alpha 0 lets the video show through
		dd if=/dev/zero of=/dev/fb0 bs=5120 count=480 2> /dev/null && say "fb0 cleared" || say "warning: could not clear fb0"
		mkdir -p /tmp/kboot && : > "$MARK"
	else
		say "fb0 already cleared"
	fi
	# Socket receive limits come from the init (sized for k612 patch 0013, which gives
	# received frames a right-sized buffer). RMEM_WORKAROUND=1 applies the large values
	# that were needed before that patch (docs/KERNEL_612.md, first CarPlay session).
	if [ "${RMEM_WORKAROUND:-0}" = 1 ]; then
		echo 4194304 > /proc/sys/net/core/rmem_max; echo 4194304 > /proc/sys/net/core/rmem_default
		echo "4096 2097152 6291456" > /proc/sys/net/ipv4/tcp_rmem
	fi
	hostname openp2000
	say "sysctl: rmem_default/rmem_max $(cat /proc/sys/net/core/rmem_default)/$(cat /proc/sys/net/core/rmem_max), tcp_rmem $(cat /proc/sys/net/ipv4/tcp_rmem); hostname $(hostname)"
}

keys() {
	[ -p /run/p2000-keys ] || mkfifo -m 600 /run/p2000-keys
	if grep -q ' /newroot/run/p2000-keys ' /proc/mounts; then
		say "FIFO already bind-mounted into the stick root"
	else
		touch /newroot/run/p2000-keys && mount -o bind /run/p2000-keys /newroot/run/p2000-keys || { echo "carplay-outer: FIFO bind mount failed" >&2; exit 1; }
		say "FIFO bind-mounted into the stick root"
	fi
	pid=$(pidof p2000-mculisten | cut -d' ' -f1)
	if [ -n "$pid" ]; then
		set -- $(tr '\000' ' ' < "/proc/$pid/cmdline")
		dev=$2; arg3=$3
		# The listener splits map= in place (each ',' becomes a NUL), so /proc shows the
		# entries after map= as separate arguments: join them again. Read whole, every
		# boot restarted the listener (kill, 1 s, start, 1 s) before CarPlay's core.
		cur= inmap=
		for a in "$@"; do
			case $a in
			map=*) cur=${a#map=}; inmap=1 ;;
			*=*) inmap= ;;
			*) [ -n "$inmap" ] && cur="$cur,$a" ;;
			esac
		done
		if [ "$cur" = "$MAP" ]; then
			say "key listener already has the CarPlay map"
			return 0
		fi
		kill "$pid"; sleep 1
		kill -0 "$pid" 2> /dev/null && { kill -9 "$pid"; sleep 1; }
		say "key listener restarted with the CarPlay map (was: ${cur:-none})"
	else
		dev=; arg3=0
		for t in /sys/class/tty/ttyAMA*; do
			case "$(readlink -f "$t/device")" in *e8000000*) dev=/dev/${t##*/} ;; esac
		done
		[ -n "$dev" ] || { echo "carplay-outer: MCU UART (e8000000) not found" >&2; exit 1; }
		say "no key listener running; starting one on $dev"
	fi
	# receive-only listener, as init starts it
	(p2000-mculisten "$dev" "$arg3" keys=/run/p2000-keys "map=$MAP" >> /var/log/mcu.log 2>&1 < /dev/null &)
	sleep 1
	[ -n "$(pidof p2000-mculisten)" ] || { echo "carplay-outer: p2000-mculisten did not start" >&2; exit 1; }
}

irqsum() {
	set -- $(grep vdec /proc/interrupts | head -n 1)
	[ $# -gt 1 ] || { echo 0; return; }
	shift
	s=0
	for f in "$@"; do case $f in '' | *[!0-9]*) break ;; esac; s=$((s + f)); done
	echo "$s"
}

udpdrops() {
	t=0
	for f in /proc/net/udp /proc/net/udp6; do
		[ -r "$f" ] || continue
		for v in $(tail -n +2 "$f" | while read -r line; do
			set -- $line
			[ $# -gt 1 ] || continue
			for last in "$@"; do :; done
			echo "$last"
		done); do
			case $v in '' | *[!0-9]*) continue ;; esac
			t=$((t + v))
		done
	done
	echo "$t"
}

stats() {
	a=$(irqsum); sleep 5; b=$(irqsum)
	d=$((b - a))
	echo "decoder: $d vdec interrupts in 5 s = $((d / 5)).$(((d % 5) * 2)) per second (one interrupt per decoded picture, inferred)"
	echo "udp: drops column (sum over udp+udp6 sockets) $(udpdrops)"
	grep -E '^(Udp6?RcvbufErrors)' /proc/net/snmp6 2> /dev/null | sed 's/  */ /' | sed 's/^/udp: /'
	if [ -r /proc/net/snmp ]; then
		set -- $(grep '^Udp:' /proc/net/snmp | tail -n 1)
		[ $# -ge 6 ] && echo "udp: InDatagrams=$2 NoPorts=$3 InErrors=$4 OutDatagrams=$5 RcvbufErrors=$6"
	fi
	echo "uart:"
	grep -h -E '^[0-9]+: uart:' /proc/tty/driver/* 2> /dev/null | grep -v 'uart:unknown' | cut -c1-110 | sed 's/^/  /'
	grep -E '^(MemAvailable|MemFree):' /proc/meminfo | sed 's/^/mem: /'
}

case ${1:-} in
prep) prep ;;
keys) keys ;;
stats) stats ;;
*) echo "usage: carplay-outer.sh prep|keys|stats" >&2; exit 2 ;;
esac
