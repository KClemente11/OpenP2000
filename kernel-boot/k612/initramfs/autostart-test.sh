#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# autostart-test.sh INITRAMFS_DIR - offline checks of the autostart: init's
# kill switch (the autostart() function of init, run with stubbed command
# line and stick) and p2000-autostart's order, idempotence, failure handling
# and settings parsing (the script loaded with P2000_AUTOSTART_LIB=1, every
# primitive that touches the system replaced by a stub that records what it
# would do). verify.sh runs it; not part of the initramfs. Nothing here
# mounts, loads a module, starts a process or writes outside a temporary
# directory. Prints "ok:"/"FAIL:" lines; exit status = number of failures.
set -u
D=$1
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok: autostart: $*"; }
bad() { echo "FAIL: autostart: $*"; fails=$((fails + 1)); }

# ---- init's switch -----------------------------------------------------------
# switch CMDLINE MARKER(0|1) ROOT(0|1): prints LAUNCH when init would start it
switch() {
	rm -rf "$T/sw" && mkdir -p "$T/sw/mnt" "$T/sw/newroot/etc"
	[ "$2" = 1 ] && : > "$T/sw/mnt/p2000-autostart.off"
	[ "$3" = 1 ] && : > "$T/sw/newroot/etc/p2000-root"
	{
		echo "say() { :; }; uptime_s() { echo 1.0; }"
		echo "cat() { if [ \"\$1\" = /proc/cmdline ]; then echo '$1'; else command cat \"\$@\"; fi; }"
		sed -n '/^autostart() {/,/^}/p' "$D/init" | sed -e "s#/newroot/#$T/sw/newroot/#g" -e "s#/mnt/#$T/sw/mnt/#g" \
			-e 's#(p2000-autostart .*&)#echo LAUNCH#'
		echo autostart
	} > "$T/sw.sh"
	sh "$T/sw.sh"
}
[ "$(switch 'console=tty0 rdinit=/init' 0 1)" = LAUNCH ] && ok "init starts it after the stick root by default" || bad "init does not start it by default"
[ -z "$(switch 'console=tty0 p2000.autostart=0 rdinit=/init' 0 1)" ] && ok "p2000.autostart=0 on the command line keeps it off" || bad "p2000.autostart=0 ignored"
[ -z "$(switch 'console=tty0 rdinit=/init' 1 1)" ] && ok "p2000-autostart.off on the stick keeps it off" || bad "marker file ignored"
[ -z "$(switch 'console=tty0 rdinit=/init' 0 0)" ] && ok "no stick root, no autostart" || bad "started without a stick root"
[ "$(switch 'console=tty0 p2000.autostart=1' 0 1)" = LAUNCH ] && ok "only the exact word p2000.autostart=0 turns it off" || bad "p2000.autostart=1 turned it off"
grep -q 'root_up && autostart' "$D/init" && ok "init runs it only after a successful root_up" || bad "init does not chain autostart to root_up"

