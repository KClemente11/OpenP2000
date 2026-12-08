#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# bootlog-test.sh K612_DIR - offline checks of the boot history and the
# records of failed boots kept in the flash state (install/bootlog.sh) and of
# their read-only viewer (install/p2000-bootlog), on the build host in a
# temporary directory: a fake flash state (a directory and a mount table that
# names it), fake logs, and stubs for dmesg, df, sync, pidof and the Bluetooth
# query. What the Wi-Fi watcher makes of it (which event when) is checked in
# install/wifi-test.sh. Planted secrets are random at each run and never
# printed. install/verify.sh runs it for VARIANT=nand; not part of the
# initramfs. Prints "ok:"/"FAIL:" lines; exit status = failures.
set -u
export LC_ALL=C
K=$1
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok: $*"; }
bad() { echo "FAIL: $*"; fails=$((fails + 1)); }
rnd() { od -An -N9 -tx1 /dev/urandom | tr -d ' \n'; }
PASS=fakepass$(rnd) CRED=fakecred$(rnd) STPASS=fakestate$(rnd) CFGPASS=fakecfg$(rnd)

# ---- the fake unit ---------------------------------------------------------------------------
world() {
	R=$T/r; rm -rf "$R"
	mkdir -p "$R/state" "$R/run" "$R/logs" "$R/diag" "$R/carry" "$R/sys/class/net/wlan0" "$R/sys/class/bluetooth/hci0" \
		"$R/sys/bus/usb/devices" "$R/proc/net" "$R/newroot/tmp" "$R/mnt" "$R/tmp"
	echo "ubi2:p2000-state $R/state ubifs rw,sync,relatime 0 0" > "$R/mounts"
	echo down > "$R/sys/class/net/wlan0/operstate"
	printf '%s\n' interface=wlan0 ssid=carplay_eeff "wpa_passphrase=$PASS" > "$R/carry/hostapd.conf"
	echo "$CRED" > "$R/carry/owner.credential"
	{ echo "3.0 wifi: state at 3 s: carrywait (the carry is still being built)"; echo "30.0 wifi: not up at the deadline (30 s): nousb (no USB device on usb1)"; } > "$R/diag/events.log"
	{ echo "net: start at 6.09 s"; echo "net: stray $PASS"; echo "wlan0 up as 192.168.43.1 after 9.27 s"; } > "$R/logs/net.log"
	echo "not ok: nousb (no USB device on usb1)" > "$R/run/p2000-wifi.status"
	DF_FREE=232 KMSG_LINES=40
}
# run SCRIPT: SCRIPT in a shell that sourced diag.sh and bootlog.sh on the fake unit
run() {
	cat > "$T/b.sh" <<EOF
R=$R DF_FREE=$DF_FREE KMSG_LINES=$KMSG_LINES PASS=$PASS
DIAG_DIR=$R/diag DIAG_RUN=$R/run DIAG_CARRY=$R/carry DIAG_LOGS=$R/logs DIAG_TMPROOT=$R/tmp DIAG_SYS=$R/sys DIAG_ROOT=$R/newroot DIAG_MNT=$R/mnt
BL_STATE=$R/state BL_MOUNTS=$R/mounts BL_RUN=$R/run BL_STICK=$R/mnt BL_PROC=$R/proc BL_ROOT=$R/newroot BL_BTSHOW=btshow
WW_VARRUN=$R/run WW_HOSTAPD_BIN=$R/nohostapd
. "$K/install/diag.sh"
. "$K/install/bootlog.sh"
diag_up() { echo 31.5; }
sync() { echo SYNC >> "\$R/trace"; }
df() { echo "Filesystem 1K-blocks Used Available Use% Mounted on"; echo "ubi2:p2000-state 1000 700 \$DF_FREE 75% /r/state"; }
pidof() { [ "\$1" = bluetoothd ] && echo 77; }
ifconfig() { echo "wlan0 Link encap:Ethernet HWaddr 00:E0:4C:12:EE:FF"; }
btshow() { printf '%s\n' "Controller 00:E0:4C:AA:BB:CC (public)" "	Powered: yes" "	Discoverable: yes" "	Pairable: yes"; }
dmesg() {
	echo "[    1.882852] usb 2-1: new high-speed USB device number 2 using musb-hdrc"
	echo "[    2.000000] unrelated line that the filter drops"
	echo "[    6.076812] p2000-612: flash carry: access point (ssid carplay_eeff; passphrase from the template)"
	echo "[    9.100000] wlan0: stray \$PASS"
	echo "[   14.275774] p2000-612: ssh: SSH ready on 192.168.43.1:22 (SHA256:TestOnlyFingerprintNotARealHostKey000000000)"
	i=0; while [ \$i -lt \$KMSG_LINES ]; do echo "[   20.\$i] musb-hdrc musb-hdrc.1.auto: ep2 RX three-strikes error \$i"; i=\$((i + 1)); done
	echo "[   29.000000] usb 2-1: USB disconnect, device number 2 (last line)"
}
$1
EOF
	sh "$T/b.sh" > "$T/out" 2>&1
}
D() { echo "$R/state/diag"; }
hist() { cat "$(D)/history" 2>/dev/null; }
newboot() { rm -f "$R"/run/p2000-bootlog.*; }

