#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# autostart-test.sh K612_DIR - offline checks of the install autostart
# (install/p2000-autostart on top of initramfs/p2000-autostart) and of
# install/hostapd-wait. Both scripts are loaded as libraries; every primitive
# that would mount, load a module or touch the system is a stub that records
# what it would do, on a fake unit in a temporary directory. The stick hygiene
# (update -> update.done) runs its real code on files there. install/verify.sh
# runs it; not part of the initramfs. Prints "ok:"/"FAIL:" lines; exit status
# = number of failures.
set -u
export LC_ALL=C	# byte-wise tr/grep on the fake zImage (as BusyBox on the unit)
K=$1
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok: install: $*"; }
bad() { echo "FAIL: install: $*"; fails=$((fails + 1)); }
GROUPS_ALL="bt i2c audio media"
ID=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef

# A fake unit in $U: initramfs manifests in $U/mods, the stick in $U/mnt, the
# modules image content in $U/img (what kmod_mount "mounts" at $U/kmod).
fresh() {
	U=$T/u; rm -rf "$U"; mkdir -p "$U/mods" "$U/img/firmware/rtl_bt" "$U/state" "$U/root/etc" "$U/root/run" "$U/run" "$U/mnt" "$U/etc"
	: > "$U/root/etc/p2000-root"; : > "$U/state/carry"
	echo kid-1 > "$U/etc/p2000-kernel-id"; cp "$U/etc/p2000-kernel-id" "$U/img/p2000-kernel-id"
	for g in $GROUPS_ALL; do
		mkdir -p "$U/mods/$g" "$U/img/$g"
		for m in 1 2 3; do echo "$g-m$m.ko" >> "$U/mods/$g/load-order.txt"; echo "$g$m" > "$U/img/$g/$g-m$m.ko"; done
		echo "sums-$g" > "$U/mods/$g/SHA256SUMS"
		cp "$U/mods/$g/load-order.txt" "$U/mods/$g/SHA256SUMS" "$U/img/$g/"
	done
	: > "$U/mnt/p2000-modules.sqsh"
	mkdir -p "$U/img/bin"; printf '#!/bin/sh\n' > "$U/img/bin/p2000-mcu-ready"; chmod 755 "$U/img/bin/p2000-mcu-ready"
	printf 'kernel\r\n' > "$U/mnt/update"
	zimage "$ID"
	echo "$ID" > "$U/state/dt-id"
	echo rw > "$U/state/mode"
}
# zimage ID: a fake zImage whose appended device tree names ID
zimage() {
	{ head -c 70000 /dev/urandom | tr -d 'p'; printf '\320\015\376\355\000\000\000\001\000\000\000\053%s\000\000\000\000\011' "$1"; } > "$U/mnt/zImage"
}
run() {
	cat > "$T/run.sh" <<EOF
P2000_INSTALL_LIB=1 P2000_AUTOSTART_BASE="$K/initramfs/p2000-autostart" P2000_HYGIENE_LIB="$K/install/stick-hygiene.sh"
. "$K/install/p2000-autostart"
U="$U"
ROOT=\$U/root MODS=\$U/mods STATUS=\$U/run/status LOCK=\$U/run/lock SETTINGS=\$U/mnt/p2000-openmmi.conf UI_BIN=/nonexistent
AUDIO_RC=\$U/run/audio-rc TIMES_LINK=\$U/run/boot-times-link MCU_RC=\$U/run/mcu-rc
CORE_LOG=\$U/root/tmp/livi-core.log LIVI_T=\$U/run/livi-t MEDIA_RC=\$U/run/media-rc
# the shared autostart's background waits (initramfs/autostart-test.sh tests them): 0.3 s per poll
poll_pause() { echo >> "\$U/run/clock"; }
clock_ds() { echo \$((100 + \$(cat "\$U/run/clock" 2>/dev/null | wc -l) * 3)); }
wlan_present() { [ ! -e "\$U/state/nowlan" ]; }
STICK=\$U/mnt KMOD_IMG=\$U/mnt/p2000-modules.sqsh KMOD_DIR=\$U/kmod KERNEL_ID=\$U/etc/p2000-kernel-id
UPDATE_STATUS=\$U/run/update.status MCU_ENABLE=\$U/mnt/p2000-mcu-ready.enable MCU_LOG=\$U/run/mcu.log
rec() { printf '%s\n' "\$*" >> "\$U/trace"; }
now() { echo 1.0; }
pause() { :; }
fb_is_lcd() { [ -e "\$U/state/lcd" ]; }
lcd_start() { rec LCD_START; : > "\$U/state/lcd"; }
mod_loaded() { [ -e "\$U/state/mod-\$1" ]; }
group_ready() { [ -e "\$U/state/mod-\$1-m3.ko" ]; }
ui_running() { [ -e "\$U/state/ui" ]; }
ui_start() { rec UI_START; : > "\$U/state/ui"; }
outer() { rec "OUTER \$1"; }
in_root() { rec "ROOT \$*"; case "\$*" in "openp2000-carplay start") : > "\$U/state/livi" ;; esac; }
livi_running() { [ -e "\$U/state/livi" ]; }
config_present() { [ -e "\$U/state/config" ]; }
have_passphrase_source() { [ -e "\$U/state/carry" ]; }
net_settled() { :; }
write_config() { rec CONFIG; : > "\$U/state/config"; }
running_zimage_id() { cat "\$U/state/dt-id" 2>/dev/null; }
stick_mode() { cat "\$U/state/mode"; }
stick_remount() { rec "REMOUNT \$1"; [ ! -e "\$U/state/wp" ] || return 1; echo "\$1" > "\$U/state/mode"; }
fat_errors() { [ -e "\$U/state/faterr" ]; }
_real_rename() { mv -f "\$STICK/update" "\$STICK/update.done"; }
stick_rename() { [ "\$(cat "\$U/state/mode")" = rw ] || { echo "mv: Read-only file system" >&2; return 1; }; rec RENAME; _real_rename; }
kmod_mounted() { [ -e "\$U/state/mounted" ]; }
kmod_mount() { rec MOUNT; [ ! -e "\$U/state/mountfail" ] || return 1; mkdir -p "\$KMOD_DIR" && cp -R "\$U/img/." "\$KMOD_DIR/" && : > "\$U/state/mounted"; }
kmod_umount() { rec UMOUNT; rm -rf "\$KMOD_DIR" "\$U/state/mounted"; }
fw_path_set() { rec "FWPATH \$1"; }
mcu_ready_send() { rec MCU_SEND; return \$(cat "\$U/state/mcu-rc" 2>/dev/null || echo 0); }
kmod_insmod() { rec "INSMOD \${1#\$U/}"; [ -f "\$1" ] || return 1; : > "\$U/state/mod-\${1##*/}"; }
$1
main
EOF
	: > "$U/trace"
	sh "$T/run.sh" > "$U/out" 2>&1
}
st() { grep "^1.0 $1 " "$U/run/status" | head -n 1 | cut -d' ' -f3-; }
last_status() { tail -n 1 "$U/run/status" | cut -d' ' -f2-; }

