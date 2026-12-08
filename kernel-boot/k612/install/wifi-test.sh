#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# wifi-test.sh K612_DIR - offline checks of the access point's watcher
# (install/wifi-watch.sh), the RAM diagnostic record and its dump
# (install/diag.sh) and the NAND autostart's livi-late, on the build host in a
# temporary directory. The kernel is a fake: sysfs (usb1 at e0400000.usb with
# the Wi-Fi chip, rtw88's bind/unbind, musb-hdrc's bind/unbind), wlan0, a
# process table, a clock that sleep advances, and every tool (hostapd, udhcpd,
# Dropbear, ifconfig, kill, pidof, dmesg) a stub that records what it would
# do. Each recovery branch, the attempt cap, the off switch, the causes no
# step can help, and today's good boot (no action at all). The dump is made
# with planted, clearly fake secrets (random at each run, never printed)
# that must not reach it. install/verify.sh runs it for VARIANT=nand; not part
# of the initramfs. Prints "ok:"/"FAIL:" lines; exit status = failures.
set -u
export LC_ALL=C
K=$1
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok: $*"; }
bad() { echo "FAIL: $*"; fails=$((fails + 1)); }
rnd() { od -An -N9 -tx1 /dev/urandom | tr -d ' \n'; }
PASS=fakepass$(rnd) CRED=fakecred$(rnd) HKEY=fakehostkey$(rnd) CFGPASS=fakecfg$(rnd) OTHER=fakeother$(rnd)

# ---- the fake unit -----------------------------------------------------------------------
USB2=platform/soc/e0400000.usb/musb-hdrc.1.auto/usb2
world() {
	R=$T/r; rm -rf "$R"; mkdir -p "$R"
	S=$R/sys
	mkdir -p "$S/devices/$USB2" "$S/devices/platform/soc/e0000000.usb/musb-hdrc.0.auto/usb1/1-1" \
		"$S/bus/usb/devices" "$S/bus/usb/drivers/rtw_8821cu" "$S/bus/usb/drivers/usb-storage" \
		"$S/bus/platform/devices" "$S/bus/platform/drivers/musb-hdrc" "$S/class/net" \
		"$R/run" "$R/varrun" "$R/logs" "$R/tmp" "$R/ps" "$R/diag" "$R/mnt" "$R/data" "$R/home" "$R/leases" "$R/bin"
	ln -s "$S/devices/$USB2" "$S/bus/usb/devices/usb2"
	ln -s "$S/devices/platform/soc/e0000000.usb/musb-hdrc.0.auto/usb1" "$S/bus/usb/devices/usb1"
	ln -s "$S/devices/platform/soc/e0000000.usb/musb-hdrc.0.auto/usb1/1-1" "$S/bus/usb/devices/1-1"
	echo 0781 > "$S/bus/usb/devices/1-1/idVendor"; echo 5567 > "$S/bus/usb/devices/1-1/idProduct"
	ln -s "$S/devices/platform/soc/e0400000.usb/musb-hdrc.1.auto" "$S/bus/platform/devices/musb-hdrc.1.auto"
	ln -s "$S/devices/platform/soc/e0000000.usb/musb-hdrc.0.auto" "$S/bus/platform/devices/musb-hdrc.0.auto"
	for f in bind unbind; do : > "$S/bus/usb/drivers/rtw_8821cu/$f"; : > "$S/bus/platform/drivers/musb-hdrc/$f"; done
	echo 0 > "$R/pidn"; : > "$R/trace"
	printf '#!/bin/sh\necho "LIVI_LATE $*" >> "%s/trace"\n' "$R" > "$R/bin/p2000-autostart"; chmod 755 "$R/bin/p2000-autostart"
	: > "$R/hostapd-bin"; chmod 755 "$R/hostapd-bin"
	# /bin/p2000-ssh's "ensure" (install/ssh-access-test.sh tests the real one): Dropbear
	printf '#!/bin/sh\necho "SSH_ENSURE $*" >> "%s/trace"\necho dropbear > "%s/ps/9000"; echo 9000 > "%s/varrun/dropbear.pid"\n' "$R" "$R" "$R" > "$R/bin/p2000-ssh"
	chmod 755 "$R/bin/p2000-ssh"; mkdir -p "$R/sshrun"
	CLOCK=4 LIMIT=200 AP_OK=1 DRV_OK=1 USB_OK=1 AUTO_NET=0 HOSTAPD_DIES=0 EV_AT= EV_CMD= TICK_CMD= DF_FREE=232
}
# the flash state mounted read-write at $R/state (without this call there is
# none, and bootlog.sh must write nothing); ST: its history, its records
state() { mkdir -p "$R/state"; echo "ubi2:p2000-state $R/state ubifs rw,sync,relatime 0 0" > "$R/mounts"; }
hist() { cat "$R/state/diag/history" 2>/dev/null; }
hkinds() { hist | cut -d' ' -f2 | tr '\n' ' '; }
nrec() { ls "$R/state/diag" 2>/dev/null | grep -c '^rec-'; }
nsess() { ls "$R/state/diag" 2>/dev/null | grep -c '^sess-'; }
# LIVI's core log in the fake root: session = a CarPlay session started this boot
core() { mkdir -p "$R/newroot/tmp"; printf '%s\n' "$@" >> "$R/newroot/tmp/livi-core.log"; }
session() { core "[  20.8] [helper] [helperd] phone connected mac=DC:A6:32:00:00:2E" "[  31.6] [core] active session #1"; }
# >>> fake (these helpers are copied into the watcher's harness too)
carry() {
	C=$R/carry; mkdir -p "$C"; chmod 700 "$C"
	printf '%s\n' interface=wlan0 driver=nl80211 ssid=carplay_eeff hw_mode=a channel=36 wpa=2 "wpa_passphrase=$PASS" > "$C/hostapd.conf"
	echo "192.168.43.1 255.255.255.0" > "$C/wlan0.addr"
	echo "interface wlan0" > "$C/udhcpd.conf"
	echo "$HKEY" > "$C/hostkey"; echo "$CRED" > "$C/owner.credential"
	printf '#!/bin/sh\necho "DROPBEAR $*" >> "%s/trace"\necho dropbear > "%s/ps/9000"; echo 9000 > "%s/varrun/dropbear.pid"\n' "$R" "$R" "$R" > "$C/dropbear"
	chmod 700 "$C/dropbear"
	# SSH on (a unit provisioned before the page: legacy, p2000-ssh boot)
	mkdir -p "$R/sshrun"; : > "$R/sshrun/want"
}
dev_add() {	# the Wi-Fi chip enumerated on usb2 (2-1, interface 2-1:1.0)
	D=$S/devices/$USB2/2-1; mkdir -p "$D/2-1:1.0"
	echo 0bda > "$D/idVendor"; echo c811 > "$D/idProduct"; echo 1 > "$D/authorized"
	ln -sfn "$D" "$S/bus/usb/devices/2-1"; ln -sfn "$D/2-1:1.0" "$S/bus/usb/devices/2-1:1.0"
}
dev_del() { rm -rf "$S/devices/$USB2/2-1" "$S/bus/usb/devices/2-1" "$S/bus/usb/devices/2-1:1.0" "$S/class/net/wlan0"; }
wlan_add() { mkdir -p "$S/class/net/wlan0"; echo down > "$S/class/net/wlan0/operstate"; }
dev_bind() { ln -sfn "$S/bus/usb/drivers/rtw_8821cu" "$S/devices/$USB2/2-1/2-1:1.0/driver"; wlan_add; }
spawn() { n=$(($(cat "$R/pidn") + 1)); echo "$n" > "$R/pidn"; echo "$1" > "$R/ps/$n"; echo "$n"; }
# today's good state: carry, network started (status 0), AP, DHCP, SSH
good() {
	[ -d "$R/carry" ] || carry
	[ -e "$S/class/net/wlan0" ] || { [ -e "$S/bus/usb/devices/2-1" ] || dev_add; dev_bind; }
	echo up > "$S/class/net/wlan0/operstate"; echo "1.0: wlan0: AP-ENABLED" >> "$R/logs/hostapd.log"
	spawn hostapd > "$R/varrun/hostapd.pid"; spawn udhcpd > /dev/null
	echo dropbear > "$R/ps/9000"; echo 9000 > "$R/varrun/dropbear.pid"
	: > "$R/run/p2000-carry.started"; echo 0 > "$R/run/p2000-net.status"
}
# <<< fake

