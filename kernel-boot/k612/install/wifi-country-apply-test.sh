#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# wifi-country-apply-test.sh K612_DIR - offline checks of
# /bin/p2000-wifi-country (install/p2000-wifi-country): the UI's first-start
# setup asks it to put the owner's Wi-Fi country on the running access point.
# A fake unit in a temporary directory: the carry's hostapd.conf, wlan0's
# operstate, a process table, hostapd's log, the watcher's status and off
# switch, /run/p2000-ap.info; hostapd, ifconfig, kill, pidof and sleep are
# stubs that record what they would do. The real flash-carry.sh,
# wifi-watch.sh and in-car table are used. Not part of the initramfs.
# Prints "ok:"/"FAIL:" lines; exit status = failures.
set -u
export LC_ALL=C
K=$1
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok: $*"; }
bad() { echo "FAIL: $*"; fails=$((fails + 1)); }
PASS=fakepass$(od -An -N9 -tx1 /dev/urandom | tr -d ' \n')
MAC=02:00:00:aa:bb:cc

mkdir -p "$T/lib"
cp "$K/install/flash-carry.sh" "$T/lib/flash-carry.sh"

# a running unit: 2.4 GHz channel 6, no country (the 00 row), access point up
world() {
	R=$T/r; rm -rf "$R"; S=$R/sys
	mkdir -p "$R/carry" "$R/run" "$R/varrun" "$R/logs" "$R/tmp" "$R/ps" "$S/class/net/wlan0" \
		"$R/newroot/var/lib/openp2000" "$R/state/root/var/lib/openp2000"
	chmod 700 "$R/carry"
	printf '%s\n' interface=wlan0 driver=nl80211 ssid=carplay_eeff hw_mode=g channel=6 \
		'ht_capab=[SHORT-GI-20][SHORT-GI-40]' wpa=2 "wpa_passphrase=$PASS" > "$R/carry/hostapd.conf"
	chmod 600 "$R/carry/hostapd.conf"
	echo "192.168.43.1 255.255.255.0" > "$R/carry/wlan0.addr"
	printf 'country=00\nband=2.4\nchannel=6\n' > "$R/run/p2000-ap.info"
	echo 0 > "$R/run/p2000-net.status"
	echo "ok at 12 s (0 steps taken)" > "$R/run/p2000-wifi.status"
	echo up > "$S/class/net/wlan0/operstate"
	echo 7 > "$R/pidn"; echo hostapd > "$R/ps/7"; echo 7 > "$R/varrun/hostapd.pid"
	echo "1.0: wlan0: AP-ENABLED" > "$R/logs/hostapd.log"
	: > "$R/trace"
	AP_OK=1 FAIL5=0
	sed "s#/tmp/hostapd-essential.conf#$R/tmp/hostapd-essential.conf#g" "$K/install/wifi-watch.sh" > "$T/lib/wifi-watch.sh"
}
choose() { echo "country=$1" > "$R/newroot/var/lib/openp2000/wifi-country.conf"; }
station() { echo "2.0: wlan0: AP-STA-$1 $MAC" >> "$R/logs/hostapd.log"; }