# ---- the whole run --------------------------------------------------------------
fresh; run ""
[ "$(last_status)" = "done 0" ] && ok "fresh unit: every step, done 0" || { cat "$U/out"; bad "fresh unit: status $(last_status)"; }
[ "$(sed -n '1,5p' "$U/run/status" | cut -d' ' -f2 | tr '\n' ' ')" = "start update modules mcu-ready lcd " ] &&
	ok "status: start, update, modules, mcu-ready, then the shared steps" || bad "status order: $(cut -d' ' -f2 "$U/run/status" | tr '\n' ' ')"
[ ! -e "$U/mnt/update" ] && [ "$(cat "$U/mnt/update.done")" = "$(printf 'kernel\r')" ] && [ "$(st update)" = "renamed to update.done" ] &&
	ok "kernel-only update with the running kernel's zImage: renamed to update.done" || bad "update not renamed: $(st update)"
# audio loads in the background (from services-bt on): its own order only
want="INSMOD kmod/bt/bt-m1.ko INSMOD kmod/bt/bt-m2.ko INSMOD kmod/bt/bt-m3.ko INSMOD kmod/i2c/i2c-m1.ko INSMOD kmod/i2c/i2c-m2.ko INSMOD kmod/i2c/i2c-m3.ko INSMOD kmod/media/media-m1.ko INSMOD kmod/media/media-m2.ko INSMOD kmod/media/media-m3.ko"
[ "$(grep '^INSMOD' "$U/trace" | grep -v /audio/ | tr '\n' ' ' | sed 's/ $//')" = "$want" ] &&
	[ "$(grep '^INSMOD kmod/audio/' "$U/trace" | tr '\n' ' ' | sed 's/ $//')" = "INSMOD kmod/audio/audio-m1.ko INSMOD kmod/audio/audio-m2.ko INSMOD kmod/audio/audio-m3.ko" ] &&
	ok "modules: read from the mounted p2000-modules.sqsh, bt i2c media in order, audio in its own order" || bad "module paths: $(grep '^INSMOD' "$U/trace" | tr '\n' ' ')"
