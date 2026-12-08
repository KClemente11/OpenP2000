# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# addon-guest.sh - runs INSIDE the QEMU guest of ota/addon-nandsim-test.sh (sourced by
# its /init, BusyBox ash). Prints "RESULT <scenario> ok|FAIL ...". Never part of any
# image for the unit.
CUTS=6
for a in $(cat /proc/cmdline); do case $a in p2000cuts=*) CUTS=${a#p2000cuts=} ;; esac; done
export P2000_OTA_VID=2048 P2000_STATEFS_VID=2048	# nandsim allows sub-page writes; the ARK driver gives 2048 itself
SC=setup
R() { echo "RESULT $SC $*"; }
ok() { R "ok $*"; }
bad() { R "FAIL $*"; }
mt() { sed -n "s/^\(mtd[0-9]*\): .*\"$1\"$/\1/p" /proc/mtd; }
# nandsim's erase counter (its debugfs file needs the registered master MTD, mtd0 here)
WEARF=$(find /sys/kernel/debug -name nandsim_wear_report 2>/dev/null | head -n 1)
wear() { sed -n 's/^Total numbers of erases: *//p' "$WEARF" 2>/dev/null; }
# the master MTD (MTD_PARTITIONED_MASTER, for the wear report) is mtd0: the unit's mtdN is mtd(N+1) here
OFF=1
um() { echo "mtd$(($1 + OFF))"; }
PARTS="S-Loader U-boot U-boot_back U-boot-Env arkdata kernel rootfs userdata bootlogo bootanimation reversingtrack Unicode p2000-state stock-bbt p2000-addon"
ph() { dd if=/dev/$(mt "$1")ro bs=131072 2>/dev/null | sha256sum | cut -c1-12; }
# name=hash of every partition of the unit's table, and the bad-block counts
allh() { for n in $PARTS; do printf '%s=%s ' "$n" "$(ph "$n")"; done; }
bads() { for n in $PARTS; do printf '%s' "$(cat /sys/class/mtd/$(mt "$n")/bad_blocks)"; done; }
# the same, without p2000-addon (and without p2000-state where the scenario writes it)
others() { for n in $PARTS; do case " $* " in *" $n "*) continue ;; esac; printf '%s=%s ' "$n" "$(ph "$n")"; done; }
# the tool's view of the root (key, version, module tree): a copy, as /r/ro is unmounted between boots
ota() { p2000-ota --root /tmp/rootcopy "$@" > /tmp/ota.out 2>&1; rc=$?; sed 's/^/  t: /' /tmp/ota.out; return $rc; }
# install/clear as with addon_write=1: through the writable alias of the same range (the
# boot's read-only attachment of mtd14 is released first, as the tool does on the unit)
ota_rw() { p2000-ota detach > /dev/null 2>&1; P2000_OTA_MTD=addon-rw p2000-ota --root /tmp/rootcopy "$@" > /tmp/ota.out 2>&1; rc=$?; sed 's/^/  t: /' /tmp/ota.out; return $rc; }
# the boot's tool: install (from the stick) through the alias, everything else as on the unit
cat > /tmp/ota-wrap <<'EOF'
#!/bin/sh
case " $* " in *" install "*|*" clear "*) /bin/p2000-ota detach > /dev/null 2>&1; export P2000_OTA_MTD=addon-rw ;; esac
exec /bin/p2000-ota "$@"
EOF
chmod 755 /tmp/ota-wrap
ADDON_TOOL=/tmp/ota-wrap
has() { grep -q -- "$1" /tmp/boot.out; }
say() { echo "SAY $*"; }
mirror() { :; }