# watch: the watcher on the fake unit until the clock reaches LIMIT
watch() {
	cat > "$T/w.sh" <<EOF
R=$R S=$S CLOCK=$CLOCK LIMIT=$LIMIT AP_OK=$AP_OK DRV_OK=$DRV_OK USB_OK=$USB_OK AUTO_NET=$AUTO_NET HOSTAPD_DIES=$HOSTAPD_DIES
EV_AT="$EV_AT" EV_CMD="$EV_CMD" USB2=$USB2
TICK_CMD='$TICK_CMD' DF_FREE=$DF_FREE
BL_STATE=$R/state BL_MOUNTS=$R/mounts BL_RUN=$R/run BL_STICK=$R/mnt BL_PROC=$R/proc BL_ROOT=$R/newroot BL_BTSHOW=btshow
WW_ROOT=$R/newroot WW_PROC=$R/proc
btshow() { tr_ BTSHOW; printf '%s\n' "Controller 00:E0:4C:AA:BB:CC (public)" "	Powered: yes" "	Discoverable: no" "	Pairable: yes"; }
PATH=$R/bin:\$PATH
DIAG_DIR=$R/diag DIAG_RUN=$R/run DIAG_CARRY=$R/carry DIAG_LOGS=$R/logs DIAG_TMPROOT=$R/tmp DIAG_SYS=$S DIAG_MNT=$R/mnt DIAG_DEV=$R/dev
WW_SYS=$S WW_CARRY=$R/carry WW_RUN=$R/run WW_VARRUN=$R/varrun WW_LOGS=$R/logs WW_TMP=$R/tmp WW_HOSTAPD_BIN=$R/hostapd-bin
WW_STICK=$R/mnt WW_DATA=$R/data WW_HOME=$R/home WW_LEASES=$R/leases WW_SSHRUN=$R/sshrun
$(sed -n '/^# >>> fake/,/^# <<< fake/p' "$0")
PASS=$PASS CRED=$CRED HKEY=$HKEY
. "$K/install/diag.sh"
. "$K/install/bootlog.sh"
. "$T/ww.sh"
tr_() { echo "\$*" >> "\$R/trace"; }
sync() { tr_ SYNC; }
df() { echo "Filesystem 1K-blocks Used Available Use% Mounted on"; echo "ubi2:p2000-state 1000 700 \$DF_FREE 75% /r/state"; }
ww_up() { echo "\$CLOCK"; }
diag_up() { echo "\$CLOCK"; }
say() { tr_ "SAY \$*"; }
dmesg() { echo "[ 1.0] usb 2-1: fake kernel line at \$CLOCK"; }
kill() { case \$1 in -0) [ -f "\$R/ps/\$2" ] ;; -9) rm -f "\$R/ps/\$2" ;; *) rm -f "\$R/ps/\$1" ;; esac; }
pidof() { r=; for f in "\$R"/ps/*; do [ -f "\$f" ] && [ "\$(cat "\$f")" = "\$1" ] && r="\$r \${f##*/}"; done; [ -n "\$r" ] && echo \$r; }
ifconfig() { tr_ "IFCONFIG \$*"; [ -e "\$S/class/net/wlan0" ]; }
udhcpd() { tr_ "UDHCPD \$*"; spawn udhcpd > /dev/null; }
hostapd() {
	tr_ "HOSTAPD \$*"
	n=\$(cat "\$R/hostapd-fails" 2>/dev/null || echo 0)
	if [ "\$n" -gt 0 ]; then echo \$((n - 1)) > "\$R/hostapd-fails"; echo "\$CLOCK: wlan0: Could not set channel for kernel driver" >> "\$R/logs/hostapd.log"; return 1; fi
	[ -e "\$S/class/net/wlan0" ] || return 1
	p=\$(spawn hostapd); echo "\$p" > "\$R/varrun/hostapd.pid"
	if [ "\$AP_OK" = 1 ]; then echo up > "\$S/class/net/wlan0/operstate"; echo "\$CLOCK: wlan0: AP-ENABLED" >> "\$R/logs/hostapd.log"
	else echo "\$CLOCK: wlan0: interface state UNINITIALIZED->HT_SCAN" >> "\$R/logs/hostapd.log"; fi
	[ "\$HOSTAPD_DIES" = 1 ] && rm -f "\$R/ps/\$p"
	return 0
}
# the kernel's side of bind/unbind, the timed event, init's own late network
tick() {
	u=\$S/bus/usb/drivers/rtw_8821cu
	if [ -f "\$u/unbind" ] && [ -s "\$u/unbind" ]; then : > "\$u/unbind"; tr_ DRV_UNBIND; rm -f "\$S/devices/\$USB2/2-1/2-1:1.0/driver"; rm -rf "\$S/class/net/wlan0"; fi
	if [ -f "\$u/bind" ] && [ -s "\$u/bind" ]; then : > "\$u/bind"; tr_ DRV_BIND
		[ "\$DRV_OK" = 1 ] && [ -e "\$S/bus/usb/devices/2-1" ] && dev_bind; fi
	p=\$S/bus/platform/drivers/musb-hdrc
	if [ -s "\$p/unbind" ]; then tr_ "USB_UNBIND \$(cat "\$p/unbind")"; : > "\$p/unbind"; rm -rf "\$S/devices/\$USB2/2-1" "\$S/bus/usb/devices/2-1" "\$S/bus/usb/devices/2-1:1.0" "\$S/class/net/wlan0"; fi
	if [ -s "\$p/bind" ]; then tr_ "USB_BIND \$(cat "\$p/bind")"; : > "\$p/bind"; [ "\$USB_OK" = 1 ] && { dev_add; dev_bind; }; fi
	if [ -n "\$EV_AT" ] && [ "\$CLOCK" -ge "\$EV_AT" ]; then EV_AT=; eval "\$EV_CMD"; fi
	[ -z "\$TICK_CMD" ] || eval "\$TICK_CMD"
	if [ "\$AUTO_NET" = 1 ] && [ -e "\$S/class/net/wlan0" ] && [ ! -f "\$R/run/p2000-net.status" ]; then good; tr_ INIT_NET_UP; fi
}
sleep() { case \$1 in *.*) t=1 ;; *) t=\$1 ;; esac; CLOCK=\$((CLOCK + t)); tick; [ "\$CLOCK" -lt "\$LIMIT" ] || exit 0; }
wifi_watch
EOF
	sed "s#/tmp/hostapd-essential.conf#$R/tmp/hostapd-essential.conf#g" "$K/install/wifi-watch.sh" > "$T/ww.sh"
	sh "$T/w.sh" > "$T/out" 2>&1
	EV=$R/diag/events.log
}
tc() { grep -c -- "$1" "$R/trace"; }
ev() { grep -q -- "$1" "$EV"; }
acts() { grep -c ' wifi: action ' "$EV"; }
st() { cat "$R/run/p2000-wifi.status" 2>/dev/null; }
dump() { echo "[trace: $(tr '\n' '|' < "$R/trace" | cut -c1-600)] [events: $(cut -d' ' -f2- "$EV" 2>/dev/null | tr '\n' '|' | cut -c1-900)] [$(cat "$T/out" | head -c 300)]"; }