# ---- the history -------------------------------------------------------------------------------
world; run 'bl_event ok 15 0 0 ok "access point up"'
[ "$(hist)" = "1 ok at=15s steps=0 usb=0 cause=ok k=$(uname -r | tr -c -d 'A-Za-z0-9._-' | cut -c1-40)" ] && [ "$(ls -A "$(D)")" = history ] &&
	[ "$(grep -c SYNC "$R/trace")" = 1 ] && [ "$(cat "$R/run/p2000-bootlog.n")" = 1 ] && [ ! -e "$R/diag/bl.watch" ] &&
	ok "bootlog: a healthy boot (bl_event ok) is one appended history line, one sync, no record, nothing else in the flash state" || bad "bootlog: ok event: $(hist) $(ls -A "$(D)" 2>&1) $(cat "$T/out")"
# 0700 directory, 0600 files
m() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
[ "$(m "$(D)")" = 700 ] && [ "$(m "$(D)/history")" = 600 ] && ok "bootlog: diag/ is 0700 and the history 0600" || bad "bootlog: modes $(m "$(D)") $(m "$(D)/history")"
# boot numbers: last line + 1; fixed within a boot; above the records if the history is lost; garbage counts as none
newboot; run 'bl_event ok 14 0 0 ok x; bl_line down 70 0 0 hostapd'
[ "$(hist | cut -d' ' -f1,2 | tr '\n' ' ')" = "1 ok 2 ok 2 down " ] || bad "bootlog: boot numbers $(hist)"
world; mkdir -p "$(D)"; echo x > "$(D)/rec-41.txt"; echo y > "$(D)/sess-57.txt"; echo "garbage here" > "$(D)/history"; run 'bl_line ok 15 0 0 ok'
hist | tail -n 1 | grep -q '^58 ok ' && ok "bootlog: the boot number is the last line's + 1, fixed for the boot, and stays above the kept records when the history is lost or garbage" || bad "bootlog: number after loss $(hist)"
# arguments are reduced to codes and numbers: nothing free-form reaches the history
world; run 'bl_line "ok; rm -rf /" "12 34" "x" "" "a b/../c\$(id)" "ignored"'
[ "$(hist | cut -d' ' -f1-6)" = "1 okrmrf at=0s steps=0 usb=0 cause=abcid" ] && ok "bootlog: history fields are reduced to letters, digits and numbers" || bad "bootlog: sanitising $(hist)"
# bounded: 6 lines per boot; over 96 lines the newest 64 are kept
world; run 'i=0; while [ $i -lt 20 ]; do bl_line down $i 0 0 hostapd; i=$((i + 1)); done'
[ "$(hist | wc -l)" -eq 6 ] && ok "bootlog: one boot adds at most 6 history lines" || bad "bootlog: lines per boot $(hist | wc -l)"
world; run 'b=0; while [ $b -lt 130 ]; do rm -f "$R"/run/p2000-bootlog.*; bl_line ok 15 0 0 ok; b=$((b + 1)); done'
n=$(hist | wc -l); [ "$n" -ge 64 ] && [ "$n" -le 96 ] && hist | tail -n 1 | grep -q '^130 ok ' && [ "$(hist | head -n 1 | cut -d' ' -f1)" -ge 34 ] && [ "$(wc -c < "$(D)/history")" -le 8192 ] &&
	! ls -A "$(D)" | grep -q new && ok "bootlog: 130 boots: the history holds the newest 64 to 96 lines, under 8 KiB, ending with boot 130" || bad "bootlog: trim $n $(hist | head -n 1)"