# run: the tool on the fake unit; OUT = its stdout, RC = its status
run() {
	cat > "$T/h.sh" <<EOF
R=$R S=$S AP_OK=$AP_OK FAIL5=$FAIL5
WC_LIB=$T/lib WC_ROOT_FILE=$R/newroot/var/lib/openp2000/wifi-country.conf WC_LOCK=$R/run/p2000-wifi-country.lock WC_WAIT_S=5
WW_SYS=$S WW_CARRY=$R/carry WW_RUN=$R/run WW_VARRUN=$R/varrun WW_LOGS=$R/logs WW_STICK=$R/mnt
FC_COUNTRY_TAB=$K/install/wifi-country.tab FC_AP_INFO=$R/run/p2000-ap.info FC_STATE=$R/state
WC_LIBRARY=1 . "$K/install/p2000-wifi-country"
tr_() { echo "\$*" >> "\$R/trace"; }
ww_up() { echo 100; }
sleep() { :; }
kill() {
	case \$1 in
	-0) [ -f "\$R/ps/\$2" ] ;;
	-9) rm -f "\$R/ps/\$2" ;;
	*) tr_ "KILL \$(cat "\$R/ps/\$1" 2>/dev/null)"; rm -f "\$R/ps/\$1"; echo "3.0: wlan0: AP-DISABLED" >> "\$R/logs/hostapd.log" ;;
	esac
}
pidof() { r=; for f in "\$R"/ps/*; do [ -f "\$f" ] && [ "\$(cat "\$f")" = "\$1" ] && r="\$r \${f##*/}"; done; [ -n "\$r" ] && echo \$r; }
ifconfig() { tr_ "IFCONFIG \$*"; }
hostapd() {
	eval "hc=\\\${\$#}"
	tr_ "HOSTAPD \$(grep -E '^(hw_mode|channel|country_code)=' "\$hc" | tr '\n' ' ')"
	if [ "\$FAIL5" = 1 ] && grep -q '^hw_mode=a' "\$hc"; then echo "4.0: wlan0: Could not set channel for kernel driver" >> "\$R/logs/hostapd.log"; return 1; fi
	n=\$((\$(cat "\$R/pidn") + 1)); echo "\$n" > "\$R/pidn"; echo hostapd > "\$R/ps/\$n"; echo "\$n" > "\$R/varrun/hostapd.pid"
	[ "\$AP_OK" = 1 ] && echo "5.0: wlan0: AP-ENABLED" >> "\$R/logs/hostapd.log"
	return 0
}
wc_main "\$@"
EOF
	OUT=$(sh "$T/h.sh" "$@" 2> "$T/err"); RC=$?
}
tc() { grep -c -- "$1" "$R/trace"; }
conf() { grep -E '^(hw_mode|channel|country_code|ieee80211d)=' "$R/carry/hostapd.conf" | tr '\n' ' '; }
info() { tr '\n' ' ' < "$R/run/p2000-ap.info"; }
clean() { [ ! -e "$R/run/p2000-wifi-watch.off" ] && [ ! -e "$R/run/p2000-wifi-country.lock" ] && [ ! -e "$R/carry/hostapd.conf.before" ] && [ ! -e "$R/run/p2000-ap.info.before" ]; }
dump() { echo "[out: $OUT rc $RC] [trace: $(tr '\n' '|' < "$R/trace")] [conf: $(conf)] [info: $(info)] [err: $(head -c 300 "$T/err")]"; }

# ---- applied -------------------------------------------------------------------------------
world; choose AU; run apply
[ "$OUT" = applied ] && [ "$RC" = 0 ] && [ "$(conf)" = "hw_mode=a channel=36 country_code=AU ieee80211d=1 " ] &&
	[ "$(info)" = "country=AU band=5 channel=36 " ] && [ "$(tc 'KILL hostapd')" = 1 ] && [ "$(tc HOSTAPD)" = 1 ] &&
	grep -q "^HOSTAPD hw_mode=a channel=36 country_code=AU $" "$R/trace" && grep -q '^IFCONFIG wlan0 192.168.43.1 netmask 255.255.255.0 up$' "$R/trace" &&
	[ "$(pidof_n=0; for f in "$R"/ps/*; do pidof_n=$((pidof_n + 1)); done; echo $pidof_n)" = 1 ] &&
	grep -q "^wpa_passphrase=$PASS\$" "$R/carry/hostapd.conf" && [ "$(stat -c %a "$R/carry/hostapd.conf" 2>/dev/null || stat -f %Lp "$R/carry/hostapd.conf")" = 600 ] && clean &&
	ok "apply: no phone on the Wi-Fi: AU's 5 GHz channel 36 put on the access point (one hostapd, passphrase kept, 0600, ap.info, nothing left over)" || bad "apply: AU $(dump)"