# ---- the watcher ---------------------------------------------------------------------------
# today's good boot: the carry and the network come at 12 s; nothing is done
world; dev_add; dev_bind; EV_AT=12 EV_CMD=good; LIMIT=150; watch
[ "$(acts)" = 0 ] && [ "$(tc HOSTAPD)" = 0 ] && [ "$(tc DRV_)" = 0 ] && [ "$(tc USB_)" = 0 ] && [ "$(tc IFCONFIG)" = 0 ] &&
	ev "access point up by 12 s" && ev "state at 4 s: carrywait" && case $(st) in "ok at "*" (0 steps taken)") true ;; *) false ;; esac &&
	[ "$(tc LIVI_LATE)" = 0 ] && ls "$R/diag" | grep -q '^kmsg-01-deadline-12s.txt$' &&
	ok "wifi: good boot (access point at 12 s): no step, no tool run, state recorded, kernel log kept at the deadline" || bad "wifi: good boot $(dump)"

# hostapd exits later: two checks, then step 1 only
world; good; EV_AT=60 EV_CMD='rm -f "$R/ps/$(cat "$R/varrun/hostapd.pid")"'; LIMIT=150; watch
[ "$(acts)" = 1 ] && ev "step 1 for 'hostapd'" && ev "recovered by step 1" && [ "$(tc HOSTAPD)" = 1 ] && [ "$(tc DRV_)" = 0 ] && [ "$(tc USB_)" = 0 ] &&
	grep -q "^HOSTAPD -B -t -f /var/log/hostapd.log -P /var/run/hostapd.pid $R/carry/hostapd.conf\$" "$R/trace" &&
	a=$(grep -n ' wifi: action 1/' "$EV" | cut -d: -f1) && [ "$(sed -n "${a}p" "$EV" | cut -d' ' -f1)" -ge 70 ] &&
	ok "wifi: hostapd gone after boot: noticed after two checks (10 s apart), restarted (step 1), recovered" || bad "wifi: hostapd later $(dump)"

# hostapd failed at boot (net_up status 1) and its first restart fails: step 1, then step 2
world; carry; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; echo 1 > "$R/run/p2000-net.status"; echo 2 > "$R/hostapd-fails"; LIMIT=120; watch
[ "$(acts)" = 2 ] && ev "action 1/6 at 30 s: step 1 for 'hostapd'" && ev "step hostapd: hostapd did not start (last: .*Could not set channel" &&
	ev "step 2 for 'hostapd'" && ev "recovered by step 2" && [ "$(tc UDHCPD)" = 1 ] && [ "$(tc 'SSH_ENSURE ensure')" = 1 ] && [ "$(tc DROPBEAR)" = 0 ] &&
	ok "wifi: hostapd failed at boot: step 1 fails, step 2 (the network step) starts hostapd, udhcpd and, SSH being on, Dropbear through p2000-ssh ensure" || bad "wifi: steps 1-2 $(dump)"
# the same with SSH off (the default): step 2 starts no Dropbear
world; carry; rm -f "$R/sshrun/want"; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; echo 1 > "$R/run/p2000-net.status"; echo 2 > "$R/hostapd-fails"; LIMIT=120; watch
[ "$(acts)" = 2 ] && ev "recovered by step 2" && [ "$(tc UDHCPD)" = 1 ] && [ "$(tc SSH_ENSURE)" = 0 ] && [ "$(tc DROPBEAR)" = 0 ] && [ ! -e "$R/data/p2000-ssh" ] &&
	ok "wifi: SSH off: step 2 brings back hostapd and udhcpd, never Dropbear" || bad "wifi: step 2 with SSH off $(dump)"
# SSH off and no Dropbear is healthy: no step at all
world; dev_add; dev_bind; carry; rm -f "$R/sshrun/want"; good; rm -f "$R/ps/9000" "$R/varrun/dropbear.pid"; LIMIT=150; watch
[ "$(acts)" = 0 ] && [ "$(tc SSH_ENSURE)" = 0 ] && case $(st) in "ok at "*) true ;; *) false ;; esac &&
	ok "wifi: SSH off (the default) without Dropbear is a healthy access point: no step" || bad "wifi: ssh off healthy $(dump)"
# SSH on and Dropbear gone: two checks, then step 2 runs p2000-ssh ensure
world; good; EV_AT=60 EV_CMD='rm -f "$R/ps/9000"'; LIMIT=150; watch
[ "$(acts)" = 1 ] && ev "step 2 for 'ssh' (SSH is on but Dropbear is not running)" && [ "$(tc 'SSH_ENSURE ensure')" = 1 ] && ev "recovered by step 2" &&
	ok "wifi: SSH on and Dropbear gone: step 2, p2000-ssh ensure starts it again" || bad "wifi: ssh ensure $(dump)"

# rtw88 not bound (firmware download failed, run29): step 3; init's carry, still waiting for wlan0, carries on
world; dev_add; : > "$R/run/p2000-carry.started"; AUTO_NET=1; LIMIT=120; watch
[ "$(acts)" = 1 ] && ev "action 1/6 at 30 s: step 3 for 'unbound' (Wi-Fi chip 2-1 (0bda:c811) present, rtw_8821cu not bound" &&
	[ "$(tc DRV_BIND)" = 1 ] && [ "$(tc DRV_UNBIND)" = 0 ] && [ "$(tc USB_)" = 0 ] && [ "$(tc INIT_NET_UP)" = 1 ] && [ "$(tc HOSTAPD)" = 0 ] &&
	ev "recovered by step 3" && ok "wifi: rtw88 not bound: step 3 binds it (no unbind needed); init's own network start then finishes, the watcher starts nothing" || bad "wifi: step 3 $(dump)"
# bound but no wlan0: unbind, then bind
world; dev_add; ln -sfn "$S/bus/usb/drivers/rtw_8821cu" "$S/devices/$USB2/2-1/2-1:1.0/driver"; : > "$R/run/p2000-carry.started"; AUTO_NET=1; LIMIT=120; watch
[ "$(acts)" = 1 ] && ev "step 3 for 'nowlan'" && [ "$(tc DRV_UNBIND)" = 1 ] && [ "$(tc DRV_BIND)" = 1 ] && ev "recovered by step 3" &&
	ok "wifi: rtw88 bound without wlan0: unbound and bound again (step 3)" || bad "wifi: step 3 nowlan $(dump)"