# ---- the record --------------------------------------------------------------------------------
world; mkdir -p "$R/state/wifi"; echo "$STPASS" > "$R/state/wifi/passphrase"; echo "net: again $STPASS" >> "$R/logs/net.log"
printf '%s\n' "[  20.8] [helper] phone connected mac=DC:A6:32:00:00:2E" "[  21.0] [core] wifiPassword=$CFGPASS" "[  21.2] [core] plain line" > "$R/newroot/tmp/livi-core.log"
printf '%s\n' "IP address HW type Flags HW address Mask Device" "192.168.43.20 0x1 0x2 aa:bb:cc:dd:ee:ff * wlan0" > "$R/proc/net/arp"
run 'bl_event noap 30 0 0 nousb "no USB device on usb1 (e0400000.usb): the Wi-Fi chip did not enumerate"'
O=$(D)/rec-1.txt
[ "$(hist | cut -d' ' -f1-6)" = "1 noap at=30s steps=0 usb=0 cause=nousb" ] && [ -f "$O" ] && [ "$(m "$O")" = 600 ] &&
	grep -q '^boot 1: noap at 30 s (uptime now 31.5 s); steps 0, usb1 re-binds 0; kernel ' "$O" && grep -q '^cause: nousb: no USB device on usb1' "$O" &&
	grep -q '^watcher: not ok: nousb' "$O" && grep -q '^operstate down$' "$O" && grep -q '^adapters: hci0$' "$O" && grep -q '^Powered: yes$' "$O" &&
	grep -q '30.0 wifi: not up at the deadline' "$O" && grep -q 'usb 2-1: USB disconnect, device number 2 (last line)' "$O" && grep -q 'three-strikes error 39' "$O" &&
	! grep -q 'unrelated line' "$O" && grep -q '\[core\] plain line' "$O" && grep -q '^stations with an address on wlan0 (ARP): 1' "$O" &&
	ok "bootlog: the record: event, cause, watcher status, wlan0, stations, Bluetooth, events, LIVI's log tail, the filtered kernel log" || bad "bootlog: record content: $(cat "$T/out") $(head -c 900 "$O" 2>&1)"
! grep -r -q -F -e "$PASS" -e "$CRED" -e "$STPASS" -e "$CFGPASS" "$R/state/diag" && ! grep -r -q -E '192\.168\.43|00:E0:4C|DC:A6:32|aa:bb:cc|carplay_eeff|TestOnlyFinger' "$R/state/diag" &&
	grep -q 'carplay_<id>' "$O" && grep -q 'SHA256:<fp>' "$O" && grep -q 'phone connected mac=<addr>' "$O" && grep -q 'wlan0 up as <ip4>' "$O" &&
	[ ! -e "$R/diag/bl.watch" ] && [ ! -e "$R/diag/.secrets" ] && ! ls -A "$(D)" | grep -q new &&
	ok "bootlog: no planted secret (the carry's passphrase, the flash state's, the credential, LIVI's config password), no MAC, IP, network-name suffix or key fingerprint in the flash state; the secrets list is gone from RAM" ||
	bad "bootlog: leak or mask: $(grep -r -l -F -e "$PASS" -e "$CRED" -e "$STPASS" -e "$CFGPASS" "$R/state/diag" 2>/dev/null | tr '\n' ' ') $(grep -r -c -E '192\.168\.43|00:E0:4C|DC:A6:32|aa:bb:cc|carplay_eeff|TestOnlyFinger' "$R/state/diag" | tr '\n' ' ')"