grep -qx "FWPATH $U/kmod/firmware" "$U/trace" && [ "$(grep -n -m1 FWPATH "$U/trace" | cut -d: -f1)" -lt "$(grep -n -m1 INSMOD "$U/trace" | cut -d: -f1)" ] &&
	ok "firmware path set to the image's firmware/ before the first module" || bad "firmware path: $(grep FWPATH "$U/trace")"
[ "$(grep -c '^MOUNT$' "$U/trace")" = 1 ] && [ -f "$U/kmod/bt/bt-m1.ko" ] && [ -f "$U/mods/bt/load-order.txt" ] && ! grep -q UMOUNT "$U/trace" &&
	ok "image mounted once and kept; nothing deleted from it; manifests kept" || bad "image handling: $(tr '\n' '|' < "$U/trace")"
grep -q "^1.0 modules from p2000-modules.sqsh (kid-1)$" "$U/run/status" && ok "status names the kernel id" || bad "modules status: $(st modules)"

# second run, lock held: nothing at all
: > "$U/trace"; run ""; [ ! -s "$U/trace" ] && ok "a second instance while the lock is held does nothing" || bad "lock not respected"
# re-run with the lock removed: image already mounted, no second mount, update now absent
rm -rf "$U/run/lock"; run ""
! grep -q '^MOUNT$\|^INSMOD' "$U/trace" && [ "$(st update)" = "none on the stick" ] && [ "$(last_status)" = "done 0" ] &&
	ok "re-run: no second mount or insmod, no update file reported as none" || bad "re-run: $(tr '\n' '|' < "$U/trace") / $(st update)"

# ---- update hygiene cases --------------------------------------------------------
fresh; printf 'kernel userdata\r\n' > "$U/mnt/update"; run ""
[ -f "$U/mnt/update" ] && [ ! -e "$U/mnt/update.done" ] && [ "$(st update)" = "kept (not kernel-only)" ] &&
	ok "update with another token: kept" || bad "other token: $(st update)"
fresh; { printf 'kernel\n'; head -c 100 /dev/zero | tr '\0' ' '; } > "$U/mnt/update"; run ""
[ -f "$U/mnt/update" ] && [ "$(st update)" = "kept (not kernel-only)" ] && ok "over-long update file: kept" || bad "long update: $(st update)"
fresh; printf 'KERNEL\r\n' > "$U/mnt/update"; run ""
[ -f "$U/mnt/update" ] && ok "only the exact token kernel counts" || bad "KERNEL renamed"
fresh; rm "$U/mnt/update"; run ""
[ "$(st update)" = "none on the stick" ] && [ ! -e "$U/mnt/update.done" ] && [ "$(last_status)" = "done 0" ] && ok "no update file: nothing to do" || bad "no update: $(st update)"
fresh; zimage fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210; run ""
[ -f "$U/mnt/update" ] && [ "$(st update)" = "kept (the stick's zImage is not the running kernel)" ] &&
	ok "stick zImage of another build (a pending flash): kept" || bad "other zImage: $(st update)"