# the chip never enumerated on usb1 (the cold-boot suspect): step 4, usb1's musb-hdrc re-bound
world; : > "$R/run/p2000-carry.started"; AUTO_NET=1; LIMIT=120; watch
[ "$(acts)" = 1 ] && ev "step 4 for 'nousb' (no USB device on usb1 (e0400000.usb)" && [ "$(tc 'USB_UNBIND musb-hdrc.1.auto')" = 1 ] &&
	[ "$(tc 'USB_BIND musb-hdrc.1.auto')" = 1 ] && [ "$(tc musb-hdrc.0.auto)" = 0 ] && ev "step usb1: wlan0 back" && ev "recovered by step 4" &&
	ok "wifi: no device on usb1: step 4 re-binds usb1's musb-hdrc only (never usb0's, the stick), wlan0 back, recovered" || bad "wifi: step 4 $(dump)"
# after a late recovery, LIVI that the autostart skipped is started (once)
world; : > "$R/run/p2000-carry.started"; AUTO_NET=1; LIMIT=150
printf '%s\n' "4.0 start 6.12" "20.0 config skipped (no access point configuration: no carry archive)" "20.1 livi not started" "25.0 done 0" > "$R/run/p2000-autostart.status"; watch
[ "$(tc 'LIVI_LATE livi-late')" = 1 ] && ev "starting it late" && ok "wifi: LIVI skipped by the autostart (no carry then) is started late, once, after the recovery" || bad "wifi: livi-late $(dump)"

# nothing helps: step 4 at 30 s, then again one round (60 s) later, then no more (2 at most)
world; : > "$R/run/p2000-carry.started"; USB_OK=0; LIMIT=500; watch
[ "$(tc 'USB_BIND')" = 2 ] && [ "$(acts)" = 2 ] && ev "every step that applies was tried for 'nousb'" && ev "step usb1: no wlan0 within 20 s" &&
	b=$(grep ' wifi: action 2/' "$EV" | cut -d' ' -f1) && [ "$b" -ge 125 ] &&
	ok "wifi: usb1 that never comes back: step 4 twice in all (WW_MAX_USB), the second only after the 60 s pause, then recorded only" || bad "wifi: usb twice $(dump)"

# the cap: an access point that never comes up runs steps 1-4, then 1-2 a round later, and stops at 6
world; carry; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; echo 1 > "$R/run/p2000-net.status"; AP_OK=0; LIMIT=700; watch
[ "$(acts)" = 6 ] && ev "action 6/6" && ! ev "action 7/" && ev "giving up at .*the cap of 6 steps is reached" &&
	[ "$(grep ' wifi: action ' "$EV" | sed 's/.*: step \([0-9]\) for.*/\1/' | tr -d '\n')" = 123412 ] && [ "$(tc USB_BIND)" = 1 ] &&
	case $(st) in "gave up: the cap of 6 steps"*) true ;; *) false ;; esac &&
	ok "wifi: cap: steps 1 2 3 4, a round later 1 2, then given up at 6 for the boot (status says so)" || bad "wifi: cap $(dump)"

# causes no step can help: recorded, nothing done
world; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; echo none > "$R/run/p2000-net.status"
echo "userdata: no usable p2000-ssh/dropbear_ed25519_host_key (SSH not provisioned?)" > "$R/run/p2000-carry.why"; LIMIT=150; watch
[ "$(acts)" = 0 ] && ev "nocarry (no carry: userdata: no usable" && [ "$(tc HOSTAPD)$(tc DRV_)$(tc USB_)" = 000 ] &&
	ok "wifi: no carry (flash carry refused): the reason recorded, no step" || bad "wifi: nocarry $(dump)"
world; carry; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; rm -f "$R/hostapd-bin"; LIMIT=150; watch
[ "$(acts)" = 0 ] && ev "nohostapd (no hostapd yet: the modules image is not attached" && [ "$(tc HOSTAPD)$(tc DRV_)$(tc USB_)" = 000 ] &&
	ok "wifi: hostapd not attached (modules image missing or autostart off): recorded, no step" || bad "wifi: nohostapd $(dump)"
world; carry; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; EV_AT=40 EV_CMD=good; LIMIT=150; watch
[ "$(acts)" = 0 ] && ev "state at 4 s: netwait" && ev "state at 40 s: ok" && ok "wifi: init's network start still running at the deadline: waited for, no step" || bad "wifi: netwait $(dump)"
world; : > "$R/run/p2000-wifi-watch.off"; LIMIT=120; watch
[ "$(acts)" = 0 ] && [ "$(tc USB_)" = 0 ] && ev "recovery off (p2000-wifi-watch.off)" && ok "wifi: /run/p2000-wifi-watch.off: cause recorded, no step" || bad "wifi: off $(dump)"
world; mkdir -p "$R/mnt"; : > "$R/mnt/p2000-wifi-watch.off"; LIMIT=120; watch
[ "$(acts)" = 0 ] && [ "$(tc USB_)" = 0 ] && ok "wifi: p2000-wifi-watch.off on a stick: no step" || bad "wifi: stick off $(dump)"

# ---- a network start that never finishes (netstuck) -------------------------------------------
# init's net_up hangs in "ifconfig wlan0 up": one step stops it, net_up then fails by itself
# (status 1) and the ordinary ladder brings the access point up
world; carry; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; spawn ifconfig > /dev/null
TICK_CMD='[ -f "$R/run/p2000-net.status" ] || pidof ifconfig > /dev/null || { echo 1 > "$R/run/p2000-net.status"; tr_ INIT_NET_FAILED; }'; LIMIT=200; watch
[ "$(acts)" = 2 ] && ev "step 1 for 'netstuck' (init's network start has not finished 60 s after it began (running: ifconfig)" &&
	ev "step unstick: stopped ifconfig; init's network start carries on by itself" && [ "$(tc INIT_NET_FAILED)" = 1 ] &&
	ev "step 2 for 'hostapd'" && ev "recovered by step 2" && [ "$(tc HOSTAPD)" = 1 ] && [ "$(tc DRV_)$(tc USB_)" = 00 ] &&
	a=$(grep ' wifi: action 1/' "$EV" | cut -d' ' -f1) && [ "$a" -ge 64 ] &&
	ok "wifi: net_up stuck in ifconfig: after 60 s one step stops it (nothing is started), net_up fails by itself, step 2 brings the access point up" || bad "wifi: netstuck ifconfig $(dump)"
# net_up hangs in hostapd before it went to the background (no pid file): it is stopped; net_up's
# own fallback then starts the access point, the watcher starts no hostapd
world; carry; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; spawn hostapd > /dev/null
TICK_CMD='[ -f "$R/run/p2000-net.status" ] || pidof hostapd > /dev/null || { good; tr_ INIT_NET_UP; }'; LIMIT=200; watch
[ "$(acts)" = 1 ] && ev "step unstick: stopped hostapd" && ev "recovered by step 1" && [ "$(tc HOSTAPD)" = 0 ] && [ "$(tc INIT_NET_UP)" = 1 ] &&
	ok "wifi: net_up stuck in a foreground hostapd: stopped once; init's own fallback starts the access point, the watcher starts none" || bad "wifi: netstuck hostapd $(dump)"