# size: a huge kernel log and huge logs still give at most BL_REC_MAX bytes, the head intact, the kernel log's end kept
world; KMSG_LINES=3000; i=0; while [ $i -lt 400 ]; do echo "$i wifi: state note with some length to fill the record $i" >> "$R/diag/events.log"; i=$((i + 1)); done
run 'bl_event failed 95 4 1 nousb "nothing helped"'
O=$(D)/rec-1.txt; n=$(wc -c < "$O")
[ "$n" -le 16384 ] && [ "$n" -ge 12000 ] && grep -q '^boot 1: failed at 95 s' "$O" && grep -q '(last line)' "$O" && grep -q '== kernel log (filtered, the end that fits)' "$O" &&
	ok "bootlog: a record is at most 16384 bytes ($n here) whatever the logs hold: the head and state first, then the end of the filtered kernel log" || bad "bootlog: size $n"
# bounded per boot (3 record writes, rewritten in place), and the newest 3 boots' records are kept
world; run 'i=0; while [ $i -lt 9 ]; do bl_event failed $i 1 0 hostapd x; i=$((i + 1)); done; grep -c SYNC "$R/trace" > "$R/syncs"'
[ "$(ls "$(D)" | tr '\n' ' ')" = "history rec-1.txt " ] && grep -q '^boot 1: failed at 2 s' "$(D)/rec-1.txt" && [ "$(cat "$R/run/p2000-bootlog.recs")" = 3 ] && [ "$(cat "$R/syncs")" -le 18 ] &&
	ok "bootlog: one boot writes its record at most 3 times, in place (one file)" || bad "bootlog: per-boot cap $(ls "$(D)" | tr '\n' ' ') $(head -n 2 "$(D)/rec-1.txt")"