world; choose DE; run apply
[ "$OUT" = applied ] && [ "$(conf)" = "hw_mode=g channel=6 country_code=DE ieee80211d=1 " ] && [ "$(info)" = "country=DE band=2.4 channel=6 " ] && clean &&
	ok "apply: same band, a country code where there was none: restarted with it" || bad "apply: DE $(dump)"

# ---- not now -------------------------------------------------------------------------------
world; choose AU; printf 'country=AU\nband=5\nchannel=36\n' > "$R/run/p2000-ap.info"; run apply
[ "$OUT" = unchanged ] && [ "$(tc HOSTAPD)" = 0 ] && [ "$(tc KILL)" = 0 ] && [ "$(conf)" = "hw_mode=g channel=6 " ] && clean &&
	ok "apply: already running so: unchanged, nothing restarted" || bad "apply: unchanged $(dump)"

world; choose AU; station CONNECTED; run apply
[ "$OUT" = "later a phone is on the Wi-Fi" ] && [ "$(tc HOSTAPD)" = 0 ] && [ "$(tc KILL)" = 0 ] && [ "$(conf)" = "hw_mode=g channel=6 " ] &&
	[ "$(info)" = "country=00 band=2.4 channel=6 " ] && clean &&
	ok "apply: a phone on the Wi-Fi: later, nothing touched" || bad "apply: station $(dump)"
case "$OUT$(cat "$R/logs/wifi-country.log" 2>/dev/null)" in *"$MAC"*) bad "apply: the station's address was printed or logged" ;; *) ok "apply: no station address in the answer or the log" ;; esac

world; choose AU; station CONNECTED; station DISCONNECTED; run apply
[ "$OUT" = applied ] && ok "apply: the phone left: applied" || bad "apply: station left $(dump)"

world; choose AU; station CONNECTED; echo "9.0: wlan0: AP-ENABLED" >> "$R/logs/hostapd.log"; run apply
[ "$OUT" = applied ] && ok "apply: a station before the access point last came up does not count" || bad "apply: old station $(dump)"

world; choose AU; rm "$R/run/p2000-net.status"; run apply
[ "$OUT" = "later the Wi-Fi is still starting" ] && [ "$(tc HOSTAPD)" = 0 ] && [ "$(tc KILL)" = 0 ] && clean &&
	ok "apply: init's network start not finished: later" || bad "apply: netwait $(dump)"

world; choose AU; echo "recovering: step 1 for hostapd (1/6 steps, 0 usb1)" > "$R/run/p2000-wifi.status"; run apply
[ "$OUT" = "later the Wi-Fi watcher is recovering it" ] && [ "$(tc HOSTAPD)" = 0 ] && clean &&
	ok "apply: the watcher in a step: later" || bad "apply: recovering $(dump)"

world; choose AU; rm "$R/ps/7"; run apply
[ "$OUT" = "later the access point is not up" ] && [ "$(tc HOSTAPD)" = 0 ] && clean &&
	ok "apply: hostapd not running: later (the watcher's business)" || bad "apply: no hostapd $(dump)"

world; choose AU; rm "$R/carry/hostapd.conf"; run apply
[ "$OUT" = "later there are no access point settings" ] && [ "$(tc HOSTAPD)" = 0 ] && ok "apply: no carry settings: later" || bad "apply: no conf $(dump)"

world; choose AU; rm "$R/logs/hostapd.log"; echo down > "$S/class/net/wlan0/operstate"; run apply
[ "$OUT" = "later the access point is not up" ] && [ "$(tc HOSTAPD)" = 0 ] && ok "apply: no hostapd log, wlan0 down: later" || bad "apply: no log $(dump)"

world; choose 00; printf 'country=AU\nband=5\nchannel=36\n' > "$R/run/p2000-ap.info"; run apply
[ "$OUT" = "later the radio keeps its country until a start" ] && [ "$(tc HOSTAPD)" = 0 ] && [ "$(tc KILL)" = 0 ] && clean &&
	ok "apply: to no country from a country: at the next start (hostapd does not clear a regulatory domain)" || bad "apply: to 00 $(dump)"