# net_up hangs after the access point is serving (hostapd has a live pid file): nothing is killed,
# and no second step ever follows (step 2 would start a second hostapd beside init's)
world; carry; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; echo up > "$S/class/net/wlan0/operstate"
spawn hostapd > "$R/varrun/hostapd.pid"; spawn udhcpd > /dev/null; spawn p2000-ssh > /dev/null; LIMIT=400; watch
[ "$(acts)" = 1 ] && ev "step unstick: nothing to stop (running: hostapd udhcpd p2000-ssh)" && [ "$(tc HOSTAPD)$(tc UDHCPD)$(tc DRV_)$(tc USB_)" = 0000 ] &&
	[ -f "$R/ps/$(cat "$R/varrun/hostapd.pid")" ] && ev "cause 'netstuck'.*(no recovery step applies)" &&
	ok "wifi: net_up stuck after the access point serves: the serving hostapd is left alone, one step only, never the network step" || bad "wifi: netstuck serving $(dump)"
# the watcher's own hostapd starts keep hostapd's messages (its output went nowhere before)
grep -c 'hostapd -B -t -f [^;|&]*\.conf >> "\$WW_LOGS/hostapd-watch.log" 2>&1' "$K/install/wifi-watch.sh" | grep -q '^2$' &&
	grep -q '^CONFIG_DEBUG_FILE=y$' "$K/../k419/hostapd/hostapd.config" &&
	ok "wifi: hostapd started by the watcher logs to hostapd-watch.log; hostapd is built with CONFIG_DEBUG_FILE (-f was ignored without it)" || bad "wifi: hostapd logging"

# ---- what survives the boot (bootlog.sh, called by the watcher) --------------------------------
# a healthy boot: exactly one appended history line, no record, one sync; the next boot is number 2
world; state; session; dev_add; dev_bind; EV_AT=12 EV_CMD=good; LIMIT=400; watch
[ "$(hist | wc -l)" -eq 1 ] && ev "a CarPlay session started within 240 s" && [ "$(tc BTSHOW)" = 0 ] && hist | grep -q -E '^1 ok at=12s steps=0 usb=0 cause=ok k=[A-Za-z0-9._-]+$' && [ "$(nrec)" = 0 ] && [ "$(tc SYNC)" = 1 ] &&
	[ "$(ls -A "$R/state/diag" | tr '\n' ' ')" = "history " ] && [ "$(acts)" = 0 ] &&
	ok "bootlog: a healthy boot (access point at 12 s, a CarPlay session) writes one history line and nothing else: no record, one sync, for the whole run" || bad "bootlog: healthy $(hist) $(ls -A "$R/state/diag" 2>&1) sync=$(tc SYNC) $(dump)"
rm -rf "$T/keep"; cp -R "$R/state" "$T/keep"
world; state; cp -R "$T/keep/diag" "$R/state/"; dev_add; dev_bind; EV_AT=12 EV_CMD=good; LIMIT=100; watch
[ "$(hkinds)" = "ok ok " ] && hist | tail -n 1 | grep -q '^2 ok at=12s ' && ok "bootlog: the next healthy boot is number 2, one more line" || bad "bootlog: second boot $(hist)"
# slow but healthy (the network start finishes at 40 s, after the deadline): still only "ok"
world; state; carry; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; EV_AT=40 EV_CMD=good; LIMIT=150; watch
[ "$(hkinds)" = "ok " ] && hist | grep -q '^1 ok at=4[0-9]s steps=0 ' && [ "$(nrec)" = 0 ] && ok "bootlog: a slow healthy start (up at 40 s, no step) is one ok line with its time, no record" || bad "bootlog: slow $(hist)"
# the chip never enumerates and nothing helps: noap at the deadline, failed after the round; one record
world; state; : > "$R/run/p2000-carry.started"; USB_OK=0; LIMIT=500; watch
O=$R/state/diag/rec-1.txt
[ "$(hkinds)" = "noap failed " ] && hist | grep -q '^1 noap at=30s steps=0 usb=0 cause=nousb ' && hist | grep -q '^1 failed at=[0-9]*s steps=1 usb=1 cause=nousb ' &&
	[ "$(nrec)" = 1 ] && grep -q '^boot 1: failed at ' "$O" && grep -q '^cause: nousb: no USB device on usb1' "$O" && grep -q "step 4 for 'nousb'" "$O" &&
	grep -q '^no wlan0$' "$O" && grep -q 'usb 2-1: fake kernel line' "$O" && grep -q '^musb-hdrc.1.auto -> ' "$O" && [ "$(wc -c < "$O")" -le 16384 ] &&
	[ "$(stat -c %a "$R/state/diag" 2>/dev/null || stat -f %Lp "$R/state/diag")" = 700 ] && ! ls -A "$R/state/diag" | grep -q 'new$' &&
	ok "bootlog: Wi-Fi chip absent for the whole boot: history noap (30 s) and failed, one record (cause, steps, USB and musb state, events, kernel lines), 0700, under 16 KiB" || bad "bootlog: nousb $(hist) $(ls -A "$R/state/diag" 2>&1) $(head -c 600 "$O" 2>&1)"
# hostapd never brings the access point up (the cap): noap, failed, gaveup; secrets and addresses never in the record
world; state; carry; dev_add; dev_bind; : > "$R/run/p2000-carry.started"; echo 1 > "$R/run/p2000-net.status"; AP_OK=0
{ echo "net: start at 6.3 s"; echo "net: stray $PASS"; echo "net: wpa_passphrase=abcdefgh1234"; echo "wlan0 up as 192.168.43.1"; echo "ssid carplay_eeff"; } > "$R/logs/net.log"
{ echo "2.0: wlan0: AP-STA-CONNECTED aa:bb:cc:dd:ee:ff"; echo "4.0: login $CRED"; } > "$R/logs/hostapd.log"
mkdir -p "$R/state/wifi"; echo "statepass$PASS" > "$R/state/wifi/passphrase"; echo "net: again statepass$PASS" >> "$R/logs/net.log"
LIMIT=700; watch
O=$R/state/diag/rec-1.txt
[ "$(hkinds)" = "noap failed gaveup " ] && [ "$(nrec)" = 1 ] && grep -q '^boot 1: gaveup at ' "$O" && grep -q 'watcher: ' "$O" &&
	! grep -r -q -F -e "$PASS" -e "$CRED" -e "$HKEY" -e abcdefgh1234 "$R/state/diag" && ! grep -r -q -E 'aa:bb:cc:dd:ee:ff|192\.168\.43\.1|carplay_eeff' "$R/state/diag" &&
	grep -q 'carplay_<id>' "$O" && grep -q 'wlan0 up as <ip4>' "$O" && grep -q 'AP-STA-CONNECTED <addr>' "$O" && grep -q 'running: hostapd=' "$O" &&
	[ "$(tc SYNC)" -le 20 ] && [ ! -e "$R/diag/bl.watch" ] && [ ! -e "$R/diag/.secrets" ] &&
	ok "bootlog: no planted secret (passphrase from the carry and the flash state, credential, a key=value line; no carry file), no MAC/IP/network-name suffix in the flash state; three history lines, one record rewritten in place" ||
	bad "bootlog: cap/secrets $(hist) leak=$(grep -r -l -F -e "$PASS" -e "$CRED" -e "$HKEY" "$R/state/diag" 2>/dev/null | tr '\n' ' ') $(grep -c . "$O" 2>&1) sync=$(tc SYNC)"