fresh; rm "$U/mnt/zImage"; run ""
[ -f "$U/mnt/update" ] && [ "$(st update)" = "kept (the stick's zImage is not the running kernel)" ] && ok "no zImage on the stick: kept" || bad "no zImage: $(st update)"
fresh; rm "$U/state/dt-id"; run ""
[ -f "$U/mnt/update" ] && [ "$(st update)" = "kept (this kernel has no zImage id)" ] && ok "kernel without a zImage id: kept" || bad "no id: $(st update)"
fresh; mkdir "$U/mnt/update.done"; run ""
[ -f "$U/mnt/update" ] && [ "$(st update)" = "kept (update.done is not a file)" ] && ok "update.done a directory: kept" || bad "update.done dir: $(st update)"
fresh; echo old > "$U/mnt/update.done"; run ""
[ ! -e "$U/mnt/update" ] && [ "$(cat "$U/mnt/update.done")" = "$(printf 'kernel\r')" ] && ok "an old update.done is replaced" || bad "old update.done: $(st update)"
fresh; echo ro > "$U/state/mode"; run ""
[ ! -e "$U/mnt/update" ] && [ "$(grep '^REMOUNT' "$U/trace" | tr '\n' ' ')" = "REMOUNT rw REMOUNT ro " ] &&
	[ "$(cat "$U/state/mode")" = ro ] && [ "$(st update)" = "renamed to update.done (stick read-write for the rename)" ] &&
	ok "read-only stick: opened for the rename only, read-only again" || bad "ro stick: $(st update) / $(grep REMOUNT "$U/trace" | tr '\n' ' ')"
fresh; echo ro > "$U/state/mode"; : > "$U/state/faterr"; run ""
[ -f "$U/mnt/update" ] && ! grep -q REMOUNT "$U/trace" && [ "$(st update)" = "kept (stick read-only after FAT errors)" ] &&
	ok "read-only after FAT errors: kept, never remounted" || bad "fat errors: $(st update)"
fresh; echo ro > "$U/state/mode"; : > "$U/state/wp"; run ""
[ -f "$U/mnt/update" ] && [ "$(st update)" = "kept (stick read-only, write-protected?)" ] && [ "$(last_status)" = "done 0" ] &&
	ok "write-protected stick: kept, the run goes on (done 0)" || bad "write-protected: $(st update) / $(last_status)"
fresh; echo none > "$U/state/mode"; run ""
[ -f "$U/mnt/update" ] && [ "$(st update)" = "kept (stick not mounted)" ] && ok "stick not in the mount table: kept" || bad "unmounted: $(st update)"

# ---- modules image refusals ---------------------------------------------------------
fresh; rm "$U/mnt/p2000-modules.sqsh"; run ""
[ "$(st modules)" = "failed (no p2000-modules.sqsh on the stick)" ] && grep -q "bt failed (insmod bt-m1.ko)" "$U/run/status" &&
	grep -q "ROOT openp2000-carplay start" "$U/trace" && [ ! -e "$U/mnt/update" ] &&
	ok "no modules image: reported, groups fail, the rest (update, UI, services, LIVI) still runs" || bad "no image: $(tr '\n' '|' < "$U/run/status")"
fresh; echo kid-2 > "$U/img/p2000-kernel-id"; run ""
grep -qx UMOUNT "$U/trace" && ! grep -q FWPATH "$U/trace" && [ "$(st modules)" = "failed (p2000-modules.sqsh was built for another kernel: id)" ] &&
	[ -z "$(ls "$U/state" | grep '^mod-')" ] && ok "image from another build (id): unmounted, no firmware path, nothing loaded from it" || bad "id mismatch: $(st modules)"
fresh; echo other > "$U/img/audio/SHA256SUMS"; run ""
[ "$(st modules)" = "failed (p2000-modules.sqsh was built for another kernel: audio)" ] && grep -qx UMOUNT "$U/trace" &&
	ok "image whose audio SHA256SUMS differ: refused" || bad "sums mismatch: $(st modules)"
fresh; : > "$U/state/mountfail"; run ""
[ "$(st modules)" = "failed (cannot mount p2000-modules.sqsh)" ] && ok "mount failure reported" || bad "mount failure: $(st modules)"

# ---- init already did the hygiene ------------------------------------------------
fresh; echo "renamed to update.done" > "$U/run/update.status"; run ""
[ -f "$U/mnt/update" ] && [ "$(st update)" = "renamed to update.done (by init at the stick mount)" ] &&
	ok "init's hygiene result is reported, the rule is not applied twice" || bad "init status: $(st update)"

