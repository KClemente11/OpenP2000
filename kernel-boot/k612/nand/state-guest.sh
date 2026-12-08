# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# state-guest.sh - runs INSIDE the QEMU guest of nand/state-nandsim-test.sh
# (sourced by its /init, BusyBox ash). Prints "RESULT <scenario> ok|FAIL ...".
# Never part of any image for the unit.
CYCLES=6
for a in $(cat /proc/cmdline); do case $a in p2000cycles=*) CYCLES=${a#p2000cycles=} ;; esac; done
export P2000_STATEFS_VID=2048	# nandsim allows sub-page writes; the ARK driver gives 2048 by itself
export P2000_NAND_ROOT_LIB=/lib/p2000/nand-root.sh P2000_HYGIENE_LIB=/lib/p2000/stick-hygiene.sh
SC=boot
R() { echo "RESULT $SC $*"; }
ok() { R "ok $*"; }
bad() { R "FAIL $*"; }
mt() { sed -n "s/^\(mtd[0-9]*\): .*\"$1\"$/\1/p" /proc/mtd; }
wear() { sed -n 's/^Total numbers of erases: *//p' /sys/kernel/debug/nandsim_wear_report 2>/dev/null; }
up_s() { cut -d' ' -f1 /proc/uptime | cut -d. -f1; }
OTHERS="S-Loader U-boot U-boot_back U-boot-Env arkdata kernel rootfs userdata bootlogo bootanimation reversingtrack Unicode stock-bbt"
# every partition but p2000-state: data hash and bad-block counts
others() {
	for n in $OTHERS; do m=$(mt "$n"); dd if=/dev/${m}ro bs=131072 2>/dev/null; done | sha256sum | cut -c1-16
	for n in $OTHERS; do m=$(mt "$n"); printf '%s=%s ' "$n" "$(cat /sys/class/mtd/$m/bad_blocks)"; done
}
statehash() { dd if=/dev/$(mt p2000-state)ro bs=131072 2>/dev/null | sha256sum | cut -c1-16; }
load() {
	insmod /img/nandsim.ko id_bytes=0x01,0xf1,0x80,0x1d "$@" || { bad "nandsim load failed"; return 1; }
	[ "$(mt p2000-state)" = mtd12 ] && [ "$(mt stock-bbt)" = mtd13 ] &&
		[ $(( $(cat /sys/class/mtd/mtd12/flags) & 0x400 )) -ne 0 ] && [ $(( $(cat /sys/class/mtd/mtd11/flags) & 0x400 )) -eq 0 ] &&
		[ $(( $(cat /sys/class/mtd/mtd13/flags) & 0x400 )) -eq 0 ] &&
		ok "chip up: p2000-state = mtd12 (MTD_WRITEABLE, flags $(cat /sys/class/mtd/mtd12/flags)), Unicode mtd11 and stock-bbt mtd13 read-only ($(cat /sys/class/mtd/mtd11/flags))" ||
		bad "partitions not as ark_nand_ro registers them: $(cat /proc/mtd | tr '\n' '|')"
	# every other partition gets random data first, so that any erase or write there shows
	f=$(mt fill); b=$(mt bbtfill)
	i=0; while [ $i -lt 995 ]; do
		n=8; [ $((i + n)) -le 995 ] || n=$((995 - i))
		dd if=/img/fill.bin of=/dev/$f bs=131072 seek=$i count=$n 2>/dev/null
		i=$((i + n))
	done
	dd if=/img/fill.bin of=/dev/$b bs=131072 count=4 2>/dev/null
	H0=$(others); W0=$(wear)
}
unload() {
	stop_sync
	for p in $(grep -o " /newroot[^ ]*" /proc/mounts | sort -r) /r/state /s; do umount $p 2>/dev/null; done
	[ -e /sys/class/ubi/ubi2 ] && p2000-statefs detach 2 > /dev/null
	rmmod nandsim
}
others_same() {
	h=$(others)
	[ "$h" = "$H0" ] && ok "every other partition unchanged, no bad block in any ($h)" || bad "OTHER PARTITIONS CHANGED: before $H0, after $h"
}
newroot() {	# a root as the image gives it: no bluetooth or lockdown directory, a WirePlumber default;
	# "newroot enable": the image's opt-in (rootfs-nand STATE_FLASH=1)
	for p in $(grep -o " /newroot[^ ]*" /proc/mounts | sort -r); do umount $p 2>/dev/null; done
	mount -t tmpfs tmpfs /newroot
	mkdir -p /newroot/etc/openp2000 /newroot/var/lib /newroot/root/.local/state/wireplumber /newroot/root/.config/LIVI
	echo "p2000 root: state test" > /newroot/etc/p2000-root
	echo image-default > /newroot/root/.local/state/wireplumber/image-default
	[ "${1:-}" != enable ] || : > /newroot/etc/openp2000/state-flash.enable
}
initlib() {
	say() { echo "SAY $*"; }
	dir=
	NAND_SYS_MTD=/sys/class/mtd
	# the ARK driver's run-time switch (nandsim has none; mtd12 is writeable here as after state_write=1)
	NAND_STATE_SWITCH=/tmp/state_write; echo N > /tmp/state_write
	. /lib/p2000/nand-root.sh
}
allhash() { echo "$(others) $(statehash)"; }
tool() { p2000-statefs "$@" > /tmp/tool.out 2>&1; rc=$?; sed 's/^/  t: /' /tmp/tool.out; return $rc; }
stop_sync() {
	i=0
	while pgrep -f "p2000-state flash-sync" > /dev/null && [ $i -lt 50 ]; do pkill -f "p2000-state flash-sync"; usleep 100000; i=$((i + 1)); done
}
reboot_state() {	# what a restart does to the flash state: everything unmounted, UBI detached
	stop_sync
	for p in $(grep -o " /newroot[^ ]*" /proc/mounts | sort -r); do umount $p 2>/dev/null; done
	umount /r/state 2>/dev/null; umount /s 2>/dev/null
	p2000-statefs detach 2 > /dev/null
}
mkdir -p /r /s /mnt

# ---- fresh: first use, kept across a restart -------------------------------------------
SC=fresh
load
tool check p2000-state; rc=$?
[ $rc = 3 ] && grep -q "^state: empty mtd12 p2000-state: 25 blocks: 25 erased" /tmp/tool.out && ok "check: empty (25 blocks erased, exit 3)" || bad "check rc $rc"
initlib
newroot
A0=$(allhash)
# DEFAULT (no opt-in): nothing switched on, attached or written
state_flash_up > /tmp/up.out 2>&1; rc=$?
[ $rc != 0 ] && grep -q "in RAM only (no opt-in" /tmp/up.out && [ "$(cat /tmp/state_write)" = N ] && [ ! -e /sys/class/ubi/ubi2 ] &&
	[ "$(wear)" = "$W0" ] && [ "$(allhash)" = "$A0" ] && [ ! -e /newroot/var/lib/bluetooth ] &&
	ok "DEFAULT boot (no opt-in): write switch untouched, nothing attached, no erase, all 14 partitions byte-identical, state in RAM" || bad "default: $(cat /tmp/up.out)"
dir=/mnt; : > /mnt/p2000-state-flash.on; : > /mnt/p2000-state-flash.off
state_flash_up > /tmp/up.out 2>&1; rc=$?
[ $rc != 0 ] && grep -q "in RAM only (p2000-state-flash.off on the stick)" /tmp/up.out && [ "$(cat /tmp/state_write)" = N ] && [ ! -e /sys/class/ubi/ubi2 ] &&
	[ "$(wear)" = "$W0" ] && [ "$(allhash)" = "$A0" ] && ok "p2000-state-flash.off overrides .on: nothing switched on or written" || bad "flash.off: $(cat /tmp/up.out)"
rm -f /mnt/p2000-state-flash.off; echo switch-only > /mnt/p2000-state-flash.on
state_flash_up > /tmp/up.out 2>&1; rc=$?
[ $rc != 0 ] && grep -q "switch-only: nothing attached or formatted" /tmp/up.out && [ "$(cat /tmp/state_write)" = 1 ] && [ ! -e /sys/class/ubi/ubi2 ] &&
	[ "$(wear)" = "$W0" ] && [ "$(allhash)" = "$A0" ] && ok "'switch-only' opt-in: switch on, nothing attached or written (for blocktest)" || bad "switch-only: $(cat /tmp/up.out)"
tool check p2000-state; rc=$?
[ $rc = 3 ] && ok "check (read-only) still says empty" || bad "check rc $rc"
: > /mnt/p2000-state-flash.on; echo N > /tmp/state_write
# a stick archive from before: restored into the NEW flash state
mkdir -p /tmp/st/var/lib/bluetooth/11:22:33:44:55:66 && echo from-stick > /tmp/st/var/lib/bluetooth/11:22:33:44:55:66/info
(cd /tmp/st && tar -cf /mnt/p2000-state.tar var/lib/bluetooth)
t0=$(up_s)
state_flash_up > /tmp/up.out 2>&1; rc=$?
sed 's/^/  u: /' /tmp/up.out
[ $rc = 0 ] && [ "$state_src" = flash ] && [ "$state_new" = 1 ] && grep -q "(new)" /tmp/up.out && grep -q "3 directories bound" /tmp/up.out &&
	ok "first start: formatted, volume created, UBIFS made at mount, 3 directories bound ($(( $(up_s) - t0 )) s under TCG)" || bad "first up rc $rc"
grep -q " /r/state ubifs rw,sync" /proc/mounts && ok "mounted ubi2:p2000-state at /r/state rw,sync" || bad "mount: $(grep ubifs /proc/mounts)"
R "ok UBI: $(cat /sys/class/ubi/ubi2/total_eraseblocks) PEBs, $(cat /sys/class/ubi/ubi2/reserved_for_bad) reserved for bad, $(cat /sys/class/ubi/ubi2_0/reserved_ebs) LEBs of $(cat /sys/class/ubi/ubi2/eraseblock_size) in the volume; UBIFS $(df -k /r/state | sed -n 2p | tr -s ' ' | cut -d' ' -f2,4 | sed 's/ / KiB, free /') KiB"
[ -f /r/state/root/root/.local/state/wireplumber/image-default ] && ok "a new bound directory starts with the image's content" || bad "no seed"
[ "$(stat -c %a /r/state/root/var/lib/bluetooth)" = 700 ] && ok "var/lib/bluetooth created 0700 (absent in the image)" || bad "mode $(stat -c %a /r/state/root/var/lib/bluetooth)"
state_restore > /tmp/rs.out 2>&1
grep -q "p2000-state.tar restored" /tmp/rs.out && [ "$(cat /r/state/root/var/lib/bluetooth/11:22:33:44:55:66/info)" = from-stick ] &&
	ok "a stick's p2000-state.tar is restored into a NEW flash state (lands in flash through the binds)" || bad "migration: $(cat /tmp/rs.out)"
# what the services write
B=/newroot/var/lib/bluetooth/00:1A:7D:DA:71:13/AA:BB:CC:DD:EE:FF
mkdir -p $B && printf '[LinkKey]\nKey=00112233445566778899AABBCCDDEEFF\nType=4\n' > $B/info.tmp && mv $B/info.tmp $B/info
echo '{"restore":1}' > /newroot/root/.local/state/wireplumber/restore-stream
mkdir -p /newroot/var/lib/lockdown && echo pair > /newroot/var/lib/lockdown/00008030-001A.plist
echo '[{"btMac":"AA:BB:CC:DD:EE:FF","name":"iPhone"}]' > /newroot/root/.config/LIVI/devices.json
# LIVI's CarPlay accessory identity, pairings and accessory id (fake values; written 0600 by rename, as livi-cp does)
mkdir -p /newroot/root/.config/LIVI/cp
(umask 077; echo '{"priv":"FAKEPRIV-STATETEST-0001","pub":"00","pi":"fake-pi"}' > /newroot/root/.config/LIVI/cp/identity.json.tmp) && mv /newroot/root/.config/LIVI/cp/identity.json.tmp /newroot/root/.config/LIVI/cp/identity.json
(umask 077; echo '{"phone":"0011"}' > /newroot/root/.config/LIVI/cp/pairings.json)
(umask 077; echo '02:11:22:33:44:55' > /newroot/root/.config/LIVI/cp/accessory-id)
mkdir -p /newroot/var/lib/openp2000 && printf '0x83=2\n0x8A=1\n0x84=3\n0x87=0\n0x93=1\n0x94=0\n' > /newroot/var/lib/openp2000/car-settings.conf
echo '{"wifiPassword":"FAKEPASS-STATETEST-7f3a"}' > /newroot/root/.config/LIVI/config.json
mkdir -p /newroot/root/.local/share/LIVI && cp /newroot/root/.config/LIVI/config.json /newroot/root/.local/share/LIVI/config.json
NEWROOT=/newroot p2000-state flash-sync-once && cmp -s /newroot/root/.config/LIVI/devices.json /r/state/root/root/.config/LIVI/devices.json &&
	ok "flash-sync: LIVI's devices.json copied to the flash state" || bad "flash-sync"
cmp -s /newroot/var/lib/openp2000/car-settings.conf /r/state/root/var/lib/openp2000/car-settings.conf &&
	ok "flash-sync: the MCU car settings (car-settings.conf) copied to the flash state" || bad "flash-sync car-settings"
for f in identity.json pairings.json accessory-id; do cmp -s /newroot/root/.config/LIVI/cp/$f /r/state/root/root/.config/LIVI/cp/$f || bad "flash-sync cp/$f"; done
[ "$(stat -c %a /r/state/root/root/.config/LIVI/cp)" = 700 ] && [ "$(stat -c %a /r/state/root/root/.config/LIVI/cp/identity.json)" = 600 ] &&
	ok "flash-sync: LIVI's CarPlay identity, pairings and accessory id copied (directory 0700, identity 0600)" || bad "flash-sync cp modes $(stat -c %a /r/state/root/root/.config/LIVI/cp)"
[ -z "$(find /r/state -name config.json)" ] && ! grep -rq FAKEPASS /r/state && ok "LIVI's config.json and its backup (AP passphrase) are not in the flash state" || bad "CONFIG.JSON IN FLASH"
NEWROOT=/newroot p2000-state show > /tmp/show.out 2>&1; sed 's/^/  s: /' /tmp/show.out
mkdir -p /newroot/var/lib/bluetooth/00:1A:7D:DA:71:13/cache
echo bonded > /newroot/var/lib/bluetooth/00:1A:7D:DA:71:13/cache/AA:BB:CC:DD:EE:FF
echo seen-once > /newroot/var/lib/bluetooth/00:1A:7D:DA:71:13/cache/12:34:56:78:9A:BC
reboot_state
grep -q FAKEPASS-STATETEST /dev/mtd12ro && bad "THE PASSPHRASE IS IN THE NAND" || ok "the fake passphrase appears nowhere in the raw p2000-state partition"
tool check p2000-state; rc=$?
[ $rc = 0 ] && grep -q "volumes \[p2000-state\]" /tmp/tool.out && ok "after the restart: check says ours (layout volume with p2000-state only)" || bad "check rc $rc"
rm -f /mnt/p2000-state-flash.on; dir=; echo N > /tmp/state_write
A1=$(allhash); W1=$(wear); newroot
state_flash_up > /tmp/up.out 2>&1; rc=$?
[ $rc != 0 ] && grep -q "no opt-in" /tmp/up.out && [ ! -e /sys/class/ubi/ubi2 ] && [ "$(allhash)" = "$A1" ] && [ "$(wear)" = "$W1" ] &&
	ok "a restart without opt-in after use: nothing attached or written, the saved state untouched" || bad "restart no opt-in: $(cat /tmp/up.out)"
newroot enable
state_flash_up > /tmp/up.out 2>&1; rc=$?
grep -q "opt-in: /etc/openp2000/state-flash.enable in the root" /tmp/up.out && ok "the root image's opt-in (STATE_FLASH=1) switches it on" || bad "root opt-in"
sed 's/^/  u: /' /tmp/up.out
[ $rc = 0 ] && [ -z "$state_new" ] && grep -q "(kept)" /tmp/up.out && grep -q "5 files copied in" /tmp/up.out && ok "second start: kept, bound, devices.json, car-settings.conf and the CarPlay identity, pairings, accessory id copied in" || bad "second up rc $rc"
grep -q Key=00112233 $B/info && [ -f /newroot/var/lib/lockdown/00008030-001A.plist ] && [ -f /newroot/root/.local/state/wireplumber/restore-stream ] &&
	cmp -s /newroot/root/.config/LIVI/devices.json /r/state/root/root/.config/LIVI/devices.json && [ ! -e /newroot/root/.config/LIVI/config.json ] &&
	[ "$(cat /newroot/var/lib/openp2000/car-settings.conf)" = "$(cat /r/state/root/var/lib/openp2000/car-settings.conf)" ] &&
	cmp -s /newroot/root/.config/LIVI/cp/identity.json /r/state/root/root/.config/LIVI/cp/identity.json &&
	cmp -s /newroot/root/.config/LIVI/cp/pairings.json /r/state/root/root/.config/LIVI/cp/pairings.json &&
	[ "$(stat -c %a /newroot/root/.config/LIVI/cp/identity.json)" = 600 ] && [ "$(stat -c %a /newroot/root/.config/LIVI/cp)" = 700 ] &&
	ok "after the restart: Bluetooth bond, lockdown pair record, WirePlumber state, LIVI's phones back; no config.json" || bad "state lost after restart"
[ -f /newroot/var/lib/bluetooth/00:1A:7D:DA:71:13/cache/AA:BB:CC:DD:EE:FF ] && [ ! -e /newroot/var/lib/bluetooth/00:1A:7D:DA:71:13/cache/12:34:56:78:9A:BC ] &&
	ok "BlueZ cache: the bonded phone's entry kept, a device only seen dropped at the start (bounded growth)" || bad "cache prune"
dir=/mnt; state_restore > /tmp/rs.out 2>&1
grep -q "not restored (the flash state is in use" /tmp/rs.out && ok "the stick's p2000-state.tar is NOT restored over a flash state in use" || bad "restore over flash: $(cat /tmp/rs.out)"
rm -f /newroot/root/.config/LIVI/devices.json; NEWROOT=/newroot P2000_STATE_SEEN=root/.config/LIVI/devices.json p2000-state flash-sync-once
[ ! -e /r/state/root/root/.config/LIVI/devices.json ] && ok "flash-sync: a file removed in the root is removed in the flash state" || bad "removal not synced"
rm -f /mnt/p2000-state.tar; dir=
reboot_state
tool wipe p2000-state; rc=$?
[ $rc = 0 ] && grep -q "^state: empty" /tmp/tool.out && grep -q "wiped 25 blocks" /tmp/tool.out && ok "wipe (not attached, ours): all 25 blocks erased, empty again" || bad "wipe rc $rc"
others_same
unload

# ---- foreign data: refused, nothing written ------------------------------------------------
SC=foreign
load
dd if=/img/foreign.page of=/dev/$(mt inject) bs=2048 seek=$((7 * 64 + 5)) count=1 2>/dev/null
h1=$(statehash); w1=$(wear)
tool check p2000-state; rc=$?
[ $rc = 5 ] && grep -q "1 other" /tmp/tool.out && ok "check: foreign (one block with other data)" || bad "check rc $rc"
tool up p2000-state 2 p2000-state; rc=$?
[ $rc = 5 ] && grep -q "refused" /tmp/tool.out && [ ! -e /sys/class/ubi/ubi2 ] && [ "$(statehash)" = "$h1" ] && [ "$(wear)" = "$w1" ] &&
	ok "up: refused, no UBI attach, partition byte for byte the same, no erase" || bad "up rc $rc"
initlib; newroot enable
state_flash_up > /tmp/up.out 2>&1; rc=$?
[ $rc != 0 ] && grep -q "in RAM only (flash state not attached, exit 5)" /tmp/up.out && [ ! -e /newroot/var/lib/bluetooth ] &&
	ok "init: state stays in RAM, the start goes on" || bad "init on foreign: $(cat /tmp/up.out)"
others_same
unload

SC=otherubi
load
dd if=/img/other.ubi of=/dev/$(mt inject) bs=2048 2>/dev/null
h1=$(statehash); w1=$(wear)
tool check p2000-state; rc=$?
[ $rc = 5 ] && grep -q "volumes \[rootfs\]" /tmp/tool.out && ok "check: foreign (a UBI image with volume rootfs)" || bad "check rc $rc"
tool up p2000-state 2 p2000-state; rc=$?
[ $rc = 5 ] && [ ! -e /sys/class/ubi/ubi2 ] && [ "$(statehash)" = "$h1" ] && [ "$(wear)" = "$w1" ] &&
	ok "up: refused, nothing attached, written or erased" || bad "up rc $rc"
tool wipe p2000-state; rc=$?
[ $rc = 5 ] && [ "$(statehash)" = "$h1" ] && [ "$(wear)" = "$w1" ] && ok "wipe refused on another UBI image, nothing erased" || bad "wipe rc $rc"
others_same
unload

# ---- interrupted first format: an erase-counter header alone ------------------------------
SC=blank
load
dd if=/img/ec-only.page of=/dev/$(mt inject) bs=2048 seek=$((3 * 64)) count=1 2>/dev/null
tool check p2000-state; rc=$?
[ $rc = 4 ] && grep -q "24 erased, 0 UBI, 1 UBI header only" /tmp/tool.out && ok "check: blank-ubi (24 erased, 1 with an EC header only)" || bad "check rc $rc"
tool up p2000-state 2 p2000-state; rc=$?
[ $rc = 0 ] && grep -q "state: empty" /tmp/tool.out && grep -q "(new)" /tmp/tool.out && ok "up: the header-only block erased, empty again, formatted, volume created" || bad "up rc $rc"
mount -t ubifs -o sync ubi2:p2000-state /s && echo x > /s/x && umount /s && ok "UBIFS created and writable" || bad "ubifs"
others_same
unload

# ---- a cut between the first format and the volume -----------------------------------------
SC=novol
load
P2000_STATEFS_NOMKVOL=1 tool up p2000-state 2 p2000-state; p2000-statefs detach 2 > /dev/null
tool check p2000-state; rc=$?
[ $rc = 6 ] && ok "check: ours-novol (layout volume, no volume)" || bad "check rc $rc"
tool up p2000-state 2 p2000-state; rc=$?
[ $rc = 0 ] && grep -q "(new)" /tmp/tool.out && ok "up: volume created on the existing UBI" || bad "up rc $rc"
others_same
unload

# ---- power cuts --------------------------------------------------------------------------------
# writer: BlueZ-like (small file to a temporary name, renamed), new directories now and then;
# every rename that returned is recorded in RAM (/tmp/committed), the one in flight in /tmp/inflight.
writer() {	# writer SECONDS
	end=$(( $(up_s) + $1 ))
	while [ "$(up_s)" -lt "$end" ]; do
		k=$((I % 24)); d=dev$((I % 5)); f=/s/bt/$d/f$k
		echo "$d/f$k $I" > /tmp/inflight
		mkdir -p /s/bt/$d 2>/dev/null || return 1
		yes "$I" 2>/dev/null | head -c 1800 > $f.tmp 2>/dev/null || return 1
		mv -f $f.tmp $f 2>/dev/null || return 1
		echo "$d/f$k $I" >> /tmp/committed
		I=$((I + 1))
	done
	return 0
}
verify_files() {	# every committed file holds its last committed value or the one in flight, whole
	badn=0; n=0
	for key in $(cut -d' ' -f1 /tmp/committed | sort -u); do
		n=$((n + 1))
		v=$(grep "^$key " /tmp/committed | tail -n 1 | cut -d' ' -f2)
		fl=$(sed -n "s#^$key ##p" /tmp/inflight)
		got=$(head -n 1 /s/bt/$key 2>/dev/null)
		if [ "$got" = "$v" ] || { [ -n "$fl" ] && [ "$got" = "$fl" ]; }; then
			[ "$(yes "$got" | head -c 1800 | sha256sum)" = "$(sha256sum < /s/bt/$key)" ] || badn=$((badn + 1))
		else
			badn=$((badn + 1)); echo "  v: $key: got '$got', committed $v, in flight '$fl'"
		fi
	done
	find /s -type f -exec cat {} + > /dev/null 2>&1 || badn=$((badn + 1))
	[ $badn = 0 ]
}
cuts() {	# cuts KIND: CYCLES cut cycles
	kind=$1; cut_seen=0; I=0; : > /tmp/committed; : > /tmp/inflight
	tool up p2000-state 2 p2000-state > /dev/null; mount -t ubifs -o sync ubi2:p2000-state /s
	c=1
	while [ $c -le $CYCLES ]; do
		dmesg -c > /dev/null
		if [ $kind = ubifs ]; then
			echo 1 > /sys/kernel/debug/ubifs/ubi2_0/tst_recovery
		else
			echo 5 > /sys/kernel/debug/ubi/ubi2/tst_emulate_power_cut_min
			echo 60 > /sys/kernel/debug/ubi/ubi2/tst_emulate_power_cut_max
			echo 3 > /sys/kernel/debug/ubi/ubi2/tst_emulate_power_cut
		fi
		writer 100; w=$?
		pc=$(dmesg | grep -c -E "Power cut emulated|emulating a power cut")
		[ $pc -gt 0 ] && cut_seen=$((cut_seen + 1))
		umount /s 2>/dev/null; p2000-statefs detach 2 > /dev/null
		dmesg -c > /tmp/cut-$kind-$c.log
		tool check p2000-state > /dev/null; rc=$?
		tool up p2000-state 2 p2000-state > /dev/null; urc=$?
		for x in chk_general chk_index chk_fs; do echo 1 > /sys/kernel/debug/ubifs/$x 2>/dev/null; done
		if [ $rc = 0 ] && [ $urc = 0 ] && mount -t ubifs -o sync ubi2:p2000-state /s; then
			sync
			if verify_files; then
				errs=$(dmesg | grep -c -E "UBIFS error|UBI error")
				[ "$errs" = 0 ] && ok "cycle $c: $([ $pc -gt 0 ] && echo "power cut ($(grep -o -m1 -E 'failing in [a-zA-Z ]+LEB [0-9]+|power cut when writing [A-Z]+ header' /tmp/cut-$kind-$c.log))" || echo "no cut within 100 s") after $I writes; re-attached, mounted ($(dmesg | grep -q 'recovery needed' && echo 'UBIFS recovery ran' || echo 'no recovery needed')), self-checks clean, $(cut -d' ' -f1 /tmp/committed | sort -u | wc -l) files hold a value written whole" ||
					bad "cycle $c: $errs UBI/UBIFS errors after the remount: $(dmesg | grep -E 'UBIFS error|UBI error' | head -n 3 | tr '\n' '|')"
			else
				bad "cycle $c: FILES WRONG after the cut"
			fi
		else
			bad "cycle $c: check rc $rc, up rc $urc or mount failed: $(dmesg | tail -n 5 | tr '\n' '|')"
		fi
		for x in chk_general chk_index chk_fs; do echo 0 > /sys/kernel/debug/ubifs/$x 2>/dev/null; done
		c=$((c + 1))
	done
	[ $cut_seen -gt 0 ] && ok "$cut_seen of $CYCLES cycles had an emulated power cut" || bad "no emulated power cut in $CYCLES cycles"
}
SC=cut-ubifs
load
cuts ubifs
others_same
unload
SC=cut-ubi
load
cuts ubi
others_same
unload

# ---- bad blocks inside p2000-state -------------------------------------------------------------
# block 997 (state PEB 2) bad from the factory, block 1000 (PEB 5) fails its erase after 2 erases
SC=badblock
load badblocks=997 weakblocks=1000:2
tool check p2000-state; rc=$?
[ $rc = 3 ] && grep -q "24 erased.*1 bad" /tmp/tool.out && ok "check: empty, 1 bad block skipped" || bad "check rc $rc"
tool up p2000-state 2 p2000-state; rc=$?
[ $rc = 0 ] && ok "up with a bad block: $(sed -n 's/^state: up //p' /tmp/tool.out)" || bad "up rc $rc"
mount -t ubifs -o sync ubi2:p2000-state /s
I=0; : > /tmp/committed; : > /tmp/inflight
# churn: big files written and removed so that every PEB is erased several times
r=0
while [ $r -lt 14 ]; do
	dd if=/img/fill.bin of=/s/big bs=65536 count=16 2>/dev/null; sync; rm -f /s/big; sync
	writer 2 > /dev/null
	r=$((r + 1))
done
dmesg | grep -i -E "mark.*bad|bad PEB|torture" | sed 's/^/  k: /' | head -n 8
bp=$(cat /sys/class/ubi/ubi2/bad_peb_count); mb=$(cat /sys/class/mtd/mtd12/bad_blocks)
[ "$bp" = 2 ] && [ "$mb" = 2 ] && ok "the failing block was marked bad by UBI: 2 bad PEBs in p2000-state (mtd12 bad_blocks $mb)" ||
	bad "bad PEBs $bp, mtd12 bad_blocks $mb"
umount /s; p2000-statefs detach 2 > /dev/null
tool up p2000-state 2 p2000-state > /dev/null && mount -t ubifs -o sync ubi2:p2000-state /s && verify_files &&
	ok "after re-attach: files intact" || bad "files after bad block"
others_same
unload
SC=all
R "done"