# rtw88 not bound, step 3 recovers: noap then recovered; the record says how
world; state; dev_add; : > "$R/run/p2000-carry.started"; AUTO_NET=1; LIMIT=150; watch
[ "$(hkinds)" = "noap recovered " ] && hist | grep -q '^1 recovered at=[0-9]*s steps=1 usb=0 cause=ok ' && grep -q '^boot 1: recovered at ' "$R/state/diag/rec-1.txt" &&
	grep -q 'recovered by step 3' "$R/state/diag/rec-1.txt" && ok "bootlog: a boot the watcher repaired (step 3): noap, then recovered, with the record of how" || bad "bootlog: recovered $(hist)"
# up, then hostapd dies at 60 s and step 1 brings it back: ok, down, recovered
world; state; good; EV_AT=60 EV_CMD='rm -f "$R/ps/$(cat "$R/varrun/hostapd.pid")"'; LIMIT=200; watch
[ "$(hkinds)" = "ok down recovered " ] && hist | grep -q '^1 down at=[0-9]*s steps=0 usb=0 cause=hostapd ' && [ "$(nrec)" = 1 ] &&
	ok "bootlog: access point lost later and restarted: ok, down (cause hostapd), recovered; one record" || bad "bootlog: down $(hist)"
# no flash state (not mounted, or mounted read-only), the off switch, or too little free space: nothing is written
world; mkdir -p "$R/state"; : > "$R/run/p2000-carry.started"; USB_OK=0; LIMIT=200; watch; a=$(ls -A "$R/state")
world; mkdir -p "$R/state"; echo "ubi2:p2000-state $R/state ubifs ro,relatime 0 0" > "$R/mounts"; : > "$R/run/p2000-carry.started"; USB_OK=0; LIMIT=200; watch; b=$(ls -A "$R/state")
world; state; : > "$R/run/p2000-bootlog.off"; : > "$R/run/p2000-carry.started"; USB_OK=0; LIMIT=200; watch; c=$(ls -A "$R/state")
world; state; DF_FREE=40; : > "$R/run/p2000-carry.started"; USB_OK=0; LIMIT=100; watch; d=$(nrec)$(hkinds)
[ -z "$a$b$c" ] && [ "$d" = "0noap failed " ] && [ "$(acts)" = 1 ] &&
	ok "bootlog: nothing written without a read-write flash state or with p2000-bootlog.off; under 96 KiB free only the history lines, no record; the watcher works as before" || bad "bootlog: guards a=$a b=$b c=$c d=$d"
# the access point is up but no CarPlay session within 240 s: recorded once, in its own slot, no step
world; state; dev_add; dev_bind; EV_AT=12 EV_CMD='good; spawn bluetoothd > /dev/null'; LIMIT=500; watch
O=$R/state/diag/sess-1.txt
[ "$(hkinds)" = "ok nosession " ] && hist | grep -q '^1 nosession at=24[0-9]s steps=0 usb=0 cause=nophone ' && [ "$(nrec)" = 0 ] && [ "$(nsess)" = 1 ] && [ "$(acts)" = 0 ] &&
	grep -q '^boot 1: nosession at ' "$O" && grep -q '^cause: nophone: no phone connected over Bluetooth and none joined' "$O" && grep -q '^Powered: yes$' "$O" &&
	grep -q "^core log has 'phone connected': 0$" "$O" && grep -q '^stations with an address on wlan0 (ARP): 0' "$O" && ! grep -q '00:E0:4C' "$O" && [ "$(tc BTSHOW)" = 1 ] &&
	[ "$(tc HOSTAPD)$(tc DRV_)$(tc USB_)" = 000 ] &&
	ok "bootlog: access point up, no phone over Bluetooth, no station, no session by 240 s: ok + nosession (nophone), one sess record with the Bluetooth state, no step" || bad "bootlog: nophone $(hist) $(ls -A "$R/state/diag" 2>&1) $(dump)"
# a phone connected over Bluetooth but never joined the access point; LIVI's log tail is masked
world; state; dev_add; dev_bind; EV_AT=12 EV_CMD=good; LIMIT=300
core "[  20.8] [helper] [helperd] phone connected mac=DC:A6:32:00:00:2E" "[  21.0] [core] wifiPassword=$CFGPASS" "[  21.1] [core] waiting for the phone on 192.168.43.1"; watch
O=$R/state/diag/sess-1.txt
hist | grep -q '^1 nosession at=24[0-9]s .* cause=btnosta ' && grep -q 'phone connected mac=<addr>' "$O" && grep -q 'waiting for the phone on <ip4>' "$O" &&
	! grep -r -q -F -e "$CFGPASS" -e DC:A6:32 "$R/state/diag" && grep -q "^core log has 'phone connected': 1$" "$O" &&
	ok "bootlog: phone on Bluetooth but no station: nosession (btnosta); LIVI's log tail in the record with addresses masked and its secret lines dropped" || bad "bootlog: btnosta $(hist) $(grep -n 'phone\|core' "$O" 2>&1 | head -5)"
# a station joined (a complete ARP entry on wlan0) but no session; a later nosession boot replaces the slot, rec-* stay
world; state; mkdir -p "$R/state/diag"; echo "boot 3 record" > "$R/state/diag/rec-3.txt"; echo "boot 4 sess" > "$R/state/diag/sess-4.txt"
echo "4 nosession at=240s steps=0 usb=0 cause=nophone k=x" > "$R/state/diag/history"
mkdir -p "$R/proc/net"; printf '%s\n' "IP address       HW type     Flags       HW address            Mask     Device" "192.168.43.20    0x1         0x2         aa:bb:cc:dd:ee:ff     *        wlan0" > "$R/proc/net/arp"
dev_add; dev_bind; EV_AT=12 EV_CMD=good; LIMIT=300; watch
hist | tail -n 1 | grep -q '^5 nosession at=24[0-9]s .* cause=stanosession ' && [ "$(ls "$R/state/diag" | tr '\n' ' ')" = "history rec-3.txt sess-5.txt " ] &&
	grep -q '^stations with an address on wlan0 (ARP): 1' "$R/state/diag/sess-5.txt" && ! grep -q 'aa:bb:cc' "$R/state/diag/sess-5.txt" &&
	ok "bootlog: a station joined but no session: nosession (stanosession); the one sess slot is replaced, the failed boots' records stay" || bad "bootlog: stanosession $(hist) $(ls "$R/state/diag" | tr '\n' ' ')"
# a healthy boot's watcher is the same with and without the record: no step, no tool
world; state; dev_add; dev_bind; EV_AT=12 EV_CMD=good; LIMIT=150; watch
[ "$(acts)" = 0 ] && [ "$(tc HOSTAPD)$(tc DRV_)$(tc USB_)$(tc IFCONFIG)$(tc UDHCPD)" = 00000 ] && ok "bootlog: on a healthy boot the watcher runs no tool and takes no step (ifconfig is not even read)" || bad "bootlog: healthy tools $(dump)"

# the watcher starts hostapd, udhcpd and Dropbear exactly as init's net_up does
patch -s -o "$T/init-install" "$K/initramfs/init" "$K/install/init.patch" > /dev/null &&
	patch -s -o "$T/init" "$T/init-install" "$K/install/init-nand.patch" > /dev/null || bad "wifi: init patches do not apply"