# ---- MCU ready command (opt-in) -----------------------------------------------------
fresh; run ""
[ "$(st mcu-ready)" = "off (no p2000-mcu-ready.enable on the stick, no /etc/openp2000/mcu-ready.enable in the root)" ] && ! grep -q MCU_SEND "$U/trace" &&
	ok "mcu-ready: nothing sent with neither the stick's nor the root's enable file" || bad "mcu-ready default: $(st mcu-ready)"
fresh; : > "$U/mnt/p2000-mcu-ready.enable"; run ""
[ "$(st mcu-ready)" = "sent (enabled by p2000-mcu-ready.enable on the stick)" ] && [ "$(grep -c MCU_SEND "$U/trace")" = 1 ] && [ "$(last_status)" = "done 0" ] &&
	ok "mcu-ready: one send with the enable file on the stick, status names it" || bad "mcu-ready enabled: $(st mcu-ready)"
# the send runs in the background: a slow one (1 s here) holds neither the LCD, the UI nor Bluetooth;
# its status line comes when it has finished, at the latest right before "done"
fresh; : > "$U/mnt/p2000-mcu-ready.enable"; run 'mcu_ready_send() { sleep 1; rec MCU_SEND; return 0; }'
o=$(cut -d' ' -f2 "$U/run/status" | tr '\n' ' ')
[ "$(grep -n -m1 '^MCU_SEND' "$U/trace" | cut -d: -f1)" -gt "$(grep -n -m1 '^UI_START' "$U/trace" | cut -d: -f1)" ] &&
	[ "$(grep -n -m1 '^MCU_SEND' "$U/trace" | cut -d: -f1)" -gt "$(grep -n -m1 '^INSMOD kmod/bt/bt-m3.ko' "$U/trace" | cut -d: -f1)" ] &&
	case "$o" in "start update modules lcd "*" mcu-ready done ") true ;; *) false ;; esac &&
	[ "$(st mcu-ready)" = "sent (enabled by p2000-mcu-ready.enable on the stick)" ] && [ "$(last_status)" = "done 0" ] &&
	grep -q "autostart mcu-ready sending in the background" "$U/root/run/p2000-boot-times" &&
	ok "mcu-ready: same gate and send, in the background (LCD, UI, Bluetooth do not wait); marked before done" || bad "mcu-ready background: $o / $(tr '\n' '|' < "$U/trace")"
fresh; mkdir -p "$U/root/etc/openp2000"; : > "$U/root/etc/openp2000/mcu-ready.enable"; run ""
[ "$(st mcu-ready)" = "sent (enabled by /etc/openp2000/mcu-ready.enable in the root)" ] && [ "$(grep -c MCU_SEND "$U/trace")" = 1 ] &&
	ok "mcu-ready: one send with the root's /etc/openp2000/mcu-ready.enable (no stick file), status names it" || bad "mcu-ready root: $(st mcu-ready)"
fresh; mkdir -p "$U/root/etc/openp2000"; : > "$U/root/etc/openp2000/mcu-ready.enable"; : > "$U/mnt/p2000-mcu-ready.enable"; run ""
[ "$(st mcu-ready)" = "sent (enabled by p2000-mcu-ready.enable on the stick)" ] && [ "$(grep -c MCU_SEND "$U/trace")" = 1 ] &&
	ok "mcu-ready: both enable files: one send (the stick's named)" || bad "mcu-ready both: $(st mcu-ready)"
fresh; mkdir -p "$U/root/etc/openp2000"; : > "$U/root/etc/openp2000/mcu-ready.enable"; : > "$U/mnt/p2000-mcu-ready.enable"; : > "$U/mnt/p2000-mcu-ready.off"; run ""
[ "$(st mcu-ready)" = "off (p2000-mcu-ready.off on the stick)" ] && ! grep -q MCU_SEND "$U/trace" && [ "$(last_status)" = "done 0" ] &&
	ok "mcu-ready: p2000-mcu-ready.off on the stick overrides both enable files, nothing sent" || bad "mcu-ready off: $(st mcu-ready)"