world; choose AU; mkdir "$R/run/p2000-wifi-country.lock"; run apply
[ "$OUT" = "later another change is running" ] && [ "$(tc HOSTAPD)" = 0 ] && [ -d "$R/run/p2000-wifi-country.lock" ] &&
	ok "apply: a second call while one runs: later, the first one's lock kept" || bad "apply: lock $(dump)"

# ---- failed: back to the settings before ----------------------------------------------------
world; choose AU; FAIL5=1; run apply
[ "$OUT" = "failed the access point stayed on 2.4 GHz" ] && [ "$(conf)" = "hw_mode=g channel=6 " ] && [ "$(info)" = "country=00 band=2.4 channel=6 " ] &&
	[ "$(tc 'HOSTAPD hw_mode=a channel=36')" = 2 ] && grep -q "^HOSTAPD hw_mode=g channel=6 $" "$R/trace" && [ "$(tc 'KILL hostapd')" = 1 ] && clean &&
	grep -q "^wpa_passphrase=$PASS\$" "$R/carry/hostapd.conf" &&
	ok "apply: 5 GHz refused (full and essential settings): the old settings back and running, ap.info as before" || bad "apply: failed $(dump)"

world; choose AU; AP_OK=0; run apply
[ "$OUT" = "failed the Wi-Fi watcher restarts the access point" ] && [ "$(conf)" = "hw_mode=g channel=6 " ] && clean &&
	ok "apply: no AP-ENABLED in time either way: settings restored, the watcher takes over" || bad "apply: no AP $(dump)"

# ---- the off switch, the setting's source, usage ----------------------------------------------
world; choose AU; : > "$R/run/p2000-wifi-watch.off"; run apply
[ "$OUT" = applied ] && [ -e "$R/run/p2000-wifi-watch.off" ] && ok "apply: an off switch that was there stays" || bad "apply: owner's off switch $(dump)"

world; echo country=AU > "$R/state/root/var/lib/openp2000/wifi-country.conf"; choose DE; run apply
[ "$(info)" = "country=DE band=2.4 channel=6 " ] && ok "apply: the root's setting (just written) before the state partition's copy" || bad "apply: source $(dump)"

world; rm -f "$R/newroot/var/lib/openp2000/wifi-country.conf"; echo country=AU > "$R/state/root/var/lib/openp2000/wifi-country.conf"; run apply
[ "$(info)" = "country=AU band=5 channel=36 " ] && ok "apply: without the root's file, the state partition's" || bad "apply: state source $(dump)"

world; choose AU; ln -sf /etc/passwd "$R/newroot/var/lib/openp2000/x"; rm "$R/newroot/var/lib/openp2000/wifi-country.conf"
ln -s x "$R/newroot/var/lib/openp2000/wifi-country.conf"; run apply
[ "$OUT" = unchanged ] && ok "apply: a link as the setting counts as not set (unchanged on 00)" || bad "apply: link $(dump)"

world; run; [ "$RC" = 2 ] && [ -z "$OUT" ] && ok "usage: no command, status 2" || bad "usage $(dump)"

! grep -q -E 'flash_erase|nandwrite|ubiupdatevol|/dev/mtd|/dev/ttyS|p2000-mcu' "$K/install/p2000-wifi-country" &&
	ok "no NAND, MCU or device access in the tool" || bad "the tool touches a device"

# the NAND initramfs carries the tool (install/inner.sh, with its check)
grep -q '^  echo "file /bin/p2000-wifi-country /k612/install/p2000-wifi-country 0755 0 0" >> "\$O/initramfs-install-base.list"$' "$K/install/inner.sh" &&
	grep -q "grep -q '^file /bin/p2000-wifi-country /k612/install/p2000-wifi-country 0755 0 0\$'" "$K/install/inner.sh" &&
	ok "inner.sh: /bin/p2000-wifi-country in the NAND initramfs, checked" || bad "inner.sh does not add /bin/p2000-wifi-country"

echo "wifi-country-apply-test: $fails failure(s)"
exit "$fails"