same() { a=$(grep -o -E -- "$1" "$T/init" | sort -u); b=$(grep -o -E -- "$1" "$K/install/wifi-watch.sh" | sort -u)
	[ -n "$a" ] && [ "$a" = "$b" ]; }
same 'hostapd -B -t -f [^;|&]*\.conf' && same "grep -E '\\^\\(interface[^']*'" && same 'udhcpd \$c/udhcpd\.conf' &&
	ok "wifi: hostapd (and its essential-settings fallback) and udhcpd command lines are init's net_up's" || bad "wifi: command lines differ from net_up"
# Dropbear: only /bin/p2000-ssh starts it (net_up: boot; the watcher: ensure)
grep -q '^	p2000-ssh boot ' "$T/init" && ! grep -q 'dropbear -E' "$T/init" && grep -q '"\$WW_SSH" ensure' "$K/install/wifi-watch.sh" &&
	! grep -q 'dropbear -E' "$K/install/wifi-watch.sh" && grep -q 'c/dropbear -E -j -k -T 3 -r ' "$K/install/p2000-ssh" &&
	ok "wifi: Dropbear is started only by p2000-ssh (init's net_up: boot, the watcher: ensure), with the stock options" || bad "wifi: Dropbear started elsewhere"
grep -n 'mtd\|ubi\|nandwrite\|flash_erase\|p2000-mcu-ready\|/dev/ttyAMA\|gpio/export\|/sys/class/gpio' "$K/install/wifi-watch.sh" | grep -v '^[0-9]*:#' && bad "wifi: the watcher touches NAND, the MCU or a GPIO" ||
	ok "wifi: the watcher has no NAND, MCU or GPIO access (VBUS only through musb-hdrc's own bind)"

# ---- the RAM record and its dump -------------------------------------------------------------
world; good; mkdir -p "$R/newroot/tmp" "$R/newroot/root/.config/LIVI" "$R/tmp/openp2000-ui"
printf '{"wifiSsid":"carplay_eeff","wifiPassword":"%s"}\n' "$CFGPASS" > "$R/newroot/root/.config/LIVI/config.json"
cp "$R/carry/hostapd.conf" "$R/tmp/hostapd-essential.conf"
{ echo "net: start at 6.3 s"; echo "net: passphrase check $PASS"; echo "wlan0 192.168.43.1 ok"; } > "$R/logs/net.log"
{ echo "1.0: wlan0: AP-ENABLED"; echo "2.0: wlan0: AP-STA-CONNECTED aa:bb:cc:dd:ee:ff"; echo "3.0: wpa_passphrase=$PASS"; echo "4.0: psk=$OTHER"; } >> "$R/logs/hostapd.log"
echo "Child connection from 192.168.43.23:50123" > "$R/logs/dropbear.log"
{ echo "4.5 start 6.12"; echo "25.2 done 0"; } > "$R/run/p2000-autostart.status"
echo "p2000-autostart: config: written" > "$R/logs/p2000-autostart.log"
{ echo "core: session from fe80::1c2b:3cff:fe4d:5e6f%wlan0"; echo "core: wifiPassword=$CFGPASS"; echo "helper: secret $OTHER"; echo "core: plain line $CRED"; echo "core: video 30 fps"; } > "$R/newroot/tmp/livi-core.log"
echo "ui: started" > "$R/tmp/openp2000-ui/log"
# the start's timing record, and LIVI's CarPlay identity and pairings (kept in the flash state; never dumped)
mkdir -p "$R/newroot/run" "$R/newroot/root/.config/LIVI/cp"
{ echo "5.10 autostart lcd started"; echo "9.80 services bluetoothd ready"; echo "12.40 carplay core start"; } > "$R/newroot/run/p2000-boot-times"
CPPRIV=c0ffee11c0ffee22c0ffee33c0ffee44c0ffee55c0ffee66c0ffee77c0ffee88 CPPEER=feedbeef01feedbeef02feedbeef03feedbeef04feedbeef05feedbeef06feed
printf '{"priv":"%s","pub":"ab","pi":"5b0e6a2c-fake"}' "$CPPRIV" > "$R/newroot/root/.config/LIVI/cp/identity.json"
printf '{"phone-1":"%s"}' "$CPPEER" > "$R/newroot/root/.config/LIVI/cp/pairings.json"
mkdir -p "$R/state/diag"; echo "7 noap at=30s steps=0 usb=0 cause=nousb k=6.12.118-install-nand" > "$R/state/diag/history"
echo "boot 7: noap at 30 s; earlier record line" > "$R/state/diag/rec-7.txt"
cat > "$T/d.sh" <<EOF
R=$R S=$S
DIAG_DIR=$R/diag DIAG_RUN=$R/run DIAG_CARRY=$R/carry DIAG_LOGS=$R/logs DIAG_TMPROOT=$R/tmp DIAG_SYS=$S DIAG_ROOT=$R/newroot DIAG_MNT=$R/mnt DIAG_MAX=2000 DIAG_SNAPS=3
BL_STATE=$R/state BL_MOUNTS=$R/mounts BL_RUN=$R/run BL_STICK=$R/mnt
. "$K/install/diag.sh"
. "$K/install/bootlog.sh"
diag_up() { echo 77.5; }
dmesg() { printf '%s\n' "[ 1.35] musb-ark e0400000.usb: host mode (controller reset, VBUS power-cycled)" "[ 8.19] p2000-612: wlan0 up as 192.168.43.1 after 8.16 s" \
	"[ 12.2] p2000-612: access point started (same network name and passphrase as the stock system)" "[ 12.3] p2000-612: stray $PASS" "[ 12.4] p2000-coldboot: sys +1ec: 0 -> 1" "[ 13.0] wlan0: STA 11:22:33:44:55:66 IEEE 802.11: authenticated"; }
ps() { echo "  1 root init"; echo "  9 root hostapd -B -t -f /var/log/hostapd.log -P /var/run/hostapd.pid /carry/hostapd.conf"; }
netstat() { :; }
ifconfig() { echo "wlan0 Link encap:Ethernet HWaddr 00:E0:4C:12:EE:FF inet addr:192.168.43.1"; }
diag_init
i=0; while [ \$i -lt 120 ]; do diag_note "wifi: state note \$i"; i=\$((i + 1)); done
diag_snap deadline-30s; diag_snap before-step-1-3; diag_snap a; diag_snap b; diag_snap c
diag_save "$R/mnt/p2000-diag/run1" && echo "SAVED \$diag_files"
EOF
sh "$T/d.sh" > "$T/dout" 2>&1
O=$R/mnt/p2000-diag/run1
leaks() { for kv in "passphrase=$PASS" "credential=$CRED" "hostkey=$HKEY" "config.json=$CFGPASS" "other-psk=$OTHER" "cp-identity=$CPPRIV" "cp-pairing=$CPPEER" "cp-pairing-id=5b0e6a2c-fake"; do
	grep -r -q -F -- "${kv#*=}" "$O" 2>/dev/null && printf '%s ' "${kv%%=*}"; done; }
[ -z "$(leaks)" ] && ok "diag: no planted secret (passphrase, credential, host key, LIVI config password, a psk=) in the dump" ||
	bad "diag: leaked: $(leaks)"