fresh; mkdir -p "$U/root/etc/openp2000"; : > "$U/root/etc/openp2000/mcu-ready.enable"; : > "$U/mnt/p2000-mcu-ready.off"; run ""
[ "$(st mcu-ready)" = "off (p2000-mcu-ready.off on the stick)" ] && ! grep -q MCU_SEND "$U/trace" &&
	ok "mcu-ready: p2000-mcu-ready.off overrides the root's enable file" || bad "mcu-ready off root: $(st mcu-ready)"
fresh; : > "$U/mnt/p2000-mcu-ready.enable"; echo 3 > "$U/state/mcu-rc"; run ""
[ "$(st mcu-ready)" = "failed (port cannot transmit: receive-only or no transmit gate in the device tree; enabled by p2000-mcu-ready.enable on the stick)" ] && [ "$(last_status)" = "done 1" ] &&
	grep -q "ROOT openp2000-carplay start" "$U/trace" && ok "mcu-ready: port without a gate reported (exit 3), the run goes on" || bad "mcu-ready rx-only: $(st mcu-ready)"
fresh; : > "$U/mnt/p2000-mcu-ready.enable"; echo 4 > "$U/state/mcu-rc"; run ""
[ "$(st mcu-ready)" = "failed (gate reports a wrong byte count; see /var/log/mcu.log; enabled by p2000-mcu-ready.enable on the stick)" ] && [ "$(grep -c MCU_SEND "$U/trace")" = 1 ] &&
	[ "$(last_status)" = "done 1" ] && ok "mcu-ready: a wrong gate count reported (exit 4), not retried, the run goes on" || bad "mcu-ready gate count: $(st mcu-ready)"
fresh; : > "$U/mnt/p2000-mcu-ready.enable"; rm "$U/mnt/p2000-modules.sqsh"; run ""
[ "$(st mcu-ready)" = "failed (no p2000-mcu-ready: modules image not attached; enabled by p2000-mcu-ready.enable on the stick)" ] && ! grep -q MCU_SEND "$U/trace" &&
	ok "mcu-ready: no tool without the modules image" || bad "mcu-ready no image: $(st mcu-ready)"

# ---- the LCD start under the boot splash (research/boot-branding.md) -------------------
SPL='lcd_start() { splash_lcd_start; }
splash_state() { cat "$U/state/splash" 2>/dev/null; }
splash_write() { rec "SPLASH $1"; s=$(cat "$U/state/splash" 2>/dev/null); case $1 in redraw) [ "$s" = splash ] || [ "$s" = off ] ;; console) [ "$s" = splash ] && echo console > "$U/state/splash" ;; *) return 1 ;; esac; }
lcd_driver_start() { rec LCD_DRIVER; [ -e "$U/state/lcdfail" ] && return 0; : > "$U/state/lcd"; case "$(cat "$U/state/splash" 2>/dev/null)" in splash|console) echo off > "$U/state/splash" ;; esac; }
console_quiet() { rec QUIET; }
console_bind() { rec "BIND $1"; }
console_say() { rec "CONSOLE_SAY $*"; }
console_log_tail() { rec LOGTAIL; }
FB_MARK=$U/state/fbmark/x'
seq_of() { grep -E '^(QUIET|LCD_DRIVER|BIND|SPLASH|UI_START|OUTER prep|CONSOLE_SAY|LOGTAIL)' "$U/trace" | sed 's/^CONSOLE_SAY.*/CONSOLE_SAY/' | tr '\n' ' ' | sed 's/ $//'; }
fresh; echo splash > "$U/state/splash"; run "$SPL"
[ "$(seq_of)" = "QUIET LCD_DRIVER BIND 0 SPLASH redraw OUTER prep UI_START" ] && [ -e "$U/state/fbmark/x" ] && [ "$(st lcd)" = started ] &&
	[ "$(last_status)" = "done 0" ] && grep -q "splash: kept on the LCD's first page" "$U/out" &&
	ok "splash: console quiet, LCD start, fbcon unbound, picture redrawn, prep's clear skipped, then the UI" || bad "splash: sequence $(seq_of)"