# ---- p2000-autostart with stubs ------------------------------------------------
# A fake unit in $U: modules in $U/mods/<g>, state files in $U/state, the trace
# in $U/trace. run SETUP_SNIPPET runs main once and leaves the trace.
GROUPS_ALL="bt i2c audio media"
fresh() {
	U=$T/u; rm -rf "$U"; mkdir -p "$U/mods" "$U/state" "$U/root/etc" "$U/root/run" "$U/root/tmp" "$U/run" "$U/mnt"
	: > "$U/clock"
	: > "$U/root/etc/p2000-root"
	for g in $GROUPS_ALL; do
		mkdir -p "$U/mods/$g"
		for m in 1 2 3; do echo "$g-m$m.ko" >> "$U/mods/$g/load-order.txt"; : > "$U/mods/$g/$g-m$m.ko"; done
	done
	: > "$U/state/carry"
}
run() {
	cat > "$T/run.sh" <<EOF
P2000_AUTOSTART_LIB=1
. "$D/p2000-autostart"
U="$U"
ROOT=\$U/root MODS=\$U/mods STATUS=\$U/run/status LOCK=\$U/run/lock SETTINGS=\$U/mnt/p2000-openmmi.conf UI_BIN=/nonexistent
AUDIO_RC=\$U/run/audio-rc TIMES_LINK=\$U/run/boot-times-link MCU_RC=\$U/run/mcu-rc
CORE_LOG=\$U/root/tmp/livi-core.log LIVI_T=\$U/run/livi-t MEDIA_RC=\$U/run/media-rc
wlan_present() { [ ! -e "\$U/state/nowlan" ]; }
rec() { printf '%s\n' "\$*" >> "\$U/trace"; }
now() { echo 1.0; }
pause() { rec PAUSE; }
# the background waits' clock: 0.3 s per poll (shared by both waits; tenths of a
# second from 10.0 s); \$U/state/log-at-N is added to core's log at poll N
clock_ds() { echo \$((100 + \$(cat "\$U/clock" | wc -l) * 3)); }
poll_pause() {
	rec POLL; echo >> "\$U/clock"; pn=\$(cat "\$U/clock" | wc -l)
	for lf in "\$U"/state/log-at-*; do
		[ -e "\$lf" ] && [ "\${lf##*-}" -le "\$pn" ] || continue
		mv "\$lf" "\$U/state/used-\${lf##*/}" 2>/dev/null && cat "\$U/state/used-\${lf##*/}" >> "\$CORE_LOG"
	done
}
fb_is_lcd() { [ -e "\$U/state/lcd" ]; }
lcd_start() { rec LCD_START; : > "\$U/state/lcd"; }
mod_loaded() { [ -e "\$U/state/mod-\$1" ]; }
insmod_ko() { rec "INSMOD \${1##*/}"; [ -e "\$U/state/fail-\${1##*/}" ] && return 1; : > "\$U/state/mod-\${1##*/}"; }
group_ready() { [ -e "\$U/state/mod-\$1-m3.ko" ]; }
ui_running() { [ -e "\$U/state/ui" ]; }
ui_start() { rec UI_START; : > "\$U/state/ui"; }
outer() { rec "OUTER \$1"; }
in_root() { rec "ROOT \$*"; case "\$*" in "openp2000-carplay start") : > "\$U/state/livi" ;; esac; }
livi_running() { [ -e "\$U/state/livi" ]; }
config_present() { [ -e "\$U/state/config" ]; }
have_passphrase_source() { [ -e "\$U/state/carry" ]; }
net_settled() { :; }
write_config() { rec "CONFIG \$CP_HAND \$CP_DOCK \$CP_DPI \$CP_SAFE \$CP_VIEW \$CP_INPUT"; : > "\$U/state/config"; }
$1
main
EOF
	: > "$U/trace"
	sh "$T/run.sh" > "$U/out" 2>&1
}
# before A B: the first trace line matching A comes before the first matching B
before() {
	a=$(grep -n -m1 -- "$1" "$U/trace" | cut -d: -f1); b=$(grep -n -m1 -- "$2" "$U/trace" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}
last_status() { tail -n 1 "$U/run/status" | cut -d' ' -f2-; }

fresh; run ""
[ "$(last_status)" = "done 0" ] && ok "fresh unit: every step, done 0" || { cat "$U/out"; bad "fresh unit: status $(last_status)"; }
before LCD_START "OUTER prep" && before "OUTER prep" UI_START && before UI_START INSMOD &&
	ok "order: LCD, console/framebuffer prep, then the UI before any module" || bad "order of LCD/prep/UI: $(tr '\n' '|' < "$U/trace")"
# audio loads in the background from services-bt on, so only its own order and
# its place after services-bt are fixed; bt, i2c and media keep theirs
want="INSMOD bt-m1.ko INSMOD bt-m2.ko INSMOD bt-m3.ko INSMOD i2c-m1.ko INSMOD i2c-m2.ko INSMOD i2c-m3.ko INSMOD media-m1.ko INSMOD media-m2.ko INSMOD media-m3.ko"
[ "$(grep '^INSMOD' "$U/trace" | grep -v audio | tr '\n' ' ' | sed 's/ $//')" = "$want" ] &&
	[ "$(grep '^INSMOD audio' "$U/trace" | tr '\n' ' ' | sed 's/ $//')" = "INSMOD audio-m1.ko INSMOD audio-m2.ko INSMOD audio-m3.ko" ] &&
	ok "modules: bt, i2c, media in order; audio in its own order" || bad "module order: $(grep '^INSMOD' "$U/trace" | tr '\n' ' ')"
before "INSMOD i2c-m3.ko" "ROOT openp2000-services start bt" && before "ROOT openp2000-services start bt" CONFIG &&
	ok "services-bt (D-Bus, bluetoothd, Avahi) after the Bluetooth and MFi modules, before the config" || bad "services-bt position"
before CONFIG "OUTER keys" && before "OUTER keys" "ROOT openp2000-carplay start" && before "ROOT openp2000-carplay start" "INSMOD media-m1.ko" &&
	ok "CarPlay first: config, key FIFO, openp2000-carplay start, all before the decoder" || bad "LIVI order"
before "ROOT openp2000-services start bt" "INSMOD audio-m1.ko" && before "INSMOD audio-m3.ko" "ROOT openp2000-services start audio" && ! grep -qx "ROOT openp2000-services start" "$U/trace" &&
	grep -q "^1.0 services-audio ok$" "$U/run/status" && [ "$(grep -n 'services-audio' "$U/run/status" | cut -d: -f1)" -lt "$(grep -n ' done ' "$U/run/status" | cut -d: -f1)" ] &&
	ok "audio in the background from services-bt on: sound card, then PipeWire; reported before done" || bad "services-audio: $(tr '\n' '|' < "$U/run/status")"
! grep -q PAUSE "$U/trace" && ok "config written as soon as the carry and wlan0 are there (no wait for the network start)" || bad "config waited: $(grep -c PAUSE "$U/trace") pauses"
grep -q "^1.0 autostart lcd started$" "$U/root/run/p2000-boot-times" && grep -q "^1.0 autostart livi started$" "$U/root/run/p2000-boot-times" &&
	[ "$(readlink "$U/run/boot-times-link")" = "$U/root/run/p2000-boot-times" ] &&
	ok "timing record: every status line in the root's /run/p2000-boot-times, linked outside the root" || bad "boot times: $(cat "$U/root/run/p2000-boot-times" 2>/dev/null | tr '\n' '|')"
grep -q "^CONFIG lhd side 0 0,0,0,0 0,0,0,0 knob$" "$U/trace" && ok "defaults without a settings file: lhd, side dock, knob" || bad "defaults: $(grep CONFIG "$U/trace")"
[ -z "$(ls "$U/mods/"*/*.ko 2>/dev/null)" ] && [ -f "$U/mods/bt/load-order.txt" ] && ok "module files freed after a clean run, load orders kept" || bad "module files not freed"

# PipeWire and the decoder wait for core's log (research/carplay-startup.md):
# without any of its lines, audio at livi started + 8 s, the decoder 12 s after it
grep -q "^1.0 audio-wait livi + 8.0 s after " "$U/run/status" && grep -q "^1.0 media-wait cap 12.0 s after " "$U/run/status" &&
	[ "$(grep -n 'services-audio' "$U/run/status" | cut -d: -f1)" -gt "$(grep -n 'audio-wait' "$U/run/status" | cut -d: -f1)" ] &&
	[ "$(grep -n 'media-wait' "$U/run/status" | cut -d: -f1)" -lt "$(grep -n ' media loaded' "$U/run/status" | cut -d: -f1)" ] &&
	[ "$(grep -n ' media loaded' "$U/run/status" | cut -d: -f1)" -lt "$(grep -n ' done ' "$U/run/status" | cut -d: -f1)" ] &&
	grep -q "^1.0 autostart audio-wait " "$U/root/run/p2000-boot-times" && grep -q "^1.0 autostart media-wait " "$U/root/run/p2000-boot-times" &&
	ok "no core log lines: PipeWire at livi + 8 s, decoder at the 12 s cap, both before done, in the timing record" ||
	bad "waits without log lines: $(tr '\n' '|' < "$U/run/status")"
# second run on the same unit (lock removed as after a manual re-run): nothing done twice
rm -rf "$U/run/lock"; for g in $GROUPS_ALL; do for m in 1 2 3; do : > "$U/mods/$g/$g-m$m.ko"; done; done
run ""
! grep -q "^INSMOD\|^UI_START\|^LCD_START\|^CONFIG" "$U/trace" && [ "$(last_status)" = "done 0" ] &&
	grep -q "config kept" "$U/run/status" && grep -q "ui already running" "$U/run/status" && grep -q "bt already loaded" "$U/run/status" &&
	grep -q "^1.0 media-wait already loaded after " "$U/run/status" &&
	ok "second run: no module, UI, LCD or config action again; services and LIVI only asked (idempotent themselves)" || bad "second run repeated work: $(tr '\n' '|' < "$U/trace")"
# lock held: nothing at all
: > "$U/trace"; run ""; [ ! -s "$U/trace" ] && ok "a second instance while the lock is held does nothing" || bad "lock not respected"

# the helper's adapter line and the phone's connect end both waits early (no address in any record)
fresh
echo '[  14.2] [helper] [helperd] adapter DC:A6:32:00:00:1F up (RFCOMM ch 3)' > "$U/state/log-at-2"
echo '[  20.8] [helper] [helperd] phone connected mac=DC:A6:32:00:00:2E' > "$U/state/log-at-4"
run ""
grep -q "^1.0 audio-wait helper up after " "$U/run/status" && grep -q "^1.0 media-wait phone connected after " "$U/run/status" &&
	[ "$(grep -c '^POLL$' "$U/trace")" -le 8 ] && [ "$(last_status)" = "done 0" ] &&
	before "INSMOD audio-m3.ko" "ROOT openp2000-services start audio" &&
	ok "core's 'adapter ... up' and 'phone connected' lines end the waits early" ||
	bad "early waits: $(grep -c '^POLL$' "$U/trace") polls, $(tr '\n' '|' < "$U/run/status")"
! grep -q -i 'DC:A6\|mac=' "$U/run/status" "$U/root/run/p2000-boot-times" "$U/out" &&
	ok "the waits' records carry no address from core's log" || bad "an address from core's log in a record"
fresh; echo '[  14.0] [helper] [cp] published _airplay._tcp on wlan0' > "$U/state/log-at-1"
echo '[  18.0] [core] active session #1' > "$U/state/log-at-3"; run ""
grep -q "^1.0 audio-wait helper up after " "$U/run/status" && grep -q "^1.0 media-wait phone connected after " "$U/run/status" &&
	ok "'published _airplay._tcp' and 'active session' count as well" || bad "published/active session: $(tr '\n' '|' < "$U/run/status")"
# paging without a connect: the decoder 3 s after the page
fresh; echo '[  16.0] [helper] [cp] reconnect: paging DC:A6:32:00:00:2E' > "$U/state/log-at-1"; run ""
grep -q "^1.0 media-wait paging + 3.0 s after " "$U/run/status" && [ "$(last_status)" = "done 0" ] &&
	ok "'reconnect: paging' without a connect: decoder 3 s later" || bad "paging: $(tr '\n' '|' < "$U/run/status")"
# a late LIVI start (the Wi-Fi wait runs the clock on): PipeWire 20 s after services-bt at most.
# The Wi-Fi wait's first pause holds until the audio wait has decided (10 s of real
# time at most): otherwise, on a loaded machine, the main loop could run the shared
# fake clock past the cap and start LIVI before the background wait read its own start.
fresh; : > "$U/state/nowlan"; run 'net_settled() { return 1; }
pause() { rec PAUSE; echo >> "$U/clock"; hold=0
	while ! grep -q audio-wait "$U/run/status" 2>/dev/null && [ "$hold" -lt 200 ]; do sleep 0.05; hold=$((hold + 1)); done; }'
grep -q "^1.0 audio-wait cap 20.0 s after " "$U/run/status" && grep -q "^1.0 services-audio ok$" "$U/run/status" &&
	ok "LIVI late: PipeWire at the 20 s cap after services-bt" || bad "audio cap: $(tr '\n' '|' < "$U/run/status")"
# a decoder module that does not load still counts
fresh; : > "$U/state/fail-media-m2.ko"; run ""
grep -q "media failed (insmod media-m2.ko)" "$U/run/status" && [ "$(last_status)" = "done 1" ] &&
	ok "a failed decoder group in the background still counts (done 1)" || bad "media failure: $(tr '\n' '|' < "$U/run/status")"

# failures: a module that does not load; the run goes on and reports it
fresh; : > "$U/state/fail-i2c-m2.ko"; run ""
grep -q "i2c failed (insmod i2c-m2.ko)" "$U/run/status" && grep -q "INSMOD audio-m1.ko" "$U/trace" && grep -q "ROOT openp2000-carplay start" "$U/trace" &&
	[ "$(last_status)" = "done 1" ] && [ -f "$U/mods/bt/bt-m1.ko" ] &&
	ok "a failed group is reported (done 1), later steps still run, module files kept" || bad "failure handling: $(tr '\n' '|' < "$U/run/status")"
# groups built into the kernel (install/inner.sh leaves them out: empty load-order.txt):
# nothing loaded, the device present at once or after a wait; a listed module that is
# built in (mod_builtin) is skipped, the others still load
fresh; : > "$U/mods/bt/load-order.txt"; rm -f "$U/mods/bt/"*.ko; : > "$U/state/mod-bt-m3.ko"; : > "$U/mods/i2c/load-order.txt"
run 'pause() { rec PAUSE; : > "$U/state/mod-i2c-m3.ko"; }
mod_builtin() { [ "$1" = audio-m2.ko ]; }'
grep -q "^1.0 bt built in$" "$U/run/status" && grep -q "^1.0 i2c built in (device after a wait)$" "$U/run/status" &&
	[ "$(grep '^INSMOD' "$U/trace" | tr '\n' ' ' | sed 's/ $//')" = "INSMOD audio-m1.ko INSMOD audio-m3.ko INSMOD media-m1.ko INSMOD media-m2.ko INSMOD media-m3.ko" ] &&
	[ "$(last_status)" = "done 0" ] && before "ROOT openp2000-services start bt" CONFIG &&
	ok "built-in groups: no insmod, status 'built in', device waited for; a built-in module of a list is skipped" ||
	bad "built-in groups: $(tr '\n' '|' < "$U/run/status") / $(grep '^INSMOD' "$U/trace" | tr '\n' ' ')"
# the group's device already there (a built-in driver made it: hci0 with Bluetooth
# built in) while listed modules are still missing (rfcomm, AF_ALG): they are loaded
fresh; : > "$U/state/mod-bt-m3.ko"; run ""
grep -q "^INSMOD bt-m1.ko$" "$U/trace" && grep -q "^INSMOD bt-m2.ko$" "$U/trace" && ! grep -q "^INSMOD bt-m3.ko$" "$U/trace" &&
	grep -q "^1.0 bt loaded$" "$U/run/status" && [ "$(last_status)" = "done 0" ] &&
	ok "device present but listed modules missing: the missing ones are loaded (status 'loaded')" ||
	bad "device present, modules missing: $(tr '\n' '|' < "$U/run/status") / $(grep '^INSMOD' "$U/trace" | tr '\n' ' ')"
fresh; : > "$U/mods/i2c/load-order.txt"; run ""
grep -q "^1.0 i2c failed (built in, no device)$" "$U/run/status" && [ "$(last_status)" = "done 1" ] && grep -q "ROOT openp2000-carplay start" "$U/trace" &&
	ok "a built-in group whose device never appears: reported after 10 s, later steps still run" || bad "built-in group without device: $(tr '\n' '|' < "$U/run/status")"
# no carry archive: no passphrase, so no config and no LIVI, the rest runs
fresh; rm -f "$U/state/carry"; run ""
grep -q "config skipped" "$U/run/status" && grep -q "livi not started" "$U/run/status" && ! grep -q "openp2000-carplay start" "$U/trace" &&
	grep -q UI_START "$U/trace" && grep -q "ROOT openp2000-services start audio" "$U/trace" && ! grep -q PAUSE "$U/trace" &&
	ok "without the carry archive (network start finished): UI and both service parts at once, no config, no LIVI" || bad "no-carry handling"
grep -q "^1.0 audio-wait no livi after 0.0 s$" "$U/run/status" && grep -q "^1.0 media-wait no livi after 0.0 s$" "$U/run/status" && ! grep -q '^POLL$' "$U/trace" &&
	ok "without LIVI: PipeWire and the decoder at once (no wait for core's log)" || bad "no-LIVI waits: $(tr '\n' '|' < "$U/run/status")"
# the carry is there but wlan0 not yet, the network start still running: waited for, 30 s at most
fresh; : > "$U/state/nowlan"; run "net_settled() { return 1; }"
[ "$(grep -c '^PAUSE$' "$U/trace")" = 150 ] && grep -q "config written" "$U/run/status" &&
	ok "carry without wlan0 and no network status: waits 30 s at most (150 x 0.2 s), then goes on" || bad "wlan0 wait: $(grep -c PAUSE "$U/trace")"
# no stick root
fresh; rm -f "$U/root/etc/p2000-root"; run ""
grep -q "root failed" "$U/run/status" && [ ! -s "$U/trace" ] && ok "no stick root: stops at once" || bad "no stick root"

# settings file: CR line ends, comments, bad values keep defaults, unknown keys ignored
fresh
printf '# this car\r\nCP_HAND=rhd\r\nCP_DOCK=bottom\nCP_DPI=134\nCP_SAFE=10,0,20,0\nCP_VIEW=1,2,3\nCP_INPUT=touch\nCP_UI=1\nCP_HAND2=x\nWIFI_PASS=nope\nnot a line\nCP_DPI=$(reboot)\n' > "$U/mnt/p2000-openmmi.conf"
run ""
grep -q "^CONFIG rhd bottom 134 10,0,20,0 0,0,0,0 touch$" "$U/trace" && ok "settings: valid keys taken (CR stripped), bad CP_VIEW and CP_DPI keep the default" ||
	bad "settings parse: $(grep CONFIG "$U/trace")"
grep -q "unknown key CP_HAND2" "$U/out" && grep -q "unknown key WIFI_PASS" "$U/out" && grep -q "not KEY=value" "$U/out" &&
	! grep -q nope "$U/out" && ok "settings: unknown keys and malformed lines reported by name only" || bad "settings reporting"
printf 'CP_UI=0\n' > "$U/mnt/p2000-openmmi.conf"; rm -rf "$U/run/lock" "$U/state/ui"; run ""
! grep -q UI_START "$U/trace" && grep -q "ui off" "$U/run/status" && ok "CP_UI=0: no UI (headless; openp2000-carplay then starts the key bridge)" || bad "CP_UI=0"
# the shipped settings file for this car parses cleanly to rhd
if [ -f "$D/../rootfs/p2000-openmmi.conf" ]; then
	fresh; cp "$D/../rootfs/p2000-openmmi.conf" "$U/mnt/p2000-openmmi.conf"; run ""
	grep -q "^CONFIG rhd side 0 0,0,0,0 0,0,0,0 knob$" "$U/trace" && ! grep -q "ignored\|default kept" "$U/out" &&
		ok "rootfs/p2000-openmmi.conf: rhd, side dock, knob, no warnings" || bad "rootfs/p2000-openmmi.conf: $(grep CONFIG "$U/trace"); $(grep 'settings' "$U/out")"
fi
echo "autostart checks failed: $fails"
exit "$fails"