unmount_all() {
	for p in $(grep -o " /newroot[^ ]*" /proc/mounts | sort -r) /r/addon /r/addon-peek /r/state /r/ro /r/rw; do umount $p 2>/dev/null; done
}
# a restart as far as UBI is concerned: nothing mounted, UBI unloaded and loaded again
# with the command line's ubi.mtd=rootfs ubi.block=0,rootfs
reboot_ubi() {
	unmount_all
	rmmod ubifs 2>/dev/null; rmmod ubi 2>/dev/null
	[ ! -e /sys/class/ubi/ubi0 ] || { bad "ubi still loaded"; return 1; }
	insmod /img/ubi.ko mtd=rootfs,2048 block=0,rootfs && insmod /img/ubifs.ko || { bad "ubi/ubifs load failed"; return 1; }
}
# the boot: nand_root_up of nand-root.sh with the hook (addon-root.sh)
boot() {
	reboot_ubi || return 1
	echo "console=ttyAMA0 ubi.mtd=rootfs ubi.block=0,rootfs" > /tmp/cmdline
	NAND_CMDLINE=/tmp/cmdline NAND_SRC=/tmp/root.src
	. /lib/p2000/nand-root.sh
	ADDON_SWITCH=/tmp/addon_write ADDON_STATUS=/tmp/autostart.status ADDON_STATE_WAIT_S=${WAIT_S:-0} ADDON_RUNNING_S=1 ADDON_WATCH_MAX_S=20
	nand_root_up > /tmp/boot.out 2>&1
	brc=$?
	sed 's/^/  b: /' /tmp/boot.out
	return $brc
}
ui() { cat /newroot/opt/openp2000/openp2000-ui 2>/dev/null; }
plain_root() {	# what a boot without the addon shows
	[ "$(ui)" = "root ui" ] && [ "$(cat /newroot/usr/share/openp2000/theme)" = "root theme" ] &&
		[ ! -e /newroot/opt/openp2000/new-file ] && ! grep -q " /r/addon " /proc/mounts && [ ! -e /dev/ubiblock3_0 ]
}
addon_root() {	# what a boot with addon version $1 shows
	[ "$(ui)" = "addon ui $1" ] && [ "$(cat /newroot/opt/openp2000/new-file)" = "new in addon $1" ] &&
		[ "$(cat /newroot/opt/openp2000/only-root)" = "only in the root" ] &&
		[ "$(sha512sum /newroot/opt/openp2000/blob | cut -c1-128)" = "$(cat /img/blob-$1.sha)" ] &&
		[ "$(cat /sys/class/ubi/ubi3/ro_mode)" = 1 ] && grep -q "^overlay /newroot overlay .*lowerdir=/r/addon:/r/ro" /proc/mounts
}
mkdir -p /r /mnt
echo N > /tmp/addon_write
dir=
MODE=main
for a in $(cat /proc/cmdline); do case $a in p2000mode=*) MODE=${a#p2000mode=} ;; esac; done
if [ "$MODE" = nokey ]; then
	# a root WITHOUT the OTA key and a valid addon from another boot cannot exist on one chip
	# here; this boot shows that without the key nothing is even attached or read
	SC=nokey
	dd if=/img/root-nokey.ubi of=/dev/$(mt rootfill) bs=131072 2>/dev/null
	HN=$(allh); WN=$(wear)
	boot && has "addon: not used (no OTA public key in the root" && plain_root && [ ! -e /sys/class/ubi/ubi3 ] && [ "$(allh)" = "$HN" ] && [ "$(wear)" = "$WN" ] &&
		ok "root without ota-pubkey: addon not even attached, nothing written" || bad "nokey: $(grep addon: /tmp/boot.out | tail -1)"
	SC=all; R "done"; return 0 2>/dev/null || exit 0
fi

# ---- setup: the chip as after a U-Boot install-root ---------------------------------
[ "$(mt rootfs)" = $(um 6) ] && [ "$(mt p2000-state)" = $(um 12) ] && [ "$(mt stock-bbt)" = $(um 13) ] && [ "$(mt p2000-addon)" = $(um 14) ] &&
	[ "$(cat /sys/class/mtd/$(um 6)/size)" = $((688 * 131072)) ] && [ "$(cat /sys/class/mtd/$(um 14)/size)" = $((160 * 131072)) ] &&
	[ "$(cat /sys/class/mtd/$(um 14)/offset)" = $((0x5ba0000)) ] && [ "$(cat /sys/class/mtd/$(um 7)/offset)" = $((0x6fa0000)) ] &&
	ok "table: rootfs = unit mtd6 (688 blocks), p2000-state mtd12, stock-bbt mtd13, p2000-addon = mtd14 (160 blocks at 0x5ba0000, ending at userdata); numbers +1 here for the master" ||
	bad "table: $(tr '\n' '|' < /proc/mtd)"
ro=1; for n in $PARTS; do [ $(( $(cat /sys/class/mtd/$(mt "$n")/flags) & 0x400 )) -eq 0 ] || ro=; done
[ -n "$ro" ] && ok "every partition of the table is read-only (MTD_WRITEABLE clear), p2000-addon and p2000-state included" || bad "a partition is writeable"
# writable test aliases: the addon and the state as after their switches, and fillers
P2000_FILL() { dd if=/img/fill.bin of=/dev/$1 bs=131072 seek=$2 count=$3 2>/dev/null; }
i=0; while [ $i -lt 45 ]; do P2000_FILL $(mt fill) $i 8; i=$((i + 8)); done
i=0; while [ $i -lt 102 ]; do P2000_FILL $(mt fill2) $i 8; i=$((i + 8)); done
P2000_FILL $(mt bbtfill) 0 4
dd if=/img/root.ubi of=/dev/$(mt rootfill) bs=131072 2>/dev/null
ok "planted: random data in mtd0-mtd5, mtd7-mtd11, mtd13; root.ubi ($(($(wc -c < /img/root.ubi) / 131072)) PEBs) in mtd6; p2000-state and p2000-addon erased"
# the writable aliases are created by insmod-free means: the cmdline gives them, see the host script
ADDONRW=$(mt addon-rw); STATERW=$(mt state-rw)
[ -n "$ADDONRW" ] && [ -n "$STATERW" ] && ok "writable aliases: addon-rw $ADDONRW, state-rw $STATERW (test only)" || bad "aliases missing"

# ---- default: no addon installed; the boot writes nothing ------------------------------
SC=default
[ -n "$(wear)" ] && ok "nandsim erase counter readable ($WEARF: $(wear))" || bad "no nandsim wear report"
H0=$(allh); W0=$(wear); B0=$(bads); HOA=$(others p2000-addon); HOAS=$(others p2000-addon p2000-state); HA0=$(ph p2000-addon)
boot && has "addon: not used (exit 3: p2000-addon is empty)" && plain_root &&
	ok "boot: NAND root up, addon not used (p2000-addon empty), plain root at /newroot" || bad "boot (rc $brc)"
[ "$(allh)" = "$H0" ] && [ "$(wear)" = "$W0" ] && [ "$(bads)" = "$B0" ] &&
	ok "the boot wrote nothing: all 15 partitions byte-identical, nandsim erase count unchanged ($W0), no bad block" || bad "BOOT CHANGED THE CHIP"
rm -rf /tmp/rootcopy; mkdir -p /tmp/rootcopy/etc /tmp/rootcopy/usr/lib
cp -a /r/ro/etc/openp2000 /tmp/rootcopy/etc/ && cp -a /r/ro/usr/lib/p2000-kmod /tmp/rootcopy/usr/lib/ &&
	ok "the tool's root view: key, version and module tree copied from the mounted root" || bad "root copy"
dd if=/dev/zero of=/dev/$(mt rootfs) bs=2048 count=1 2>/dev/null && bad "WRITE TO rootfs ACCEPTED" || ok "write to rootfs (mtd6, the split root) refused"
dd if=/dev/zero of=/dev/$(mt p2000-addon) bs=2048 count=1 2>/dev/null && bad "WRITE TO p2000-addon ACCEPTED (switch off)" || ok "write to p2000-addon (mtd14) refused while its switch is off (read-only MTD)"
dd if=/dev/zero of=/dev/$(mt p2000-state) bs=2048 count=1 2>/dev/null && bad "WRITE TO p2000-state ACCEPTED" || ok "write to p2000-state (mtd12) refused (read-only MTD)"
dd if=/dev/zero of=/dev/$(mt userdata) bs=2048 count=1 2>/dev/null && bad "WRITE TO userdata ACCEPTED" || ok "write to userdata (mtd7) refused"

# ---- verify: read-only, refusals -----------------------------------------------------------
SC=verify
ota verify /img/addon-101.pkg && grep -q "package ok: version 101" /tmp/ota.out && ok "verify: good package" || bad "verify good rc $rc"
ota verify /img/addon-badsig.pkg; [ $rc = 4 ] && grep -q "bad signature" /tmp/ota.out && ok "verify: other key refused" || bad "badsig rc $rc"
ota verify /img/addon-wrongkernel.pkg; [ $rc = 4 ] && grep -q "built for kernel" /tmp/ota.out && ok "verify: wrong kernel id refused" || bad "wrongkernel rc $rc"
[ "$(allh)" = "$H0" ] && ok "verify wrote nothing" || bad "VERIFY CHANGED THE CHIP"

# ---- install: only p2000-addon changes ---------------------------------------------------------
SC=install
unmount_all
ota install /img/addon-101.pkg; [ $rc = 4 ] && grep -q "switched off" /tmp/ota.out && ok "install without the switch: refused (p2000-addon not writeable), exit 4" || bad "install without switch rc $rc"
[ "$(allh)" = "$H0" ] && ok "... nothing written" || bad "REFUSED INSTALL CHANGED THE CHIP"
ota_rw install --switch /img/addon-101.pkg && grep -q "read back: payload SHA-512, manifest and signature equal" /tmp/ota.out &&
	grep -q "created the static volume p2000-addon: 154 LEBs" /tmp/ota.out && ok "install 101 (switch on): UBI formatted, static volume of 154 LEBs, written, read back equal" || bad "install rc $rc"
[ "$(others p2000-addon)" = "$HOA" ] && [ "$(ph p2000-addon)" != "$HA0" ] &&
	ok "only p2000-addon changed; mtd0-mtd13 byte-identical (rootfs, p2000-state included)" || bad "OTHER PARTITIONS CHANGED"
[ "$(bads)" = "$B0" ] && ok "no bad block anywhere" || bad "bad blocks $(bads)"
[ ! -e /sys/class/ubi/ubi3 ] && ok "install detached ubi3 afterwards" || bad "ubi3 still attached"
ota status; grep -q "installed: none usable\|contents: ours" /tmp/ota.out && ok "status: $(grep contents /tmp/ota.out | sed 's/ota: //')" || bad "status rc $rc"

# ---- reboot: the overlay is visible; the boot writes nothing ----------------------------------------
SC=overlay
H1=$(allh); W1=$(wear)
boot && has "addon: version 101 in use" && addon_root 101 && ok "boot: addon 101 in use, its files over the root's (openp2000-ui, new-file, 3 MB blob SHA-512), root-only file still there, ubi3 read-only" || bad "boot with addon (rc $brc): ui '$(ui)'"
echo changed > /newroot/opt/openp2000/openp2000-ui && [ "$(ui)" = changed ] && [ -f /r/rw/upper/opt/openp2000/openp2000-ui ] && ok "the RAM upper layer still takes writes" || bad "upper layer"
[ "$(allh)" = "$H1" ] && [ "$(wear)" = "$W1" ] && ok "the boot with the addon wrote nothing (all 15 partitions identical, no erase)" || bad "BOOT CHANGED THE CHIP"
has "no failure counter (no flash state" && ok "without a flash state: no failure counter (logged)" || bad "counter message missing"
# busy: install while the addon is mounted
ota install --switch /img/addon-102.pkg; [ $rc = 6 ] && ok "install while the addon is mounted: busy (exit 6), nothing written" || bad "busy rc $rc"
[ "$(allh)" = "$H1" ] && ok "... chip unchanged" || bad "BUSY INSTALL CHANGED THE CHIP"
ota check; [ $rc = 0 ] && ok "check of the attached addon: ok" || bad "check rc $rc"

# ---- same package again, downgrade -----------------------------------------------------------------
SC=again
unmount_all
ota_rw install --switch /img/addon-101.pkg && grep -q "already installed" /tmp/ota.out && [ "$(allh)" = "$H1" ] && [ "$(wear)" = "$W1" ] &&
	ok "the same package again: nothing written (chip and erase count unchanged)" || bad "same again rc $rc"
ota_rw install --switch /img/addon-100.pkg; [ $rc = 4 ] && grep -q "not newer than the installed 101" /tmp/ota.out && [ "$(allh)" = "$H1" ] &&
	ok "version 100 over 101: refused, nothing written" || bad "downgrade rc $rc"

# ---- a stick installs at boot (opt-in), then the overlay shows it -------------------------------------
SC=stick
mkdir -p /tmp/stick; cp /img/addon-102.pkg /tmp/stick/p2000-addon.pkg
dir=/tmp/stick; ADDON_STICK=/tmp/stick
boot && ! has "installing p2000-addon.pkg" && has "addon: version 101 in use" && addon_root 101 &&
	ok "stick with p2000-addon.pkg but WITHOUT p2000-addon-flash.on: nothing installed, 101 still in use" || bad "installed without opt-in?"
: > /tmp/stick/p2000-addon-flash.on
boot && has "installing p2000-addon.pkg from the stick" && has "install from the stick: exit 0" && has "addon: version 102 in use" && addon_root 102 &&
	ok "stick install at boot (opt-in p2000-addon-flash.on): 102 verified, written, then in use in the same boot" || bad "stick install: ui '$(ui)'"
H2=$(allh); W2=$(wear)
boot && has "already installed" && addon_root 102 && [ "$(allh)" = "$H2" ] && [ "$(wear)" = "$W2" ] &&
	ok "the next boot with the same stick: already installed, nothing written" || bad "stick again"
: > /tmp/stick/p2000-addon.off
boot && has "addon: not used (p2000-addon.off on the stick)" && plain_root && [ "$(allh)" = "$H2" ] && ok "p2000-addon.off on the stick: plain root, nothing installed or attached" || bad "off file"
rm -f /tmp/stick/p2000-addon.off /tmp/stick/p2000-addon-flash.on /tmp/stick/p2000-addon.pkg; dir=; ADDON_STICK=/mnt

# ---- interrupted install (the update stopped half way): plain root ----------------------------------
SC=cut
unmount_all
P2000_OTA_CUT=1500000 ota_rw install --switch /img/addon-103.pkg; [ $rc = 7 ] && ok "install of 103 stopped after 1.5 MB (exit 7)" || bad "cut rc $rc"
boot && has "update incomplete" && plain_root && ok "boot after the interrupted install: 'update incomplete', plain root" || bad "boot after cut: $(grep addon: /tmp/boot.out | tail -1)"
unmount_all
ota_rw install --switch /img/addon-103.pkg && boot && addon_root 103 && ok "a complete install of 103 afterwards: in use" || bad "reinstall after cut"

# ---- UBI-emulated power cuts during the install ------------------------------------------------------
SC=powercut
k=0; good=0
while [ $k -lt "$CUTS" ]; do
	k=$((k + 1))
	unmount_all
	ver=104; [ $((k % 2)) = 0 ] && ver=105
	mn=$((k * 3)); mx=$((k * 3 + 3))	# EC/VID header writes; a volume update is about 25-30 of them
	P2000_OTA_POWERCUT="$mn $mx" ota_rw install --switch /img/addon-$ver.pkg; irc=$rc
	boot
	if [ $irc = 0 ]; then
		addon_root $ver && good=$((good + 1)) && R "ok cycle $k: the cut came after the update (exit 0): $ver in use"
	elif has "update incomplete" && plain_root; then
		good=$((good + 1)); R "ok cycle $k: cut after $mn..$mx writes (exit $irc): update incomplete -> plain root"
	elif has "version .* in use" && addon_root "$(sed -n 's/.*addon: version \([0-9]*\) in use.*/\1/p' /tmp/boot.out)"; then
		good=$((good + 1)); R "ok cycle $k: cut before the update started (exit $irc): the previous addon still whole and in use"
	elif has "is empty\|has no volume\|volume p2000-addon is empty" && plain_root; then
		good=$((good + 1)); R "ok cycle $k: cut during the format (exit $irc): nothing installed -> plain root"
	else
		bad "cycle $k (exit $irc): $(grep 'addon:' /tmp/boot.out | tail -1)"
	fi
	dmesg | grep -q "UBI error.*ubi0\|ubi0 error" && bad "cycle $k: UBI error on the root device"
done
[ $good = "$CUTS" ] && ok "$CUTS of $CUTS emulated power cuts: every boot saw a whole addon or none, never a mixed one" || bad "$good of $CUTS"
unmount_all
ota_rw install --switch /img/addon-105.pkg; boot && addon_root 105 && ok "after the cuts, a complete install of 105 is in use" || bad "after cuts: $(grep addon: /tmp/boot.out | tail -1)"
[ "$(others p2000-addon)" = "$HOA" ] && [ "$(bads)" = "$B0" ] &&
	ok "after all installs and cuts: mtd0-mtd13 still byte-identical, no bad block" || bad "OTHER PARTITIONS CHANGED"

# ---- the failure counter (flash state) --------------------------------------------------------------
SC=counter
unmount_all
p2000-statefs up state-rw 2 p2000-state > /tmp/sf.out 2>&1 && mkdir -p /r/state && mount -t ubifs -o sync ubi2:p2000-state /r/state &&
	ok "flash state created (as state_flash_up does)" || { bad "state up: $(cat /tmp/sf.out)"; }
mkdir -p /r/state/openmmi-addon && echo "105 3" > /r/state/openmmi-addon/boots
umount /r/state; p2000-statefs detach 2 > /dev/null
boot && has "addon: not used (skipped: 3 boots with addon version 105 did not reach running" && plain_root && [ ! -e /sys/class/ubi/ubi4 ] &&
	ok "counter 3 for the installed version: skipped, plain root, the state's peek attach (ubi4) detached again" || bad "counter skip: $(grep addon: /tmp/boot.out | tail -1)"
# another version's count does not count
p2000-statefs up state-rw 2 p2000-state > /dev/null 2>&1; mount -t ubifs -o sync ubi2:p2000-state /r/state
echo "104 9" > /r/state/openmmi-addon/boots; umount /r/state; p2000-statefs detach 2 > /dev/null
# a boot that reaches running: the watcher adds 1, then sets 0
cat > /tmp/openp2000-ui <<'EOF'
#!/bin/sh
while :; do sleep 1; done
EOF
chmod 755 /tmp/openp2000-ui; /tmp/openp2000-ui & UIP=$!
: > /tmp/autostart.status
WAIT_S=30; boot; WP=$!; WAIT_S=
has "addon: version 105 in use" && has "failure counter 0 of 3" && ok "a count for another version (104 9) does not count: 105 in use" || bad "other version: $(grep addon: /tmp/boot.out | tail -1)"
# state_flash_up's part: the state mounted read-write
p2000-statefs up state-rw 2 p2000-state > /dev/null 2>&1; mount -t ubifs -o sync ubi2:p2000-state /r/state
i=0; while [ "$(cat /r/state/openmmi-addon/boots 2>/dev/null)" != "105 1" ] && [ $i -lt 40 ]; do usleep 250000; i=$((i + 1)); done
[ "$(cat /r/state/openmmi-addon/boots)" = "105 1" ] && ok "watcher: the flash state mounted read-write, counter for 105 now 1 (this boot pending)" || bad "watcher count: $(cat /r/state/openmmi-addon/boots)"
printf '1.0 start\n2.0 ui started\n3.0 done 0\n' > /tmp/autostart.status
[ "$WP" != "$UIP" ] && wait "$WP"
[ "$(cat /r/state/openmmi-addon/boots)" = "105 0" ] && ok "running reached (autostart done, openp2000-ui alive 1 s later): counter back to 0" || bad "reset: $(cat /r/state/openmmi-addon/boots)"
kill $UIP 2>/dev/null
# a boot whose UI dies: the count stays
umount /r/state; p2000-statefs detach 2 > /dev/null
: > /tmp/autostart.status
WAIT_S=30; boot; WP=$!; WAIT_S=
p2000-statefs up state-rw 2 p2000-state > /dev/null 2>&1; mount -t ubifs -o sync ubi2:p2000-state /r/state
printf '1.0 start\n2.0 ui started\n3.0 done 0\n' > /tmp/autostart.status
[ "$WP" != "$UIP" ] && wait "$WP"
[ "$(cat /r/state/openmmi-addon/boots)" = "105 1" ] && ok "UI not alive after the autostart: counter stays 1" || bad "dead UI count: $(cat /r/state/openmmi-addon/boots)"
umount /r/state; p2000-statefs detach 2 > /dev/null

# ---- clear ------------------------------------------------------------------------------------------
SC=clear
unmount_all
HS=$(ph p2000-state)
ota_rw clear --switch && grep -q "contents now empty" /tmp/ota.out && ok "clear: every block of p2000-addon erased, contents empty" || bad "clear rc $rc"
[ "$(others p2000-addon p2000-state)" = "$HOAS" ] && [ "$(ph p2000-state)" = "$HS" ] &&
	ok "clear touched nothing else" || bad "CLEAR CHANGED OTHER PARTITIONS"
boot && has "p2000-addon is empty" && plain_root && ok "boot after clear: plain root" || bad "boot after clear"

# ---- foreign data in the addon range: refused, nothing written -------------------------------------------
SC=foreign
unmount_all
dd if=/img/fill.bin of=/dev/$ADDONRW bs=2048 count=1 seek=$((64 * 3)) 2>/dev/null
HF=$(ph p2000-addon); WF=$(wear)
ota_rw install --switch /img/addon-105.pkg; [ $rc = 5 ] && [ "$(ph p2000-addon)" = "$HF" ] && [ "$(wear)" = "$WF" ] &&
	ok "one page of foreign data in p2000-addon: install refused (exit 5), nothing written or erased" || bad "foreign install rc $rc"
ota_rw clear --switch; [ $rc = 5 ] && [ "$(ph p2000-addon)" = "$HF" ] && ok "clear refuses foreign data too" || bad "foreign clear rc $rc"
boot && plain_root && ok "boot: plain root" || bad "boot foreign"

SC=all
R "done"