fresh; echo console > "$U/state/splash"; run "$SPL"
[ "$(seq_of)" = "LCD_DRIVER OUTER prep UI_START" ] && [ ! -e "$U/state/fbmark/x" ] &&
	ok "splash: console showing (p2000-diag.on): the LCD start as before" || bad "splash: console case $(seq_of)"
fresh; run "$SPL"
[ "$(seq_of)" = "LCD_DRIVER OUTER prep UI_START" ] && ok "splash: a kernel without the splash: the LCD start as before" || bad "splash: no-splash case $(seq_of)"
fresh; echo splash > "$U/state/splash"; echo CP_UI=0 > "$U/mnt/p2000-openmmi.conf"; run "$SPL"
[ "$(seq_of)" = "LCD_DRIVER OUTER prep" ] && [ "$(st ui)" = "off (CP_UI=0)" ] && ! grep -q '^BIND 1' "$U/trace" &&
	ok "splash: CP_UI=0: no redraw (nothing would replace it), the start as before" || bad "splash: CP_UI=0 $(seq_of)"
fresh; echo splash > "$U/state/splash"; run "$SPL
ui_start() { rec UI_START; return 1; }"
[ "$(seq_of)" = "QUIET LCD_DRIVER BIND 0 SPLASH redraw OUTER prep UI_START BIND 1 CONSOLE_SAY" ] && grep -q "^1.0 ui failed" "$U/run/status" &&
	grep -q "^CONSOLE_SAY OpenP2000: the UI is not running" "$U/trace" &&
	ok "splash: the UI fails after the redraw: fbcon back on the LCD with a message" || bad "splash: ui failed $(seq_of)"
fresh; echo splash > "$U/state/splash"; : > "$U/state/lcdfail"; run "$SPL"
grep -q "^1.0 lcd failed" "$U/run/status" && [ "$(seq_of)" = "QUIET LCD_DRIVER SPLASH console CONSOLE_SAY LOGTAIL" ] && [ "$(cat "$U/state/splash")" = console ] &&
	ok "splash: the LCD driver does not come up: no unbind, the console shown with the kernel's last lines" || bad "splash: lcd failed $(seq_of)"

# ---- the shared parts are the shared file ----------------------------------------
grep -q '^\. "${P2000_AUTOSTART_BASE:-/lib/p2000/p2000-autostart.sh}"$' "$K/install/p2000-autostart" &&
	ok "loads the shared autostart from /lib/p2000/p2000-autostart.sh" || bad "shared autostart path"
b=$(sed -n '/^mark() {/,/^}/p' "$K/initramfs/p2000-autostart" | sed '1d;$d')
i=$(sed -n '/^mark() {/,/^}/p' "$K/install/p2000-autostart" | sed '1d;$d' | head -n "$(printf '%s\n' "$b" | wc -l)")
[ "$b" = "$i" ] && ok "install mark() = the shared mark() + the start hook" || bad "install mark() no longer matches the shared one"

# ---- hostapd-wait ------------------------------------------------------------------
H=$K/install/hostapd-wait
printf '#!/bin/sh\necho "real hostapd $*"\n' > "$T/hostapd"; chmod 755 "$T/hostapd"
[ "$(P2000_HOSTAPD=$T/hostapd sh "$H" -B -t -f /var/log/hostapd.log /carry/hostapd.conf)" = "real hostapd -B -t -f /var/log/hostapd.log /carry/hostapd.conf" ] &&
	ok "hostapd-wait runs the image's hostapd with the same arguments" || bad "hostapd-wait does not pass through"
rm -f "$T/late"; (sleep 1; cp "$T/hostapd" "$T/late"; chmod 755 "$T/late") &
[ "$(P2000_HOSTAPD=$T/late sh "$H" -B x)" = "real hostapd -B x" ] && ok "hostapd-wait waits for the image to be mounted" || bad "hostapd-wait does not wait"
wait
P2000_HOSTAPD=$T/never P2000_HOSTAPD_WAIT=3 sh "$H" -B x > "$T/h.out" 2>&1; rc=$?
[ "$rc" = 1 ] && grep -q "did not appear" "$T/h.out" && ok "hostapd-wait gives up with a message (exit 1) if it never appears" || bad "hostapd-wait timeout rc=$rc"
echo "install autostart checks failed: $fails"
exit "$fails"