[ ! -e "$O/hostapd.conf" ] && [ ! -e "$O/config.json" ] && [ ! -e "$O/hostkey" ] && [ ! -e "$O/owner.credential" ] && ! ls "$O" | grep -q carry &&
	[ ! -e "$R/diag/.secrets" ] && [ ! -e "$R/diag/out" ] && ok "diag: no carry file, credential or config.json copied; the secrets list and staging gone from RAM" || bad "diag: files $(ls -a "$O" "$R/diag" | tr '\n' ' ')"
for f in README.txt summary.txt events.log kmsg-now.txt coldboot.txt net.log hostapd.log dropbear.log autostart.log livi-core.log ui.log bootlog.txt done.txt; do
	[ -s "$O/$f" ] || { bad "diag: $f missing or empty"; continue; }
done
grep -q "^12.40 carplay core start$" "$O/boot-times.txt" && grep -q "^9.80 services bluetoothd ready$" "$O/summary.txt" &&
	! ls "$O" | grep -q -i 'identity\|pairing' &&
	ok "diag: the timing record (/run/p2000-boot-times) in boot-times.txt and the summary; no CarPlay identity or pairing file" || bad "diag: boot times $(ls "$O" | tr '\n' ' ')"
grep -q '^7 noap at=30s ' "$O/bootlog.txt" && grep -q '^== rec-7.txt$' "$O/bootlog.txt" && grep -q 'earlier record line' "$O/bootlog.txt" &&
	ok "diag: the stick dump carries the flash state's boot history and kept records (bootlog.txt)" || bad "diag: bootlog.txt $(cat "$O/bootlog.txt" 2>&1 | head -5)"
grep -q "^saved at 77.5 s, " "$O/done.txt" && grep -q "^SAVED " "$T/dout" && [ "$(ls "$O"/kmsg-0*.txt | wc -l)" -eq 3 ] &&
	ok "diag: summary, record, kernel logs (3 snapshots kept, DIAG_SNAPS), service and LIVI logs written, done.txt last" || bad "diag: layout $(ls "$O" | tr '\n' ' ') $(cat "$T/dout")"
! grep -r -q -E 'aa:bb:cc:dd:ee:ff|11:22:33:44:55:66|00:E0:4C|192\.168\.43\.(1|23)|fe80::1c2b' "$O" && grep -q '<addr>' "$O/hostapd.log" && grep -q '<ip4>' "$O/dropbear.log" &&
	grep -q '<ip6>' "$O/livi-core.log" && ok "diag: MAC, IPv4 and IPv6 addresses masked (openp2000-carplay's rules)" || bad "diag: addresses: $(grep -r -h -E 'aa:bb|11:22|00:E0|192\.168|fe80' "$O" | head -3)"
grep -q 'access point started (same network name and passphrase' "$O/kmsg-now.txt" && grep -q 'core: video 30 fps' "$O/livi-core.log" &&
	grep -q 'AP-ENABLED' "$O/hostapd.log" && grep -q 'host mode (controller reset, VBUS power-cycled)' "$O/kmsg-now.txt" &&
	ok "diag: init's own lines that say 'passphrase' in prose are kept; ordinary log lines kept" || bad "diag: too much dropped"
[ "$(wc -c < "$R/diag/events.log")" -le 2000 ] && [ -f "$R/diag/events.log.1" ] && grep -q 'state note 119' "$O/events.log" &&
	ok "diag: the record stays bounded (one older generation of events.log kept)" || bad "diag: events.log bound"
m=$(sed -n '/^mask() {/,/^}/p' "$K/rootfs/files/usr/local/sbin/openp2000-carplay")
printf '%s' "$m" | grep -q -F -- "grep -a -v -i -E '$(sed -n "s/^DIAG_DROP_RE='\(.*\)'\$/\1/p" "$K/install/diag.sh")'" &&
	printf '%s' "$m" | grep -q -F -- "sed -E '$(sed -n "s/^DIAG_ADDR_RE='\(.*\)'\$/\1/p" "$K/install/diag.sh")'" &&
	ok "diag: the drop and address rules are openp2000-carplay's mask(), unchanged" || bad "diag: mask rules differ from openp2000-carplay"

# ---- livi-late (install/p2000-autostart-nand) ----------------------------------------------
lrun() {	# lrun SETUP: livi_late on a fake autostart state; trace in $T/l
	U=$T/u; rm -rf "$U"; mkdir -p "$U/run" "$U/root/etc" "$U/mnt"; : > "$T/l"
	eval "$1"
	cat > "$T/l.sh" <<EOF
P2000_NAND_LIB=1 P2000_INSTALL_AUTOSTART="$K/install/p2000-autostart" P2000_AUTOSTART_BASE="$K/initramfs/p2000-autostart" P2000_HYGIENE_LIB="$K/install/stick-hygiene.sh"
ROOT_RO="$U/ro" ROOT_SRC="$U/run/root.src"
. "$K/install/p2000-autostart-nand"
ROOT=$U/root STATUS=$U/run/status SETTINGS=$U/mnt/p2000-openmmi.conf STICK=$U/mnt
now() { echo 99.0; }
rec() { echo "\$*" >> "$T/l"; }
livi_running() { [ -e "$U/livi" ]; }
have_passphrase_source() { [ -e "$U/carry" ]; }
config_present() { [ -e "$U/config" ]; }
write_config() { rec WRITE_CONFIG; : > "$U/config"; }
in_root() { rec "ROOT \$*"; }
livi_late
EOF
	sh "$T/l.sh" > "$T/lout" 2>&1
}
SKIP='printf "%s\n" "1.0 start x" "20.0 config skipped (no access point configuration: no carry archive)" "20.1 livi not started" "25.0 done 0" > "$U/run/status"; : > "$U/carry"'
lrun "$SKIP"
[ "$(cat "$T/l")" = "$(printf 'WRITE_CONFIG\nROOT openp2000-carplay start')" ] && grep -q '^99.0 livi-late started (config written late)$' "$U/run/status" &&
	ok "livi-late: after a skipped LIVI, config written and openp2000-carplay started, status line added" || bad "livi-late: $(cat "$T/l" "$T/lout" | tr '\n' '|')"
lrun "$SKIP; echo '30.0 livi-late started (config written late)' >> \"\$U/run/status\""
[ ! -s "$T/l" ] && ok "livi-late: at most once" || bad "livi-late twice"
lrun 'printf "%s\n" "1.0 start x" "20.0 config written" "20.1 livi started" "25.0 done 0" > "$U/run/status"; : > "$U/carry"'
[ ! -s "$T/l" ] && ok "livi-late: nothing when the autostart started LIVI itself" || bad "livi-late on a normal boot"
lrun 'printf "%s\n" "1.0 start x" "20.0 config skipped (no access point configuration: no carry archive)" > "$U/run/status"; : > "$U/carry"'
[ ! -s "$T/l" ] && ok "livi-late: nothing while the autostart has not finished" || bad "livi-late before done"
lrun "$SKIP; : > \"\$U/livi\""
[ ! -s "$T/l" ] && grep -q 'livi-late not needed (livi-core running)' "$U/run/status" && ok "livi-late: nothing when livi-core already runs" || bad "livi-late with core running"

echo "wifi/diag checks failed: $fails"
exit "$fails"