world; run 'b=0; while [ $b -lt 5 ]; do rm -f "$R"/run/p2000-bootlog.*; bl_event noap 30 0 0 nousb x; b=$((b + 1)); done
rm -f "$R"/run/p2000-bootlog.*; bl_event nosession 240 0 0 nophone y; rm -f "$R"/run/p2000-bootlog.*; : > "$BL_DIR/rec-9.txt.new"; bl_event nosession 240 0 0 btnosta z'
[ "$(ls "$(D)" | tr '\n' ' ')" = "history rec-3.txt rec-4.txt rec-5.txt sess-7.txt " ] && n=$(cat "$(D)"/* | wc -c) && [ "$n" -le 73728 ] &&
	ok "bootlog: five failed boots keep records 3, 4, 5; nosession boots keep one record in their own slot; a leftover .new is removed; $n bytes in all" || bad "bootlog: prune $(ls "$(D)" | tr '\n' ' ')"

# ---- when nothing may be written -----------------------------------------------------------------
E='bl_event noap 30 0 0 nousb x; bl_event ok 15 0 0 ok x'
world; : > "$R/mounts"; run "$E"; a=$(ls -A "$R/state")
world; echo "ubi2:p2000-state $R/state ubifs ro,relatime 0 0" > "$R/mounts"; run "$E"; b=$(ls -A "$R/state")
world; : > "$R/run/p2000-bootlog.off"; run "$E"; c=$(ls -A "$R/state")
world; : > "$R/mnt/p2000-bootlog.off"; run "$E"; d=$(ls -A "$R/state")
world; mkdir "$R/else"; ln -s "$R/else" "$R/state/diag"; run "$E"; e=$(ls -A "$R/else")
world; mkdir -p "$(D)"; ln -s "$R/else-file" "$(D)/history"; ln -s "$R/else-rec" "$(D)/rec-1.txt"; run "$E"; f=$(ls "$R" | grep else)
world; DF_FREE=95; run "$E"; g=$(ls -A "$(D)" | tr '\n' ' ')
[ -z "$a$b$c$d$e$f" ] && [ "$g" = "history " ] && grep -q SYNC "$R/trace" &&
	ok "bootlog: nothing is written without a read-write flash state, with p2000-bootlog.off (RAM or stick), or through a symbolic link; under 96 KiB free only the history line" ||
	bad "bootlog: guards a=$a b=$b c=$c d=$d e=$e f=$f g=$g"

# ---- init's variables ------------------------------------------------------------------------------
# sourced into PID 1 and called from the watcher: no function may change a variable of its caller
world; run 'n=7 i=8 c=9 f=fx d=dx m=mx l=lx u=ux r=rx dir=/mnt/x dev=/dev/sda1 a=ax b=bx k=kx p=px x=xx o=ox t=tx v=vx
vars() { set | grep -v -e "^_=" -e "^BASH_" -e "^PIPESTATUS" -e "^LINENO" -e "^RANDOM" -e "^SECONDS" -e "^OPTIND" -e "^FUNCNAME" -e "^PPID"; }
vars > "$R/before"
bl_event noap 30 0 0 nousb x; bl_event ok 15 0 0 ok x; bl_event nosession 240 0 0 nophone y; bl_show > /dev/null; bl_ready; bl_free_ok; bl_boot_n > /dev/null; bl_recs > /dev/null
bl_compose now 1 0 0 now z > /dev/null
vars > "$R/after"
[ -s "$R/before" ] && grep -q "^n=.*7" "$R/before" && cmp -s "$R/before" "$R/after" && echo SAME || { echo DIFF; diff "$R/before" "$R/after"; }'
grep -q '^SAME$' "$T/out" && ok "bootlog: after every function the calling shell's variables are unchanged (subshell bodies; init's n, i, dir, dev and the rest)" || bad "bootlog: variables changed: $(head -c 600 "$T/out")"
# static: a function with a { body sets nothing; the others are ( bodies
awk '/^[a-z_]+\(\) \{/ { inb = 1 } /^[a-z_]+\(\) \(/ { inb = 0 } inb && /(^|[;{[:space:]])[a-z_]+=|[[:space:]]read[[:space:]]|for [a-z_]+ in/ { print $0 } /^}/ || /^[a-z_]+\(\) \{.*\}$/ { inb = 0 }' "$K/install/bootlog.sh" > "$T/assign"
[ ! -s "$T/assign" ] && [ "$(grep -c '^bl_[a-z_]*() (' "$K/install/bootlog.sh")" -ge 10 ] && ok "bootlog: no brace-bodied function assigns, reads or loops over a variable" || bad "bootlog: assignments outside a subshell: $(head -n 3 "$T/assign")"
grep -n 'mtd\|nandwrite\|flash_erase\|ubiupdatevol\|ubiattach\|p2000-mcu-ready\|/dev/ttyAMA\|state_write' "$K/install/bootlog.sh" "$K/install/p2000-bootlog" | grep -v ':#' &&
	bad "bootlog: touches MTD, UBI tools, the write switch or the MCU" || ok "bootlog: writes only files in the mounted flash state: no MTD or UBI tool, no write switch, no MCU"

# ---- the viewer (read only) ------------------------------------------------------------------------
world; run 'b=0; while [ $b -lt 2 ]; do rm -f "$R"/run/p2000-bootlog.*; bl_event noap 30 0 0 nousb x; b=$((b + 1)); done; rm -f "$R"/run/p2000-bootlog.*; bl_event ok 15 0 0 ok x; bl_event nosession 241 0 0 nophone y'
sum() { (cd "$R/state" && find . -type f -exec cksum {} + | sort; ls -laR . | grep -v '^total') 2>/dev/null | cksum; }
s0=$(sum)
view() {
	cat > "$T/v.sh" <<EOF
R=$R
DIAG_DIR=$R/diag DIAG_RUN=$R/run DIAG_CARRY=$R/carry DIAG_LOGS=$R/logs DIAG_TMPROOT=$R/tmp DIAG_SYS=$R/sys DIAG_ROOT=$R/newroot
BL_STATE=$R/state BL_MOUNTS=$R/mounts BL_RUN=$R/run BL_STICK=$R/mnt BL_PROC=$R/proc BL_ROOT=$R/newroot BL_BTSHOW=true
P2000_DIAG_LIB=$K/install/diag.sh P2000_BOOTLOG_LIB=$K/install/bootlog.sh
export DIAG_DIR DIAG_RUN DIAG_CARRY DIAG_LOGS DIAG_TMPROOT DIAG_SYS DIAG_ROOT BL_STATE BL_MOUNTS BL_RUN BL_STICK BL_PROC BL_ROOT BL_BTSHOW P2000_DIAG_LIB P2000_BOOTLOG_LIB
sh "$K/install/p2000-bootlog" $*
EOF
	sh "$T/v.sh" > "$T/vout" 2> "$T/verr"
}
view; r1=$?; grep -q '^flash state: mounted read-write' "$T/vout" && grep -q '^3 nosession at=241s ' "$T/vout" && grep -q 'access point failed: 1 2 ; up but no CarPlay session: 3 $' "$T/vout" || r1=9
view last; r2=$?; grep -q '^boot 3: nosession at 241 s' "$T/vout" || r2=9
view rec 1; r3=$?; grep -q '^boot 1: noap at 30 s' "$T/vout" || r3=9
view all; r4=$?; [ "$(grep -c '^== \(rec\|sess\)-[0-9]*.txt$' "$T/vout")" = 3 ] && grep -q '^1 noap ' "$T/vout" || r4=9
view now; r5=$?; grep -q '^boot 3: now at [0-9]* s' "$T/vout" && grep -q '^== kernel log' "$T/vout" && ! grep -q -F -e "$PASS" -e "$CRED" "$T/vout" || r5=9
view rec 99; r6=$?; view rec ../../x; r7=$?; view bogus; r8=$?
[ "$r1$r2$r3$r4$r5" = 00000 ] && [ "$r6" = 1 ] && [ "$r7" = 2 ] && [ "$r8" = 2 ] && [ "$(sum)" = "$s0" ] && [ ! -e "$R/diag/bl.ssh" ] &&
	ok "bootlog: p2000-bootlog show, last, rec N, all and now (composed in RAM, masked) work, refuse anything else, and change nothing in the flash state" ||
	bad "bootlog: viewer $r1 $r2 $r3 $r4 $r5 $r6 $r7 $r8 $([ "$(sum)" = "$s0" ] && echo same || echo CHANGED) $(head -c 300 "$T/verr")"
! grep -n -E '(>|>>|rm |mv |mkdir |cp |touch |chmod )' "$K/install/p2000-bootlog" | grep -v -e ':#' -e '>&2' -e '2>/dev/null' -e '> /dev/null' | grep -q . &&
	ok "bootlog: p2000-bootlog has no command that writes, removes or renames a file" || bad "bootlog: viewer writes: $(grep -n -E '(>|>>|rm |mv |mkdir |cp |touch |chmod )' "$K/install/p2000-bootlog" | grep -v -e ':#' -e '>&2' -e '2>/dev/null' -e '> /dev/null' | head -n 3)"
sh -n "$K/install/bootlog.sh" && sh -n "$K/install/p2000-bootlog" && ok "bootlog: bootlog.sh and p2000-bootlog parse" || bad "bootlog: syntax error"

echo "bootlog checks failed: $fails"
exit "$fails"
