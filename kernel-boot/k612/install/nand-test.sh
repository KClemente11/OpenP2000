#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# nand-test.sh K612_DIR - offline checks of the NAND-ROOT variant's init
# (initramfs/init + install/init.patch + install/init-nand.patch, with
# install/nand-root.sh), its autostart (install/p2000-autostart-nand) and
# install/p2000-state, on the build host in a temporary directory: sysfs, the
# ubiblock device, the stick and the mounts are fakes; every mount is a stub
# that records what it would do. install/verify.sh runs it for VARIANT=nand;
# not part of the initramfs. The kernel side (UBI read-only attach, ubiblock,
# squashfs; UBIFS read-only on userdata, clean and with an unclean journal) is
# tested by install/nandsim-test.sh under QEMU. Also the cold-start carry from
# the flash (install/flash-carry.sh) with a fake userdata and stock root made
# at test time from random, clearly fake values (never real keys): what lands
# in /carry and with which modes, the order kboot / stick archive / flash,
# every refusal, and that no fake secret ever reaches the output.
# Prints "ok:"/"FAIL:" lines; exit status = number of failures.
set -u
export LC_ALL=C
K=$1
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok: nand: $*"; }
bad() { echo "FAIL: nand: $*"; fails=$((fails + 1)); }
patch -s -o "$T/init-install" "$K/initramfs/init" "$K/install/init.patch" > /dev/null &&
	patch -s -o "$T/init" "$T/init-install" "$K/install/init-nand.patch" > /dev/null || { echo "FAIL: nand: init-nand.patch does not apply"; exit 1; }
sh -n "$T/init" && ok "patched NAND init parses" || bad "patched NAND init has a syntax error"
# stick_root_up must be the install kernel's root_up, unchanged.
fn() { sed -n "/^$2() {\$/,/^}\$/p" "$1" | sed 1d; }
[ -n "$(fn "$T/init" stick_root_up)" ] && [ "$(fn "$T/init" stick_root_up)" = "$(fn "$T/init-install" root_up)" ] &&
	ok "stick_root_up is the install init's root_up, body unchanged" || bad "stick_root_up differs from the install root_up"
grep -q '^root_up() {' "$T/init" && bad "the NAND init still defines root_up itself" || ok "root_up comes only from nand-root.sh"

CMDLINE="console=tty0 rdinit=/init ark_nand_ro.register_mtd=1 ubi.mtd=rootfs ubi.block=0,rootfs"
# fake NAND state: mtd flags, ubi0 ro_mode, volume type/corrupted/upd_marker,
# image content; everything a scenario may change before run
fake() {
	R=$T/r; rm -rf "$R"; mkdir -p "$R/dev" "$R/mnt" "$R/sys/block/sda/device" "$R/newroot" "$R/r" "$R/run" "$R/usb" \
		"$R/mtd/mtd6" "$R/mtd/mtd6ro" "$R/mtd/mtd5" "$R/ubi/ubi0" "$R/ubi/ubi0_0" "$R/nandimg/etc" "$R/nandimg/usr/lib"
	echo running > "$R/sys/block/sda/device/state"
	echo 5 > "$R/uptime"
	echo "$CMDLINE" > "$R/cmdline"
	echo kernel > "$R/mtd/mtd5/name"; echo 0x800 > "$R/mtd/mtd5/flags"
	echo rootfs > "$R/mtd/mtd6/name"; echo 0x800 > "$R/mtd/mtd6/flags"
	echo 6 > "$R/ubi/ubi0/mtd_num"; echo 1 > "$R/ubi/ubi0/ro_mode"
	echo rootfs > "$R/ubi/ubi0_0/name"; echo static > "$R/ubi/ubi0_0/type"
	echo 0 > "$R/ubi/ubi0_0/corrupted"; echo 0 > "$R/ubi/ubi0_0/upd_marker"
	printf 'hsqs\0\0\0\0' > "$R/dev/ubiblock0_0"
	echo "p2000 NAND root: test" > "$R/nandimg/etc/p2000-root"
	MAXS=12 STICKROOT=1 LATESTICK=0 WLANWAIT=60 AUTODONE=1 SLEEPHOOK=:
	: > "$T/fcmounts"	# flash-carry.sh's mount table: no flash state unless a test says so
}
# run: init's main part with the stubs; trace in $T/out
run() {
	sed -e "s#/r/ro#@R@/r/ro#g" -e "s#/r/rw#@R@/r/rw#g" -e "s#/newroot#@R@/newroot#g" -e "s#/mnt/#@R@/mnt/#g" \
	    -e "s#/proc/uptime#@R@/uptime#g" -e 's#-b "\$nand_blk"#-e "$nand_blk"#g' -e "s#@R@#$R#g" \
	    "$K/install/nand-root.sh" > "$T/nand-root.sh"
	cp "$K/install/flash-carry.sh" "$T/flash-carry.sh"
	rm -f "$T/wifi-country.tab"; TABSRC=${FCTAB:-$K/install/wifi-country.tab}; [ ! -e "$TABSRC" ] || cp "$TABSRC" "$T/wifi-country.tab"
	# (in a file of its own: the stream below goes through the /carry rewrite)
	cat > "$T/fcenv" <<FCENV
FC_SYS_MTD=$R/mtd FC_SYS_UBI=$R/ubi FC_SYS_NET=$R/net FC_MNT=$R/flash FC_WORK=$R/carry.flash FC_OUT=$R/carry
FC_STARTED=$R/run/carry.started FC_NETSTATUS=$R/net.status FC_WLAN_WAIT_S=$WLANWAIT
FC_OWN=$R/r/ro/usr/share/p2000-stock FC_ROOT_SRC=$R/run/root.src FC_WHY=$R/run/carry.why
FC_STATE=$R/r/state FC_MOUNTS=$T/fcmounts FC_RANDOM=/dev/urandom FC_COUNTRY_TAB=$T/wifi-country.tab FC_AP_INFO=$R/run/ap.info
DIAG_DIR=$R/diag DIAG_RUN=$R/run DIAG_CARRY=$R/carry DIAG_LOGS=$R/logs DIAG_TMPROOT=$R/tmp DIAG_SYS=$R/sys DIAG_ROOT=$R/newroot
DIAG_MNT=$R/mnt DIAG_DEV=$R/dev DIAG_STATUS=$R/run/diag.status
FCENV
	# the watcher is tested by wifi-test.sh; here init only starts it
	printf 'wifi_watch_start() { echo WIFI_WATCH_START; }\n' > "$T/wifi-watch.sh"
	{
		cat <<STUB
NAND_CMDLINE=$R/cmdline NAND_SYS_MTD=$R/mtd NAND_SYS_UBI=$R/ubi NAND_SYS_USB=$R/usb NAND_DEV=$R/dev NAND_SRC=$R/run/root.src NAND_STICK=$R/mnt
NAND_STATE_SWITCH=$R/state_write NAND_STATE_FLASH_TOOL=$R/statefs
. $T/fcenv
say() { echo "SAY \$*"; }
uptime_s() { cat $R/uptime; }
mirror() { :; }
irqs() { echo 0; }
collect() { echo "COLLECT \${1##*/}"; }
# (/mnt and /newroot/ here are rewritten to the fakes by the sed below)
# the stick root's squashfs at /r/ro: the tree $R/stickimg, if there is one
stick_root_up() { echo STICK_ROOT_UP; [ $STICKROOT = 1 ] && [ -f /mnt/p2000-root.sqsh ] && mkdir -p /newroot/etc && echo stick > /newroot/etc/p2000-root &&
	{ [ ! -d $R/stickimg ] || { mkdir -p $R/r/ro && cp -R $R/stickimg/. $R/r/ro/; }; }; return 0; }
# the autostart's status ends in "done" at once unless AUTODONE=0
autostart() { [ -f /newroot/etc/p2000-root ] && echo "AUTOSTART \$(cat /newroot/etc/p2000-root)" && { [ $AUTODONE = 0 ] || echo "9.9 done 0" > $R/autostart.status; }; return 0; }
net_up() { echo NET_UP; return 0; }
splash_console() { echo "SPLASH_CONSOLE \$*"; }
stick_hygiene() { echo "none on the stick"; }
dmesg() { :; }
sync() { :; }
umount() { echo "UMOUNT \$*"; case "\$1" in */r/ro | */flash/v) rm -rf "\$1"/* ;; esac; return 0; }
mount() {
	echo "MOUNT \$*"; for a; do last=\$a; done
	case "\$*" in
	*squashfs*ubiblock*) [ ! -e "$R/state-mountfail" ] || return 1; mkdir -p "\$last"; cp -R "$R/nandimg/." "\$last/" ;;
	*overlay*) mkdir -p "\$last"; cp -R "$R/r/ro/." "\$last/" ;;
	*vfat*) [ -e "$R/dev/sda1" ] || return 1 ;;
	*"-t ubifs"*) case "\$*" in *" ubi1:userdata "*) src=$R/ud ;; *" ubi0:rootfs "*) src=$R/stock ;; *) return 1 ;; esac
		[ ! -e "\$src.mountfail" ] || return 1; mkdir -p "\$last"; cp -R "\$src/." "\$last/" ;;
	esac
	return 0
}
SLEEPS=0 QS=0
# whole seconds advance the fake clock and count towards MAXS; four 0.25 s
# polls count as one second; other fractions do neither
sleep() { echo "SLEEP \$1"; case \$1 in 0.25) QS=\$((QS + 1)); [ \$((QS % 4)) = 0 ] || return 0; set -- 1 ;; *.*) return 0 ;; esac
	SLEEPS=\$((SLEEPS + 1)); echo \$((\$(cat $R/uptime) + \$1)) > $R/uptime
	[ $LATESTICK = 1 ] && [ \$SLEEPS = 3 ] && : > $R/dev/sda1; $SLEEPHOOK; [ \$SLEEPS -ge $MAXS ] && exit 0; }
cat() { if [ "\$1" = /proc/cmdline ]; then echo "$CMDLINE"; else command cat "\$@"; fi; }
STUB
		sed -n '/^say "init started/,$p' "$T/init"
	} | sed -e "s#/run/p2000-net.status#$R/net.status#g" -e "s#/run/p2000-update.status#$R/update.status#g" \
	        -e "s#/run/p2000-autostart.status#$R/autostart.status#g" \
	        -e "s#/dev/sd\[a-z\]#$R/dev/sd[a-z]#g" -e "s#/sys/block/#$R/sys/block/#g" -e "s#/mnt#$R/mnt#g" \
	        -e "s#/newroot/#$R/newroot/#g" -e "s#/carry.tmp/carry#@CTC@#g" -e "s#/carry#$R/carry#g" -e "s#@CTC@#$R/carry.tmp/carry#g" \
	        -e 's#\[ -b "\$d" \]#[ -e "$d" ]#' \
	        -e "s#^\. /lib/p2000/nand-root.sh#. $T/nand-root.sh#" -e "s#^\. /lib/p2000/flash-carry.sh#. $T/flash-carry.sh#" \
	        -e "s#^\. /lib/p2000/diag.sh#. $K/install/diag.sh; diag_blk() { [ -e \"\\\$1\" ]; }#" -e "s#^\. /lib/p2000/wifi-watch.sh#. $T/wifi-watch.sh#" -e "s#^\. /lib/p2000/bootlog.sh#. $K/install/bootlog.sh#" \
	        -e "s#/run/p2000-carry.started#$R/run/carry.started#g" -e 's#< /proc/kmsg#< /dev/null#' > "$T/test.sh"
	sh "$T/test.sh" > "$T/out" 2>&1
	# the network start runs in the background: wait for its status (at most ~3 s)
	i=0; while [ -e "$R/run/carry.started" ] && [ ! -f "$R/net.status" ] && [ $i -lt 30 ]; do command sleep 0.1; i=$((i + 1)); done
}
has() { grep -q -- "$1" "$T/out"; }
cnt() { grep -c -- "$1" "$T/out"; }
src() { cat "$R/run/root.src" 2>/dev/null; }
before() { a=$(grep -n -m1 -- "$1" "$T/out" | cut -d: -f1); b=$(grep -n -m1 -- "$2" "$T/out" | cut -d: -f1); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; }
usbstorage() { mkdir -p "$R/usb/1-1:1.0"; echo 08 > "$R/usb/1-1:1.0/bInterfaceClass"; }
stick() { : > "$R/dev/sda1"; : > "$R/mnt/p2000-root.sqsh"; usbstorage; }

fake; run
[ "$(cnt '^AUTOSTART p2000 NAND root')" = 1 ] && before "SAY root: NAND (UBI volume rootfs on mtd6, read-only)" "SLEEP 2" && [ "$(cnt '^SLEEP 0.25')" = 0 ] &&
	! has STICK_ROOT_UP && has "MOUNT -t squashfs -o ro $R/dev/ubiblock0_0 $R/r/ro" && [ "$(src)" = "NAND (UBI volume rootfs on mtd6, read-only)" ] &&
	! has "####   NAND root" && grep -q "^==== OpenP2000 root: NAND" "$T/out" &&
	ok "NAND root first: no stick (one look, no grace wait), mounted before the first heartbeat, autostart once, banner and /run/p2000-root.src" ||
	bad "nand ok: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
has "MOUNT -t overlay -o lowerdir=$R/r/ro,upperdir=$R/r/rw/upper,workdir=$R/r/rw/work overlay $R/newroot" &&
	has "MOUNT -t tmpfs -o size=48m,mode=755 tmpfs $R/r/rw" && has "MOUNT -o bind /dev $R/newroot/dev" && has "MOUNT -t tmpfs -o mode=1777 tmpfs $R/newroot/tmp" &&
	ok "the same RAM overlay and /dev, /proc, /sys, /run, /tmp as the stick root" || bad "overlay commands"
! has "MOUNT .*rw.*ubiblock\|MOUNT .*ubiblock.*rw" && ok "the squashfs is mounted read-only only" || bad "a read-write mount of the NAND volume"
! has SPLASH_CONSOLE && ok "boot splash: the NAND root boot never asks for the console (research/boot-branding.md)" || bad "splash: console asked for: $(grep SPLASH_CONSOLE "$T/out" | head -n 1)"

# each refusal, with a stick root to fall back to (the stick is already there)
refuse() {	# refuse NAME EXPECTED-REASON SETUP...
	name=$1 why=$2; shift 2
	fake; stick; "$@"; run
	if [ "$(cnt '^AUTOSTART stick')" = 1 ] && has "SAY NAND root not used: $why" && [ "$(src)" = "USB stick p2000-root.sqsh (NAND root not used: $why)" ] &&
	   has STICK_ROOT_UP && ! has "AUTOSTART p2000 NAND"; then
		ok "$name: NAND refused ($why), stick root as in the install kernel, banner says so"
	else
		bad "$name: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
	fi
}
refuse "stock UBIFS still in mtd6" "volume rootfs is dynamic, not static (stock UBIFS?)" sh -c "echo dynamic > $R/ubi/ubi0_0/type"
refuse "MTD writeable" "MTD rootfs is writeable: refused" sh -c "echo 0xc00 > $R/mtd/mtd6/flags"
refuse "UBI not read-only" "ubi0 is not read-only: refused" sh -c "echo 0 > $R/ubi/ubi0/ro_mode"
refuse "volume missing LEBs" "volume rootfs is corrupted (missing LEBs)" sh -c "echo 1 > $R/ubi/ubi0_0/corrupted"
refuse "interrupted update" "volume rootfs: interrupted update" sh -c "echo 1 > $R/ubi/ubi0_0/upd_marker"
refuse "no UBI (erased or foreign data)" "UBI did not attach the rootfs partition" rm -rf "$R/ubi/ubi0" "$R/ubi/ubi0_0"
refuse "UBI on another partition" "ubi0 is not on the rootfs partition" sh -c "echo 5 > $R/ubi/ubi0/mtd_num"
refuse "no NAND driver" "no MTD partition rootfs (NAND driver not registered)" rm -rf "$R/mtd/mtd6"
refuse "other volume name" "no UBI volume rootfs" sh -c "echo data > $R/ubi/ubi0_0/name"
refuse "not a squashfs" "volume rootfs holds no squashfs" sh -c "printf 'UBI#' > $R/dev/ubiblock0_0"
refuse "no ubiblock device" "no ubiblock0_0 (ubiblock)" rm -f "$R/dev/ubiblock0_0"
refuse "mount fails" "mounting ubiblock0_0 FAILED" touch "$R/state-mountfail"
refuse "image without the marker" "no /etc/p2000-root in the NAND image" rm -f "$R/nandimg/etc/p2000-root"
grep -q "UMOUNT $R/r/ro" "$T/out" && ok "a mounted NAND image without the marker is unmounted before the stick root" || bad "no umount after the marker check"

# no NAND root, no stick: the banner names both
fake; echo dynamic > "$R/ubi/ubi0_0/type"; MAXS=40; run
[ "$(cnt '^####   NAND root: volume rootfs is dynamic, not static (stock UBIFS?)')" -ge 2 ] && ! has AUTOSTART &&
	ok "neither root: the banner gives the NAND reason and asks for the stick" || bad "no root banner: $(cnt '^####   NAND root')"

# USB storage present: wait for its stick, so its switches apply
fake; stick; : > "$R/mnt/p2000-nand-root.off"; run
before "SAY USB storage present: up to 15 s" "SAY stick .* mounted; boot logs" && [ "$(cnt '^AUTOSTART stick')" = 1 ] && ! has "AUTOSTART p2000 NAND" &&
	[ "$(src)" = "USB stick p2000-root.sqsh (NAND root not used: p2000-nand-root.off on the stick)" ] && ! has "MOUNT -t squashfs -o ro" &&
	ok "p2000-nand-root.off on a stick present at start: stick root, NAND not mounted" || bad "nand-root.off: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
fake; stick; run
[ "$(cnt '^AUTOSTART p2000 NAND root')" = 1 ] && before "SAY stick .* mounted; boot logs" "SAY root: NAND" && ! has STICK_ROOT_UP &&
	before "SAY root: NAND" "SAY stick: kernel log saved" && before "AUTOSTART p2000 NAND" "SAY stick: kernel log saved" &&
	ok "stick present at start: NAND root right after the stick mount, stick root not used, boot logs only after the autostart" || bad "stick+nand: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
fake; usbstorage; MAXS=20; run
has "SAY no stick mounted within 15 s: NAND root" && [ "$(cnt '^AUTOSTART p2000 NAND root')" = 1 ] &&
	ok "USB storage that never mounts: NAND root once the 15 s are over" || bad "deadline: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
# a stick that comes after the NAND root: no second root, no second autostart
fake; : > "$R/dev/sda1"; : > "$R/mnt/p2000-root.sqsh"; run
[ "$(cnt '^AUTOSTART')" = 1 ] && ! has STICK_ROOT_UP && has "SAY diag: record saved to $R/dev/sda1 p2000-diag/run1" && [ "$(src)" = "NAND (UBI volume rootfs on mtd6, read-only)" ] &&
	has "SAY stick: update none on the stick" && [ -f "$R/mnt/p2000-diag/run1/done.txt" ] && ! has "SAY stick: kernel log saved" &&
	ok "late stick: the RAM record (not the line-by-line boot logs) and hygiene, NAND root kept, autostart not started twice" || bad "late stick: $(grep -v SLEEP "$T/out" | tr '\n' '|')"

# saved state from the stick
mkstate() {	# mkstate PATH... : p2000-state.tar of these paths (a tree under $T/st)
	rm -rf "$T/st"; mkdir -p "$T/st"
	for p in "$@"; do case $p in */) mkdir -p "$T/st/$p" ;; *) mkdir -p "$T/st/${p%/*}"; echo x > "$T/st/$p" ;; esac; done
	(cd "$T/st" && tar -cf "$R/mnt/p2000-state.tar" "$@")
}
fake; stick; mkstate var/lib/bluetooth/AA/info root/.local/state/wireplumber/default-nodes; run
[ -f "$R/newroot/var/lib/bluetooth/AA/info" ] && [ -f "$R/newroot/root/.local/state/wireplumber/default-nodes" ] &&
	before "SAY state: p2000-state.tar restored" "AUTOSTART" && ok "p2000-state.tar restored into the overlay before the autostart" || bad "state restore: $(grep SAY "$T/out" | tr '\n' '|')"
fake; stick; mkstate var/lib/bluetooth/AA/info etc/shadow; run
[ ! -e "$R/newroot/etc/shadow" ] && [ ! -e "$R/newroot/var/lib/bluetooth" ] && has "SAY state: p2000-state.tar holds entries outside" &&
	ok "a state archive with a path outside the saved ones is refused whole" || bad "state outside"
fake; stick; mkdir -p "$T/st/var/lib/bluetooth"; ln -sf /etc "$T/st/var/lib/bluetooth/l"; (cd "$T/st" && tar -cf "$R/mnt/p2000-state.tar" var/lib/bluetooth/l); run
[ ! -e "$R/newroot/var/lib/bluetooth/l" ] && has "not plain" && ok "a state archive with a symbolic link is refused" || bad "state symlink"
fake; stick; mkstate var/lib/bluetooth/../../../etc/x 2>/dev/null; run
[ ! -e "$R/newroot/etc/x" ] && ok "a state archive with .. is refused" || bad "state dotdot"
# the MCU car settings the UI writes are one of the files kept in the flash state
(. "$K/install/nand-root.sh"; case " $NAND_STATE_COPY " in *" var/lib/openp2000/car-settings.conf "*) state_path_ok var/lib/openp2000/car-settings.conf ;; *) false ;; esac) &&
	ok "NAND_STATE_COPY keeps var/lib/openp2000/car-settings.conf (allowed by state_path_ok)" || bad "car-settings.conf not in NAND_STATE_COPY"
# the record of what the MCU was last sent (openp2000-dsp): the MCU keeps it across a restart
(. "$K/install/nand-root.sh"; case " $NAND_STATE_COPY " in *" var/lib/openp2000/dsp-eq.conf.sent "*) state_path_ok var/lib/openp2000/dsp-eq.conf.sent ;; *) false ;; esac) &&
	ok "NAND_STATE_COPY keeps var/lib/openp2000/dsp-eq.conf.sent (allowed by state_path_ok)" || bad "dsp-eq.conf.sent not in NAND_STATE_COPY"
# the saved equalizer (Settings > Audio > Equalizer, research/dsp-eq) is kept too
(. "$K/install/nand-root.sh"; case " $NAND_STATE_COPY " in *" var/lib/openp2000/dsp-eq.conf "*) state_path_ok var/lib/openp2000/dsp-eq.conf ;; *) false ;; esac) &&
	ok "NAND_STATE_COPY keeps var/lib/openp2000/dsp-eq.conf (allowed by state_path_ok)" || bad "dsp-eq.conf not in NAND_STATE_COPY"
# the Call quality settings (hands-free processing) are kept the same way
(. "$K/install/nand-root.sh"; case " $NAND_STATE_COPY " in *" var/lib/openp2000/call-audio.conf "*) state_path_ok var/lib/openp2000/call-audio.conf ;; *) false ;; esac) &&
	ok "NAND_STATE_COPY keeps var/lib/openp2000/call-audio.conf (allowed by state_path_ok)" || bad "call-audio.conf not in NAND_STATE_COPY"
(. "$K/install/nand-root.sh"; case " $NAND_STATE_COPY " in *" var/lib/openp2000/webui.conf "*) state_path_ok var/lib/openp2000/webui.conf ;; *) false ;; esac) &&
	ok "NAND_STATE_COPY keeps var/lib/openp2000/webui.conf (the web interface on/off setting)" || bad "webui.conf not in NAND_STATE_COPY"
# the owner's Wi-Fi country (research/wifi-country-20261212.md): the file the web interface
# writes in the root, and its flash state copy that flash-carry.sh reads at the next start
(. "$K/install/nand-root.sh"; case " $NAND_STATE_COPY " in *" var/lib/openp2000/wifi-country.conf "*) state_path_ok var/lib/openp2000/wifi-country.conf ;; *) false ;; esac) &&
	grep -q '^FC_COUNTRY_FILE=\${FC_COUNTRY_FILE:-\$FC_STATE/root/var/lib/openp2000/wifi-country.conf}$' "$K/install/flash-carry.sh" &&
	grep -q '"/var/lib/openp2000/wifi-country.conf"' "$K/webui/src/wifi.c" &&
	ok "NAND_STATE_COPY keeps var/lib/openp2000/wifi-country.conf: the file the web interface writes and the flash carry reads" ||
	bad "wifi-country.conf: NAND_STATE_COPY, flash-carry.sh and the web interface disagree"
# the first-start setup's record (research/first-start-setup-20261215.md): the file the UI
# writes beside the Wi-Fi country (its default paths; the autostart's ROOT), kept so that the
# setup shows once
(. "$K/install/nand-root.sh"; case " $NAND_STATE_COPY " in *" var/lib/openp2000/setup.conf "*) state_path_ok var/lib/openp2000/setup.conf ;; *) false ;; esac) &&
	grep -q '^ROOT=/newroot$' "$K/initramfs/p2000-autostart" &&
	grep -q '^+pub const FILE: &str = "/newroot/var/lib/openp2000/setup.conf";$' "$K"/research/patches-proposed/openp2000-0011-*.patch &&
	grep -q '^+pub const FILE: &str = "/newroot/var/lib/openp2000/wifi-country.conf";$' "$K"/research/patches-proposed/openp2000-0011-*.patch &&
	ok "NAND_STATE_COPY keeps var/lib/openp2000/setup.conf: the file the UI writes (its default, in the root the autostart uses)" || bad "setup.conf: NAND_STATE_COPY and the UI's default paths disagree"
# the settings of LIVI's configuration that the settings pages keep (research/settings-simplify-and-persist.md)
(. "$K/install/nand-root.sh"; case " $NAND_STATE_COPY " in *" var/lib/openp2000/ui-settings.conf "*) state_path_ok var/lib/openp2000/ui-settings.conf ;; *) false ;; esac) &&
	grep -q '^		OPENP2000_UI_SETTINGS_FILE=\$ROOT/var/lib/openp2000/ui-settings.conf \\$' "$K/initramfs/p2000-autostart" &&
	grep -q '^UI_SETTINGS=\${UI_SETTINGS:-/newroot/var/lib/openp2000/ui-settings.conf}$' "$K/rootfs/outer/carplay-config.sh" &&
	ok "NAND_STATE_COPY keeps var/lib/openp2000/ui-settings.conf: the file the UI is told to write and carplay-config.sh reads" || bad "ui-settings.conf: NAND_STATE_COPY, the UI's environment and carplay-config.sh disagree"
# CarPlay's button back to the car: the files the web interface writes, in the root the
# autostart uses, kept; carplay-config.sh reads them from there
(. "$K/install/nand-root.sh"; for f in var/lib/openp2000/carplay-label.conf var/lib/openp2000/carplay-icon-120.png var/lib/openp2000/carplay-icon-180.png var/lib/openp2000/carplay-icon-256.png; do
	case " $NAND_STATE_COPY " in *" $f "*) state_path_ok "$f" || exit 1 ;; *) exit 1 ;; esac; done) &&
	grep -q '^CARPLAY_BUTTON_DIR=\${CARPLAY_BUTTON_DIR:-/newroot/var/lib/openp2000}$' "$K/rootfs/outer/carplay-config.sh" &&
	grep -q '"/var/lib/openp2000"' "$K/webui/src/carplay.c" &&
	ok "NAND_STATE_COPY keeps carplay-label.conf and carplay-icon-{120,180,256}.png: the files the web interface writes and carplay-config.sh reads" ||
	bad "CarPlay button files: NAND_STATE_COPY, carplay-config.sh and the web interface disagree"
# LIVI's CarPlay accessory identity and pairings (approved 2026-12-07): kept, allowed; its config never
(. "$K/install/nand-root.sh"; for f in root/.config/LIVI/cp/identity.json root/.config/LIVI/cp/pairings.json root/.config/LIVI/cp/accessory-id; do
	case " $NAND_STATE_COPY " in *" $f "*) state_path_ok "$f" || exit 1 ;; *) exit 1 ;; esac; done
	! state_path_ok root/.config/LIVI/config.json && ! state_path_ok root/.local/share/LIVI/config.json &&
	case " $NAND_STATE_COPY $NAND_STATE_BIND " in *config.json*) false ;; esac) &&
	ok "NAND_STATE_COPY keeps LIVI's cp/identity.json, cp/pairings.json and cp/accessory-id (allowed); config.json refused and not listed" ||
	bad "CarPlay identity/pairings not kept, or config.json allowed"
# The rename OpenMMI -> OpenP2000 (state_migrate): saved files move from var/lib/openmmi to
# var/lib/openp2000 inside the flash state once, power-cut safe, nothing else touched.
(. "$K/install/nand-root.sh"; n=0
	for m in $NAND_STATE_RENAMED; do o=${m%%:*} w=${m#*:}; n=$((n + 1))
		[ "${o#var/lib/openmmi/}" = "${w#var/lib/openp2000/}" ] && [ "$o" != "${o#var/lib/openmmi/}" ] && [ "$w" != "${w#var/lib/openp2000/}" ] || exit 1
		case " $NAND_STATE_COPY " in *" $w "*) ;; *) exit 1 ;; esac
		case " $NAND_STATE_COPY $NAND_STATE_BIND " in *" $o "*) exit 1 ;; esac
		state_path_ok "$o" && state_path_ok "$w" || exit 1; done
	[ $n = 4 ]) && ok "migration: the 4 renamed files (car-settings, call-audio, dsp-eq, webui) map var/lib/openmmi/X to var/lib/openp2000/X, new names kept, old ones not" ||
	bad "migration: NAND_STATE_RENAMED and NAND_STATE_COPY disagree"
grep -n -e '^	state_migrate "\$D"$' -e '^	for f in \$NAND_STATE_COPY; do$' -e '^	for p in \$NAND_STATE_BIND; do$' "$K/install/nand-root.sh" | tail -n 3 | cut -d: -f2- |
	tr '\n' '|' | grep -qx '	state_migrate "$D"|	for p in $NAND_STATE_BIND; do|	for f in $NAND_STATE_COPY; do|' &&
	ok "migration: state_flash_up runs it once the flash state is mounted, before binding and copying in" || bad "migration: not called before the copy-in"
SF=$T/sf; SO=$T/sf.old SN=$T/sf.new
mstate() {	# a flash state with unrelated content (BlueZ bond, LIVI pairings) that must stay as it is
	rm -rf "$SF"; mkdir -p "$SF/root/var/lib/bluetooth/AA" "$SF/root/root/.config/LIVI/cp" "$SF/root/root/.local/state/wireplumber"
	echo "p2000-state 1" > "$SF/.p2000-state"; echo bond > "$SF/root/var/lib/bluetooth/AA/info"
	echo '{"phones":1}' > "$SF/root/root/.config/LIVI/devices.json"; echo pk > "$SF/root/root/.config/LIVI/cp/pairings.json"
	chmod 700 "$SF/root/root/.config/LIVI/cp"
}
msnap() {	# path, type and mode, content checksum of every entry
	(cd "$1" && find . | LC_ALL=C sort | while IFS= read -r p; do
		if [ -f "$p" ]; then echo "$p $(ls -ld "$p" | cut -c1-10) $(cksum < "$p")"; else echo "$p $(ls -ld "$p" | cut -c1-10)"; fi; done)
}
mrun() { (. "$K/install/nand-root.sh"; say() { echo "SAY $*"; }; state_migrate "$SF") > "$T/mig.out" 2>&1; }
O=root/var/lib/openmmi N=root/var/lib/openp2000
# old names only (the first boot of the new image): each moves, content and mode kept
mstate; mkdir -p "$SF/$O"; chmod 700 "$SF/$O"
for f in car-settings call-audio dsp-eq webui; do echo "$f FAKEVALUE-$f" > "$SF/$O/$f.conf"; done; chmod 600 "$SF/$O/webui.conf"
msnap "$SF" | grep -v "/var/lib/openmmi" > "$SO"; mrun; msnap "$SF" | grep -v "/var/lib/openp2000" > "$SN"
r=0; for f in car-settings call-audio dsp-eq webui; do [ "$(cat "$SF/$N/$f.conf")" = "$f FAKEVALUE-$f" ] || r=1; done
[ $r = 0 ] && [ ! -e "$SF/$O" ] && [ -z "$(ls "$SF/$N" | grep -v -x -e car-settings.conf -e call-audio.conf -e dsp-eq.conf -e webui.conf)" ] &&
	[ "$(ls -ld "$SF/$N/webui.conf" | cut -c1-10)" = "-rw-------" ] && [ "$(ls -ld "$SF/$N" | cut -c1-10)" = drwx------ ] && cmp -s "$SO" "$SN" &&
	[ "$(grep -c '^SAY state: renamed: /var/lib/openmmi/[a-z-]*\.conf moved to /var/lib/openp2000/[a-z-]*\.conf$' "$T/mig.out")" = 4 ] &&
	[ "$(wc -l < "$T/mig.out")" = 4 ] && ! grep -q FAKEVALUE "$T/mig.out" &&
	ok "migration, old names only: all 4 moved (content and mode kept, directory 0700), old directory gone, everything else unchanged, 4 log lines naming paths only" ||
	bad "migration old-only: $(tr '\n' '|' < "$T/mig.out") $(diff "$SO" "$SN" | tr '\n' '|')"
msnap "$SF" > "$SO"; mrun; msnap "$SF" > "$SN"
cmp -s "$SO" "$SN" && [ ! -s "$T/mig.out" ] && ok "migration: exactly once (the next boot finds nothing to move, says nothing, changes nothing)" || bad "migration second boot: $(tr '\n' '|' < "$T/mig.out")"
# init sources nand-root.sh into PID 1 and its main loop counts with n: the
# migration must leave every caller variable alone (it once set n to a path:
# "bad number", "divide by zero", init died and the kernel panicked)
mstate; mkdir -p "$SF/$O"; echo x > "$SF/$O/webui.conf"
(. "$K/install/nand-root.sh"; say() { :; }; n=7 m=3 o=keep; state_migrate "$SF"
	[ "$n" = 7 ] && [ "$m" = 3 ] && [ "$o" = keep ] && [ $((n % 3)) = 1 ] && [ -f "$SF/$N/webui.conf" ]) &&
	ok "migration leaves the caller's n, m and o unchanged (init's main-loop counter) and still moves the file" || bad "migration changed the caller's variables"
# new names only (a state made by the new image): nothing changes
mstate; mkdir -p "$SF/$N"; echo "new FAKEVALUE" > "$SF/$N/car-settings.conf"; msnap "$SF" > "$SO"; mrun; msnap "$SF" > "$SN"
cmp -s "$SO" "$SN" && [ ! -s "$T/mig.out" ] && ok "migration, new names only: nothing changed, nothing said" || bad "migration new-only: $(tr '\n' '|' < "$T/mig.out")"
# both (a cut after the rename, before the old file was removed): the new file wins
mstate; mkdir -p "$SF/$O" "$SF/$N"; echo "old FAKEVALUE" > "$SF/$O/dsp-eq.conf"; echo "new FAKEVALUE" > "$SF/$N/dsp-eq.conf"
echo "old FAKEVALUE" > "$SF/$O/call-audio.conf"; msnap "$SF" | grep -v "/var/lib/openmmi\|/var/lib/openp2000" > "$SO"; mrun
[ "$(cat "$SF/$N/dsp-eq.conf")" = "new FAKEVALUE" ] && [ "$(cat "$SF/$N/call-audio.conf")" = "old FAKEVALUE" ] && [ ! -e "$SF/$O" ] &&
	grep -qx "SAY state: renamed: /var/lib/openp2000/dsp-eq.conf kept, /var/lib/openmmi/dsp-eq.conf (older name) removed" "$T/mig.out" &&
	msnap "$SF" | grep -v "/var/lib/openmmi\|/var/lib/openp2000" | cmp -s "$SO" - && ! grep -q FAKEVALUE "$T/mig.out" &&
	ok "migration, both names: the new file wins, the old one is removed; the other file still moves" || bad "migration both: $(tr '\n' '|' < "$T/mig.out")"
# interrupted copy (a cut while copying: NEW.migrate partial, the old file intact): copied again
mstate; mkdir -p "$SF/$O" "$SF/$N"; echo "car FAKEVALUE complete" > "$SF/$O/car-settings.conf"; printf 'car FAKEV' > "$SF/$N/car-settings.conf.migrate"; mrun
[ "$(cat "$SF/$N/car-settings.conf")" = "car FAKEVALUE complete" ] && [ ! -e "$SF/$N/car-settings.conf.migrate" ] && [ ! -e "$SF/$O" ] &&
	grep -qx "SAY state: renamed: /var/lib/openmmi/car-settings.conf moved to /var/lib/openp2000/car-settings.conf" "$T/mig.out" &&
	ok "migration, interrupted (partial new copy + old): the partial copy is discarded and the old file moved whole" || bad "migration interrupted: $(tr '\n' '|' < "$T/mig.out")"
# nothing saved under either name: nothing created, nothing said
mstate; msnap "$SF" > "$SO"; mrun; msnap "$SF" > "$SN"
cmp -s "$SO" "$SN" && [ ! -s "$T/mig.out" ] && ok "migration, nothing saved: no file or directory created, nothing said" || bad "migration nothing: $(tr '\n' '|' < "$T/mig.out")"
# an unknown file under the old directory stays (with its directory); a move that fails keeps the old file
mstate; mkdir -p "$SF/root/var/lib"; mkdir -p "$SF/$O"; echo x > "$SF/$O/other"; echo "old FAKEVALUE" > "$SF/$O/webui.conf"; : > "$SF/$N"; mrun
[ "$(cat "$SF/$O/other")" = x ] && [ "$(cat "$SF/$O/webui.conf")" = "old FAKEVALUE" ] && [ -f "$SF/$N" ] &&
	grep -qx "SAY state: renamed: moving /var/lib/openmmi/webui.conf to /var/lib/openp2000/webui.conf FAILED (both kept as they were)" "$T/mig.out" &&
	ok "migration: a move that cannot be made keeps the old file (tried again next boot); unknown files under the old name stay" || bad "migration failure: $(tr '\n' '|' < "$T/mig.out")"
[ "$(. "$K/install/nand-root.sh"; echo "$NAND_STICK_GRACE_S")" = 0 ] && ok "stick grace: one look at start (NAND_STICK_GRACE_S=0)" || bad "stick grace is not one look"

# the flash state (research/persistent-state.md): OFF by default; only an opt-in switches
# NAND writing on and runs p2000-statefs (a stub here; the real one: nand/state-nandsim-test.sh)
sfake() {
	fake; mkdir -p "$R/mtd/mtd12"; echo p2000-state > "$R/mtd/mtd12/name"; echo 0x0 > "$R/mtd/mtd12/flags"; echo N > "$R/state_write"
	printf '#!/bin/sh\necho "STATEFS $*" >> %s/statefs.calls\necho "state: up ubi2:p2000-state (new), volume 0"\n' "$R" > "$R/statefs"
	chmod 755 "$R/statefs"
}
sw() { cat "$R/state_write" 2>/dev/null; }
sfake; run
has "SAY state: in RAM only (no opt-in (p2000-state-flash.on on a stick or /etc/openp2000/state-flash.enable in the root): NAND writing stays off)" &&
	[ "$(sw)" = N ] && [ ! -e "$R/statefs.calls" ] && has "^AUTOSTART p2000 NAND root" &&
	ok "flash state: no opt-in: the write switch untouched, p2000-statefs not run, the log says so" || bad "flash state default: sw $(sw) $(grep 'SAY state' "$T/out" | tr '\n' '|')"
sfake; stick; : > "$R/mnt/p2000-state-flash.on"; run
[ "$(sw)" = 1 ] && grep -qx "STATEFS up p2000-state 2 p2000-state" "$R/statefs.calls" &&
	has "SAY state: NAND writing switched on for p2000-state only (mtd12; opt-in: p2000-state-flash.on on the stick)" &&
	before "SAY state: NAND writing switched on" "AUTOSTART" &&
	ok "flash state: p2000-state-flash.on on the stick: writing switched on, p2000-statefs up, before the autostart" || bad "flash state .on: sw $(sw) $(grep 'SAY state' "$T/out" | tr '\n' '|')"
sfake; stick; : > "$R/mnt/p2000-state-flash.on"; : > "$R/mnt/p2000-state-flash.off"; run
[ "$(sw)" = N ] && [ ! -e "$R/statefs.calls" ] && has "SAY state: in RAM only (p2000-state-flash.off on the stick)" &&
	ok "flash state: p2000-state-flash.off overrides the stick's .on" || bad "flash state .off over .on"
sfake; mkdir -p "$R/nandimg/etc/openp2000"; : > "$R/nandimg/etc/openp2000/state-flash.enable"; run
[ "$(sw)" = 1 ] && grep -qx "STATEFS up p2000-state 2 p2000-state" "$R/statefs.calls" && has "opt-in: /etc/openp2000/state-flash.enable in the root" &&
	ok "flash state: /etc/openp2000/state-flash.enable in the root image (STATE_FLASH=1): writing on, p2000-statefs up" || bad "flash state root opt-in"
sfake; mkdir -p "$R/nandimg/etc/openp2000"; : > "$R/nandimg/etc/openp2000/state-flash.enable"; stick; : > "$R/mnt/p2000-state-flash.off"; run
[ "$(sw)" = N ] && [ ! -e "$R/statefs.calls" ] && ok "flash state: p2000-state-flash.off overrides the root image's opt-in" || bad "flash state .off over root"
sfake; stick; printf 'switch-only\r\n' > "$R/mnt/p2000-state-flash.on"; run
[ "$(sw)" = 1 ] && [ ! -e "$R/statefs.calls" ] && has "switch-only: nothing attached or formatted" &&
	ok "flash state: .on with 'switch-only': writing on for the blocktest, nothing attached or formatted" || bad "flash state switch-only"
sfake; stick; : > "$R/mnt/p2000-state-flash.on"; rm -f "$R/state_write"; mkdir "$R/state_write"; run
[ ! -e "$R/statefs.calls" ] && has "the NAND driver refused to switch writing on" &&
	ok "flash state: a switch the driver refuses: p2000-statefs not run, RAM only" || bad "flash state refused switch"

# ---- the NAND autostart --------------------------------------------------------------
ID=kid-nand-1
afresh() {
	U=$T/u; rm -rf "$U"; mkdir -p "$U/mods" "$U/ro/usr/lib/p2000-kmod/$ID" "$U/root/etc" "$U/run" "$U/mnt" "$U/etc" "$U/state"
	: > "$U/root/etc/p2000-root"
	echo "$ID" > "$U/etc/p2000-kernel-id"
	d=$U/ro/usr/lib/p2000-kmod/$ID; cp "$U/etc/p2000-kernel-id" "$d/p2000-kernel-id"
	for g in bt i2c audio media; do
		mkdir -p "$U/mods/$g" "$d/$g"; echo "$g-m1.ko" > "$U/mods/$g/load-order.txt"; echo "sums-$g" > "$U/mods/$g/SHA256SUMS"
		cp "$U/mods/$g/load-order.txt" "$U/mods/$g/SHA256SUMS" "$d/$g/"; echo "$g" > "$d/$g/$g-m1.ko"
	done
	mkdir -p "$d/bin" "$d/firmware"
	echo "NAND (UBI volume rootfs on mtd6, read-only)" > "$U/run/root.src"
}
arun() {
	cat > "$T/arun.sh" <<EOF
P2000_NAND_LIB=1 P2000_INSTALL_AUTOSTART="$K/install/p2000-autostart" P2000_AUTOSTART_BASE="$K/initramfs/p2000-autostart" P2000_HYGIENE_LIB="$K/install/stick-hygiene.sh"
ROOT_RO="$U/ro" ROOT_SRC="$U/run/root.src"
. "$K/install/p2000-autostart-nand"
U="$U"
ROOT=\$U/root MODS=\$U/mods STATUS=\$U/run/status LOCK=\$U/run/lock SETTINGS=\$U/mnt/p2000-openmmi.conf UI_BIN=/nonexistent
AUDIO_RC=\$U/run/audio-rc TIMES_LINK=\$U/run/boot-times-link MCU_RC=\$U/run/mcu-rc
CORE_LOG=\$U/root/tmp/livi-core.log LIVI_T=\$U/run/livi-t MEDIA_RC=\$U/run/media-rc
# the shared autostart's background waits (initramfs/autostart-test.sh tests them): 0.3 s per poll
poll_pause() { echo >> "\$U/run/clock"; }
clock_ds() { echo \$((100 + \$(cat "\$U/run/clock" 2>/dev/null | wc -l) * 3)); }
wlan_present() { [ ! -e "\$U/state/nowlan" ]; }
STICK=\$U/mnt KMOD_DIR=\$U/kmod KERNEL_ID=\$U/etc/p2000-kernel-id KMOD_IMGS="\$U/mnt/p2000-modules-nand.sqsh \$U/mnt/p2000-modules.sqsh"
UPDATE_STATUS=\$U/run/update.status MCU_ENABLE=\$U/mnt/p2000-mcu-ready.enable MCU_LOG=\$U/run/mcu.log
rec() { printf '%s\n' "\$*" >> "\$U/trace"; }
now() { echo 1.0; }
pause() { :; }
fb_is_lcd() { :; }
mod_loaded() { [ -e "\$U/state/mod-\$1" ]; }
group_ready() { [ -e "\$U/state/mod-\$1-m1.ko" ]; }
ui_running() { :; }
outer() { :; }
in_root() { rec "ROOT \$*"; }
livi_running() { return 1; }
config_present() { return 1; }
have_passphrase_source() { return 1; }
net_settled() { :; }
running_zimage_id() { :; }
kmod_mounted() { [ -e "\$U/state/mounted" ]; }
kmod_bind() { rec "BIND \${1#\$U/}"; mkdir -p "\$KMOD_DIR" && cp -R "\$1/." "\$KMOD_DIR/" && : > "\$U/state/mounted"; }
kmod_mount_img() { rec "MOUNTIMG \${1##*/}"; [ -d "\$1.d" ] || return 1; mkdir -p "\$KMOD_DIR" && cp -R "\$1.d/." "\$KMOD_DIR/" && : > "\$U/state/mounted"; }
kmod_umount() { rec UMOUNT; rm -rf "\$KMOD_DIR" "\$U/state/mounted"; }
fw_path_set() { rec "FWPATH \${1#\$U/}"; }
kmod_insmod() { rec "INSMOD \${1#\$U/}"; [ -f "\$1" ] || return 1; : > "\$U/state/mod-\${1##*/}"; }
settings() { rec "SETTINGS \${SETTINGS#\$U/}"; }
mcu_ready_send() { rec MCU_SEND; }
main
EOF
	sh "$T/arun.sh" > "$T/aout" 2>&1
}
st() { grep -q -- "$1" "$U/run/status"; }
tr_has() { grep -q -- "$1" "$U/trace"; }
afresh; arun
st "root NAND (UBI volume rootfs on mtd6, read-only)" && st "modules from the root image (usr/lib/p2000-kmod/$ID)" && tr_has "BIND ro/usr/lib/p2000-kmod/$ID" &&
	tr_has "FWPATH kmod/firmware" && tr_has "INSMOD kmod/bt/bt-m1.ko" && tr_has "INSMOD kmod/media/media-m1.ko" && ! tr_has MOUNTIMG &&
	ok "autostart: modules from the root image's usr/lib/p2000-kmod/<id>, status names the root" || bad "autostart root modules: $(tr '\n' '|' < "$U/run/status")"
afresh; echo sums-other > "$U/ro/usr/lib/p2000-kmod/$ID/audio/SHA256SUMS"; mkdir -p "$U/mnt/p2000-modules-nand.sqsh.d"
cp -R "$U/mods/." "$U/mnt/p2000-modules-nand.sqsh.d/"; cp "$U/etc/p2000-kernel-id" "$U/mnt/p2000-modules-nand.sqsh.d/"; : > "$U/mnt/p2000-modules-nand.sqsh"
for g in bt i2c audio media; do echo "$g" > "$U/mnt/p2000-modules-nand.sqsh.d/$g/$g-m1.ko"; done
arun
st "modules from p2000-modules-nand.sqsh ($ID)" && tr_has UMOUNT && tr_has "INSMOD kmod/audio/audio-m1.ko" &&
	ok "autostart: root modules of another build refused, the stick's p2000-modules-nand.sqsh taken" || bad "autostart fallback: $(tr '\n' '|' < "$U/run/status")"
afresh; rm -rf "$U/ro/usr/lib/p2000-kmod"; : > "$U/mnt/p2000-modules.sqsh"; mkdir -p "$U/mnt/p2000-modules.sqsh.d"; echo other-id > "$U/mnt/p2000-modules.sqsh.d/p2000-kernel-id"; arun
st "modules failed (root: no usr/lib/p2000-kmod/$ID; p2000-modules.sqsh built for another kernel: id" && [ -z "$(ls "$U/state" | grep '^mod-')" ] &&
	ok "autostart: no module source of this build: failed, nothing loaded" || bad "autostart none: $(tr '\n' '|' < "$U/run/status")"
afresh; mkdir -p "$U/root/etc/openp2000"; : > "$U/root/etc/openp2000/mcu-ready.enable"
printf '#!/bin/sh\n' > "$U/ro/usr/lib/p2000-kmod/$ID/bin/p2000-mcu-ready"; chmod 755 "$U/ro/usr/lib/p2000-kmod/$ID/bin/p2000-mcu-ready"; arun
st "mcu-ready sent (enabled by /etc/openp2000/mcu-ready.enable in the root)" && [ "$(grep -c MCU_SEND "$U/trace")" = 1 ] &&
	ok "NAND autostart: no stick, the root's /etc/openp2000/mcu-ready.enable sends the ready frame once (tool from the root's module tree)" ||
	bad "NAND autostart mcu root: $(tr '\n' '|' < "$U/run/status")"
afresh; mkdir -p "$U/root/etc/openp2000"; : > "$U/root/etc/openp2000/mcu-ready.enable"; : > "$U/mnt/p2000-mcu-ready.off"
printf '#!/bin/sh\n' > "$U/ro/usr/lib/p2000-kmod/$ID/bin/p2000-mcu-ready"; chmod 755 "$U/ro/usr/lib/p2000-kmod/$ID/bin/p2000-mcu-ready"; arun
st "mcu-ready off (p2000-mcu-ready.off on the stick)" && ! tr_has MCU_SEND &&
	ok "NAND autostart: p2000-mcu-ready.off on the stick keeps the link silent despite the root's flag" || bad "NAND autostart mcu off: $(tr '\n' '|' < "$U/run/status")"
afresh; arun
st "mcu-ready off (no p2000-mcu-ready.enable on the stick, no /etc/openp2000/mcu-ready.enable in the root)" && ! tr_has MCU_SEND &&
	ok "NAND autostart: neither flag: nothing sent" || bad "NAND autostart mcu none: $(tr '\n' '|' < "$U/run/status")"
afresh; arun
tr_has "SETTINGS mnt/p2000-openmmi.conf" && ok "settings: defaults when neither stick nor root image has the file" || bad "settings default: $(cat "$U/trace" | tr '\n' '|')"
afresh; echo CP_HAND=rhd > "$U/root/etc/p2000-openmmi.conf"; arun
tr_has "SETTINGS root/etc/p2000-openmmi.conf" && ok "settings: the root image's etc/p2000-openmmi.conf without a stick file" || bad "settings root"
afresh; echo CP_HAND=rhd > "$U/root/etc/p2000-openmmi.conf"; echo CP_HAND=lhd > "$U/mnt/p2000-openmmi.conf"; arun
tr_has "SETTINGS mnt/p2000-openmmi.conf" && ok "settings: the stick's file wins over the root image's" || bad "settings stick"

# ---- p2000-state save ----------------------------------------------------------------
fake; mkdir -p "$R/newroot/etc" "$R/newroot/var/lib/bluetooth/AA" "$R/newroot/root/.ssh"
echo r > "$R/newroot/etc/p2000-root"; echo k > "$R/newroot/var/lib/bluetooth/AA/info"; echo secret > "$R/newroot/root/.ssh/id"
echo "$R/dev/sda1 $R/mnt vfat ro,relatime 0 0" > "$T/mounts"
cat > "$T/srun.sh" <<EOF
STICK=$R/mnt NEWROOT=$R/newroot TMPDIR=$T P2000_NAND_ROOT_LIB=$K/install/nand-root.sh P2000_HYGIENE_LIB=$K/install/stick-hygiene.sh
export STICK NEWROOT TMPDIR P2000_NAND_ROOT_LIB P2000_HYGIENE_LIB
EOF
sed -e "s#^\. \"\${P2000_HYGIENE_LIB:-/lib/p2000/stick-hygiene.sh}\"#&\nstick_mode() { cat $T/mode; }\nstick_remount() { echo \"REMOUNT \$1\" >> $T/strace; echo \"\$1\" > $T/mode; }\nfat_errors() { return 1; }#" \
	"$K/install/p2000-state" > "$T/p2000-state"
echo ro > "$T/mode"; : > "$T/strace"
(. "$T/srun.sh"; sh "$T/p2000-state" save) > "$T/sout" 2>&1
names=$(tar -tf "$R/mnt/p2000-state.tar" 2>/dev/null | tr '\n' ' ')
case $names in *var/lib/bluetooth/AA/info*) n1=1 ;; *) n1=0 ;; esac
[ "$n1" = 1 ] && ! printf '%s' "$names" | grep -q ssh && [ "$(tr '\n' ' ' < "$T/strace")" = "REMOUNT rw REMOUNT ro " ] && [ "$(cat "$T/mode")" = ro ] &&
	[ ! -e "$R/mnt/p2000-state.tar.new" ] &&
	ok "p2000-state save: only the saved paths, to the stick, read-only stick opened and closed again" || bad "state save: $(cat "$T/sout") [$names]"
cp "$R/mnt/p2000-state.tar" "$T/saved.tar" 2>/dev/null
fake; stick; cp "$T/saved.tar" "$R/mnt/p2000-state.tar" 2>/dev/null; run
[ -f "$R/newroot/var/lib/bluetooth/AA/info" ] && ok "p2000-state: what save writes, the next start restores" || bad "state round trip"
# ---- the cold-start carry from the flash (flash-carry.sh) ---------------------------
# Fake material, random at every run and clearly not keys; never printed by the test.
rnd() { od -An -N12 -tx1 /dev/urandom | tr -d ' \n'; }
HK="FAKE-TEST-HOSTKEY-$(rnd)" CRED="FAKE-TEST-CREDENTIAL-$(rnd)" PASS="fakepass$(rnd)"
OKEY="ssh-ed25519 FAKE-TEST-OWNERKEY-$(rnd) owner" IKEY="ssh-ed25519 FAKE-TEST-IMAGEKEY-$(rnd) image" SEED="FAKE-TEST-SEED-$(rnd)"
# flashfake: the stock state on top of fake(): userdata attached read-only as ubi1
# (mtd7), the stock root (dynamic UBIFS volume) as ubi0, wlan0; trees for the mount stub.
flashfake() {
	mkdir -p "$R/mtd/mtd7" "$R/ubi/ubi1" "$R/ubi/ubi1_0" "$R/net/wlan0" "$R/ud/p2000-ssh/owner-keys" \
		"$R/stock/usr/sbin" "$R/stock/etc/hostapd" "$R/stock/etc/p2000-ssh"
	echo userdata > "$R/mtd/mtd7/name"; echo 0x800 > "$R/mtd/mtd7/flags"
	echo 7 > "$R/ubi/ubi1/mtd_num"; echo 1 > "$R/ubi/ubi1/ro_mode"
	echo userdata > "$R/ubi/ubi1_0/name"; echo dynamic > "$R/ubi/ubi1_0/type"
	echo dynamic > "$R/ubi/ubi0_0/type"	# mtd6 still holds the stock UBIFS root
	echo AA:BB:CC:DD:EE:FF > "$R/net/wlan0/address"
	printf '%s\n' "$HK" > "$R/ud/p2000-ssh/dropbear_ed25519_host_key"
	printf '%s' "$CRED" > "$R/ud/p2000-ssh/owner.credential"
	printf '%s\n' "$OKEY" > "$R/ud/p2000-ssh/owner-keys/authorized_keys"
	for f in seed seed.in-use seed.next; do printf '%s\n' "$SEED" > "$R/ud/p2000-ssh/$f"; done
	printf '\177ELF fake dropbear\n' > "$R/stock/usr/sbin/dropbear"
	printf '%s\n' '# template' ctrl_interface=/var/run/hostapd ssid=carplay_wifi hw_mode=g channel=11 interface=wlan0 driver=nl80211 \
		'' auth_algs=1 wpa=2 "wpa_passphrase=$PASS" wpa_key_mgmt=WPA-PSK rsn_pairwise=CCMP vendor_elements=dd30 > "$R/stock/etc/hostapd/hostapd.conf"
	printf '%s\n' 'start 192.168.43.20' 'interface wlan0' > "$R/stock/etc/udhcpd.conf"
	printf '%s\n' "$IKEY" > "$R/stock/etc/p2000-ssh/authorized_keys"
}
leaks() {	# leaks: which fake secrets reached the output (labels only, never the values)
	grep -qF -- "$HK" "$T/out" && echo host-key; grep -qF -- "$CRED" "$T/out" && echo credential
	grep -qF -- "$PASS" "$T/out" && echo passphrase; grep -qF -- "$SEED" "$T/out" && echo seed
	grep -qF -- "${OKEY#ssh-ed25519 }" "$T/out" && echo owner-key; grep -qF -- "${IKEY#ssh-ed25519 }" "$T/out" && echo image-key
	return 0
}
aplines() {	# every line the stock UI's CarPlay rule and the template must give, exactly once;
	# without a country setting: 2.4 GHz channel 6, no country (research/wifi-country-20261212.md)
	for l in ssid=carplay_eeff preamble=1 hw_mode=g channel=6 dtim_period=1 'ht_capab=[SHORT-GI-20][SHORT-GI-40]' ieee80211n=1 wmm_enabled=1 \
		vendor_elements=DD0800A0400000020023 interface=wlan0 driver=nl80211 ctrl_interface=/var/run/hostapd wpa=2 rsn_pairwise=CCMP; do
		[ "$(grep -cxF "$l" "$1")" = 1 ] || return 1
	done
	[ "$(grep -c '^hw_mode=\|^channel=\|^ht_capab=' "$1")" = 3 ] && ! grep -q '^country_code=\|^ieee80211d=' "$1"
}
mode() { ls -ld "$1" 2>/dev/null | cut -c1-10; }
newc() {	# newc NAME... : a newc archive of dummy entries (as init-test.sh)
	python3 -I -c '
import sys
out = sys.stdout.buffer
def ent(i, name, mode, data):
    n = name.encode() + b"\0"
    h = b"070701" + b"".join(b"%08X" % v for v in (i, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(n), 0))
    out.write(h + n + b"\0" * ((4 - (110 + len(n)) % 4) % 4) + data + b"\0" * ((4 - len(data) % 4) % 4))
for i, a in enumerate(sys.argv[1:], 1):
    ent(i, a.rstrip("/"), 0o40700 if a.endswith("/") else 0o100600, b"" if a.endswith("/") else b"dummy-x\n")
ent(0, "TRAILER!!!", 0, b"")
' "$@"
}
FULLCARRY="carry/ carry/dropbear carry/authorized_keys carry/hostkey carry/hostapd.conf carry/udhcpd.conf carry/wlan0.addr"

fake; flashfake; MAXS=8; run
C=$R/carry
if [ "$(cnt '^NET_UP')" = 1 ] && [ "$(cat "$R/net.status" 2>/dev/null)" = 0 ] &&
   has "SAY no carry archive: reading the unit's flash (userdata, and the stock root or our root image's copy of its files; read-only)" &&
   has "SAY flash carry: SSH identity from userdata, access point (ssid carplay_eeff; passphrase from the template), DHCP and Dropbear from the stock root, read-only; login: owner credential authorized keys" &&
   [ "$(mode "$C")" = drwx------ ] && [ "$(mode "$C/dropbear")" = -rwx------ ] &&
   [ "$(cd "$C" && ls | tr '\n' ' ')" = "authorized_keys dropbear hostapd.conf hostkey owner.credential ssh-provisioned udhcpd.conf wlan0.addr " ] &&
   [ -z "$(cd "$C" && ls -l | sed 1d | grep -v '^-rw-------' | grep -v ' dropbear$')" ]; then
	ok "flash carry: cold start without a stick: /carry built from userdata and the stock root (0700, files 0600, dropbear 0700), net_up once"
else
	bad "flash carry cold start: $(grep -v SLEEP "$T/out" | tr '\n' '|') [$(ls -l "$C" 2>&1 | tr '\n' ' ')]"
fi
[ "$(cat "$C/hostkey")" = "$HK" ] && [ "$(cat "$C/owner.credential")" = "$CRED" ] && [ "$(sed -n 1p "$C/authorized_keys")" = "$OKEY" ] &&
	[ "$(sed -n 2p "$C/authorized_keys")" = "$IKEY" ] && [ "$(cat "$C/wlan0.addr")" = "192.168.43.1 255.255.255.0" ] &&
	cmp -s "$C/dropbear" "$R/stock/usr/sbin/dropbear" && cmp -s "$C/udhcpd.conf" "$R/stock/etc/udhcpd.conf" &&
	! grep -rqF "${SEED%%-[0-9a-f]*}" "$C" && [ ! -e "$C/seed" ] && [ ! -e "$C/p2000-seed" ] &&
	ok "flash carry: host key, owner credential, owner + image keys, Dropbear, DHCP as in userdata/the stock root; no seed carried" ||
	bad "flash carry contents"
H=$C/hostapd.conf
[ "$(grep -c '^wpa_passphrase=' "$H")" = 1 ] && [ "$(sed -n 's/^wpa_passphrase=//p' "$H")" = "$PASS" ] &&
	aplines "$H" && ! grep -q '^ssid=carplay_wifi\|^channel=11\|^vendor_elements=dd30\|^#\|^$\|^bssid=' "$H" &&
	has "SAY wifi country: access point on 2.4 GHz channel 6, 20 MHz, no country set (worldwide domain 00)" &&
	[ "$(tr '\n' ' ' < "$R/run/ap.info")" = "country=00 band=2.4 channel=6 " ] &&
	ok "flash carry: hostapd.conf = the stock template with the stock UI's CarPlay settings (no country set: 2.4 GHz ch 6; ssid carplay_ + wlan0), its passphrase kept" ||
	bad "flash carry hostapd.conf"
[ "$(cnt '^MOUNT -t ubifs')" = 2 ] && [ "$(cnt "^MOUNT -t ubifs -o ro,nosuid,nodev,noexec ubi1:userdata $R/flash/v\$")" = 1 ] &&
	[ "$(cnt "^MOUNT -t ubifs -o ro,nosuid,nodev,noexec ubi0:rootfs $R/flash/v\$")" = 1 ] && [ "$(cnt "^UMOUNT $R/flash/v")" = 2 ] &&
	[ ! -e "$R/flash" ] && [ ! -e "$R/carry.flash" ] &&
	ok "flash carry: two UBIFS mounts, both -o ro (userdata, then the stock root), each unmounted, nothing left mounted or in the work directory" ||
	bad "flash carry mounts: $(grep 'MOUNT' "$T/out" | tr '\n' '|')"
[ -z "$(leaks)" ] && ok "flash carry: none of the fake secrets (host key, credential, passphrase, keys, seed) in the output" || bad "flash carry leaked: $(leaks)"

# the order of the sources
fake; flashfake; mkdir "$R/carry"; run
[ "$(cnt '^NET_UP')" = 1 ] && has "SAY carry archive present" && ! has "MOUNT -t ubifs" && ! has "flash carry:" &&
	ok "flash carry: a kboot carry (initrd) wins: net_up once, the flash not read" || bad "kboot order: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
fake; flashfake; stick; newc $FULLCARRY > "$R/mnt/p2000-carry.cpio"; run
[ "$(cnt '^NET_UP')" = 1 ] && has "SAY carry archive taken from the stick (p2000-carry.cpio)" && ! has "MOUNT -t ubifs" && [ "$(cat "$C/hostkey")" = dummy-x ] &&
	ok "flash carry: p2000-carry.cpio on a stick present at start overrides, the flash not read" || bad "stick override: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
fake; flashfake; stick; run
[ "$(cnt '^NET_UP')" = 1 ] && before "SAY stick .* mounted; boot logs" "SAY no carry archive: reading the unit's flash" && [ "$(cat "$C/hostkey")" = "$HK" ] &&
	ok "flash carry: a stick without p2000-carry.cpio: the flash, after the stick mount" || bad "stick without archive: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
fake; flashfake; LATESTICK=1; MAXS=10; newc $FULLCARRY > "$R/mnt/p2000-carry.cpio"; : > "$R/mnt/p2000-root.sqsh"; run
[ "$(cnt '^NET_UP')" = 1 ] && has "SAY stick .* mounted; boot logs" && ! has "carry archive taken from the stick" && [ "$(cat "$C/hostkey")" = "$HK" ] &&
	ok "flash carry: a stick with p2000-carry.cpio that comes later changes nothing (one network start per boot)" || bad "late stick: $(grep -v SLEEP "$T/out" | tr '\n' '|')"

# refusals: no /carry, no net_up, status none, the work directory gone, no secret printed
frefuse() {	# frefuse NAME EXPECTED-SAY SETUP...
	name=$1 why=$2; shift 2
	fake; flashfake; "$@"; run
	if has "SAY flash carry: $why" && [ ! -e "$R/carry" ] && [ ! -e "$R/carry.flash" ] && ! has NET_UP &&
	   [ "$(cat "$R/net.status" 2>/dev/null)" = none ] && [ -z "$(leaks)" ] && [ "$(cnt '^MOUNT -t ubifs')" = "$(cnt '^UMOUNT .*/flash/v')" ]; then
		ok "flash carry refused: $name ($why)"
	else
		bad "flash carry $name: $(grep -v SLEEP "$T/out" | tr '\n' '|') leaks:$(leaks)"
	fi
}
# userdata without an SSH identity (a unit never provisioned under the stock system,
# or userdata unreadable): the access point all the same, no host key or login in
# /carry, SSH left to /bin/p2000-ssh (off by default; research/ssh-access.md)
fnoid() {	# fnoid NAME EXPECTED-REASON SETUP...
	name=$1 why=$2; shift 2
	fake; flashfake; "$@"; run
	if has "SAY flash carry: no SSH identity from userdata ($why): access point only" && [ -d "$R/carry" ] && [ ! -e "$R/carry/hostkey" ] &&
	   [ -f "$R/carry/hostapd.conf" ] && [ -f "$R/carry/dropbear" ] && [ "$(cnt '^NET_UP')" = 1 ] && [ "$(cat "$R/net.status" 2>/dev/null)" = 0 ] &&
	   has "SAY flash carry: SSH identity from nowhere (none in userdata), access point (ssid carplay_eeff; passphrase from the template)" &&
	   [ ! -e "$R/carry.flash" ] && [ -z "$(leaks)" ] && [ "$(cnt '^MOUNT -t ubifs')" = "$(cnt '^UMOUNT .*/flash/v')" ]; then
		ok "flash carry without an SSH identity: $name: access point, no host key ($why)"
	else
		bad "flash carry no identity $name: $(grep -v SLEEP "$T/out" | tr '\n' '|') leaks:$(leaks)"
	fi
}
fnoid "userdata UBI not read-only" "userdata: ubi1 (userdata) is not read-only: refused" sh -c "echo 0 > $R/ubi/ubi1/ro_mode"
grep -q "MOUNT -t ubifs -o ro,nosuid,nodev,noexec ubi1:" "$T/out" && bad "a UBIFS mount on a writable UBI device" || ok "flash carry: nothing mounted from a UBI device that is not read-only"
fnoid "userdata MTD writeable" "userdata: MTD userdata is writeable: refused" sh -c "echo 0xc00 > $R/mtd/mtd7/flags"
fnoid "userdata not attached" "userdata: UBI did not attach userdata" rm -rf "$R/ubi/ubi1" "$R/ubi/ubi1_0"
fnoid "no userdata partition" "userdata: no MTD partition userdata (NAND driver not registered)" rm -rf "$R/mtd/mtd7"
fnoid "userdata mount fails (journal)" "userdata: read-only UBIFS mount of ubi1:userdata FAILED (nothing was written)" touch "$R/ud.mountfail"
fnoid "no host key" "userdata: no p2000-ssh/dropbear_ed25519_host_key" rm -f "$R/ud/p2000-ssh/dropbear_ed25519_host_key"
[ -f "$R/carry/owner.credential" ] && [ -f "$R/carry/authorized_keys" ] && ok "flash carry: no host key in userdata, its login material still carried (p2000-ssh makes a host key)" || bad "no host key: login lost"
fnoid "host key is a link" "userdata: no p2000-ssh/dropbear_ed25519_host_key" sh -c "rm $R/ud/p2000-ssh/dropbear_ed25519_host_key; ln -s owner.credential $R/ud/p2000-ssh/dropbear_ed25519_host_key"
fnoid "nothing of SSH in userdata (a new unit)" "userdata: no p2000-ssh/dropbear_ed25519_host_key" rm -rf "$R/ud/p2000-ssh" "$R/stock/etc/p2000-ssh"
[ ! -e "$R/carry/owner.credential" ] && [ ! -e "$R/carry/authorized_keys" ] && [ ! -e "$R/carry/ssh-provisioned" ] && has "login: none (Settings > SSH access)" &&
	ok "flash carry: a new unit: access point, no login material at all, not marked provisioned (SSH off until Settings)" || bad "new unit login"
fake; flashfake; rm -rf "$R/ud/p2000-ssh/owner.credential" "$R/ud/p2000-ssh/owner-keys"; run
[ -f "$C/authorized_keys" ] && [ "$(cat "$C/authorized_keys")" = "$IKEY" ] && [ ! -e "$C/ssh-provisioned" ] && [ "$(cnt '^NET_UP')" = 1 ] &&
	ok "flash carry: keys that come with the image alone do not mark the unit provisioned (an image alone starts with SSH off)" || bad "image keys marked provisioned"
fake; flashfake; rm -rf "$R/ud/p2000-ssh/owner.credential" "$R/ud/p2000-ssh/owner-keys" "$R/stock/etc/p2000-ssh"; run
[ -f "$C/hostkey" ] && [ ! -e "$C/owner.credential" ] && [ ! -e "$C/authorized_keys" ] && [ "$(cnt '^NET_UP')" = 1 ] && has "login: none (Settings > SSH access)" &&
	ok "flash carry: a host key but no login material: the access point all the same (was a refusal)" || bad "no login material: $(grep SAY "$T/out" | tr '\n' '|')"
frefuse "our root image in mtd6, the image without the stock files" "stock root: volume rootfs on rootfs is static, not a UBIFS volume; our root image: the root in use has no /usr/share/p2000-stock (a stick p2000-root.sqsh older than the trimmed root?) (the access point template, Dropbear and the DHCP settings are in neither)" sh -c "echo static > $R/ubi/ubi0_0/type"
has "SAY root: NAND" && ok "flash carry: with our root image in mtd6 the NAND root is still used" || bad "no NAND root next to the refused flash carry"
frefuse "stock root mount fails" "stock root: read-only UBIFS mount of ubi0:rootfs FAILED (nothing was written)" touch "$R/stock.mountfail"
frefuse "no Dropbear" "stock root: no usable usr/sbin/dropbear" sh -c "echo '#!/bin/sh' > $R/stock/usr/sbin/dropbear"
frefuse "no access point template" "stock root: no usable etc/hostapd/hostapd.conf (for wlan0)" rm -f "$R/stock/etc/hostapd/hostapd.conf"
frefuse "passphrase unusable" "stock root: the access point template has no usable wpa_passphrase" sed -i.bak "s/^wpa_passphrase=.*/wpa_passphrase=short/" "$R/stock/etc/hostapd/hostapd.conf"
fake; flashfake; WLANWAIT=2; rm -rf "$R/net/wlan0"; MAXS=20; run
has "SAY flash carry: no wlan0 address after 2 s" && [ ! -e "$R/carry" ] && ok "flash carry: gives up without wlan0 (2 s here, 150 s on the unit: the watcher repairs usb1 meanwhile)" || bad "no wlan0: $(grep SAY "$T/out" | tr '\n' '|')"
fake; flashfake; rm -rf "$R/ud/p2000-ssh/owner-keys" "$R/stock/etc/p2000-ssh"; run
[ ! -e "$C/authorized_keys" ] && [ -f "$C/owner.credential" ] && has "login: owner credential\$" && [ "$(cnt '^NET_UP')" = 1 ] &&
	ok "flash carry: owner credential alone is enough (password login, as the unit has today)" || bad "credential only"
fake; flashfake; rm -f "$R/ud/p2000-ssh/owner.credential"; run
[ ! -e "$C/owner.credential" ] && [ -f "$C/authorized_keys" ] && [ -e "$C/ssh-provisioned" ] && has "login: authorized keys\$" &&
	ok "flash carry: owner keys alone are enough, the unit marked provisioned" || bad "keys only"

# ---- our root in NAND: the stock files from our root image (research/stick-free-install.md) ----
# ownfake: mtd6 holds our root image (static volume, used as the NAND root) whose
# usr/share/p2000-stock/ has the fake stock files with a SHA256SUMS, root-only.
ownfake() {	# ownfake [DIR]: the copy in $R/nandimg (default) or another tree
	t=${1:-$R/nandimg}; o=$t/usr/share/p2000-stock
	mkdir -p "$o/usr/sbin" "$o/etc/hostapd"
	cp "$R/stock/usr/sbin/dropbear" "$o/usr/sbin/dropbear"; cp "$R/stock/etc/hostapd/hostapd.conf" "$o/etc/hostapd/hostapd.conf"
	cp "$R/stock/etc/udhcpd.conf" "$o/etc/udhcpd.conf"
	(cd "$o" && find . -type f | sed 's#^\./##' | sort | while read -r f; do echo "$(shasum -a 256 "$f" | cut -c1-64)  $f"; done > "$T/sums" && mv "$T/sums" SHA256SUMS)
	chmod 600 "$o"/SHA256SUMS "$o"/etc/udhcpd.conf "$o"/etc/hostapd/hostapd.conf; chmod 700 "$o/usr/sbin/dropbear"
	find "$o" -type d -exec chmod 700 {} +
}
OWNMSG="DHCP and Dropbear from our root image (usr/share/p2000-stock; stock root: volume rootfs on rootfs is static, not a UBIFS volume), read-only"
fake; flashfake; echo static > "$R/ubi/ubi0_0/type"; rm -rf "$R/stock/etc/p2000-ssh"; ownfake; MAXS=8; run
if [ "$(src)" = "NAND (UBI volume rootfs on mtd6, read-only)" ] && [ "$(cnt '^NET_UP')" = 1 ] && [ "$(cat "$R/net.status" 2>/dev/null)" = 0 ] &&
   has "SAY flash carry: SSH identity from userdata, access point (ssid carplay_eeff; passphrase from the template), $OWNMSG; login: owner credential authorized keys" &&
   before "SAY root: NAND" "SAY no carry archive" && [ "$(cnt '^MOUNT -t ubifs')" = 1 ] && [ "$(cnt "^MOUNT -t ubifs -o ro,nosuid,nodev,noexec ubi1:userdata")" = 1 ] &&
   [ "$(mode "$C")" = drwx------ ] && [ "$(mode "$C/dropbear")" = -rwx------ ] && [ -z "$(cd "$C" && ls -l | sed 1d | grep -v '^-rw-------' | grep -v ' dropbear$')" ] &&
   [ "$(cat "$C/hostkey")" = "$HK" ] && [ "$(cat "$C/owner.credential")" = "$CRED" ] && [ "$(cat "$C/authorized_keys")" = "$OKEY" ] &&
   cmp -s "$C/dropbear" "$R/stock/usr/sbin/dropbear" && cmp -s "$C/udhcpd.conf" "$R/stock/etc/udhcpd.conf" &&
   [ "$(sed -n 's/^wpa_passphrase=//p' "$C/hostapd.conf")" = "$PASS" ] && aplines "$C/hostapd.conf" && [ ! -e "$C/seed" ] && [ -z "$(leaks)" ]; then
	ok "our root in mtd6, no stick: NAND root, then /carry from userdata (identity) and our root's usr/share/p2000-stock (Dropbear, DHCP, AP template): one UBIFS mount (userdata), modes, contents, no secret printed"
else
	bad "own root carry: $(grep -v SLEEP "$T/out" | tr '\n' '|') leaks:$(leaks)"
fi
fake; flashfake; echo static > "$R/ubi/ubi0_0/type"; ownfake; echo "# changed" >> "$R/nandimg/usr/share/p2000-stock/etc/udhcpd.conf"; run
has "SAY flash carry: stock root: volume rootfs on rootfs is static, not a UBIFS volume; our root image: etc/udhcpd.conf does not match /usr/share/p2000-stock/SHA256SUMS" &&
	[ ! -e "$R/carry" ] && [ "$(cat "$R/net.status" 2>/dev/null)" = none ] && [ -z "$(leaks)" ] &&
	ok "our root's copy refused when a file does not match its SHA256SUMS: no /carry, status none" || bad "own sums: $(grep 'flash carry' "$T/out")"
fake; flashfake; echo static > "$R/ubi/ubi0_0/type"; ownfake; ln -sf /etc "$R/nandimg/usr/share/p2000-stock/etc/hostapd/hostapd.conf.l"
rm "$R/nandimg/usr/share/p2000-stock/etc/hostapd/hostapd.conf"; ln -s hostapd.conf.l "$R/nandimg/usr/share/p2000-stock/etc/hostapd/hostapd.conf"; run
has "our root image: no usable etc/hostapd/hostapd.conf (for wlan0)" && [ ! -e "$R/carry" ] &&
	ok "our root's copy: a template that is a link is refused" || bad "own link: $(grep 'flash carry' "$T/out")"
# ---- the project's own templates (rootfs-nand/ap/: no passphrase in any tracked file) ----
# The unit's own access point passphrase: the flash state's wifi/passphrase, else made
# from the kernel RNG (saved there when the flash state is writeable). Never printed.
APT=$K/rootfs-nand/ap
! grep -q '^[[:space:]]*wpa_passphrase\|^[[:space:]]*wpa_psk\|^[[:space:]]*sae_password' "$APT/hostapd.conf" && grep -qx 'interface=wlan0' "$APT/hostapd.conf" &&
	grep -qx 'interface wlan0' "$APT/udhcpd.conf" && grep -qx 'start 192.168.43.20' "$APT/udhcpd.conf" &&
	ok "rootfs-nand/ap: our access point template is for wlan0 and holds no passphrase; our udhcpd.conf serves wlan0 in 192.168.43.0/24" ||
	bad "rootfs-nand/ap templates"
# apfake: our root in mtd6 whose usr/share/p2000-stock holds OUR templates (as a default build)
apfake() {
	fake; flashfake; echo static > "$R/ubi/ubi0_0/type"; rm -rf "$R/stock/etc/p2000-ssh"
	cp "$APT/hostapd.conf" "$R/stock/etc/hostapd/hostapd.conf"; cp "$APT/udhcpd.conf" "$R/stock/etc/udhcpd.conf"; ownfake
}
# stfake: a writeable flash state (as nand-root.sh state_flash_up leaves it), empty
stfake() { mkdir -p "$R/r/state"; echo "ubi2:p2000-state $R/r/state ubifs rw,sync,relatime 0 0" > "$T/fcmounts"; }
appass() { sed -n 's/^wpa_passphrase=//p' "$R/carry/hostapd.conf"; }
apleak() { v=$(appass); [ -n "$v" ] && grep -qF -- "$v" "$T/out"; }	# the made passphrase in the output?
apshape() { [ "$(grep -c '^wpa_passphrase=' "$R/carry/hostapd.conf")" = 1 ] && appass | grep -qx '[a-km-np-z2-9]\{16\}'; }
apfake; MAXS=8; run
if has "access point (ssid carplay_eeff; passphrase from the kernel RNG (new, for this start only: no flash state)), $OWNMSG" &&
   [ "$(cnt '^NET_UP')" = 1 ] && apshape && aplines "$R/carry/hostapd.conf" && cmp -s "$R/carry/udhcpd.conf" "$APT/udhcpd.conf" &&
   ! grep -q '^#\|^$' "$R/carry/hostapd.conf" && ! apleak && [ ! -e "$R/r/state" ] && [ ! -e "$R/carry/ap.pass" ] && [ -z "$(leaks)" ]; then
	ok "our template, no flash state: a passphrase made on the unit (16 of 32 characters) for this start, complete hostapd.conf, nothing printed, nothing written"
else
	bad "own template, no state: $(grep 'flash carry' "$T/out" | sed 's/wpa_passphrase=.*//')"
fi
P1=$(appass)
apfake; MAXS=8; run
[ -n "$P1" ] && apshape && [ "$(appass)" != "$P1" ] && ok "our template, no flash state: another start makes another passphrase" || bad "own template: same passphrase twice without a state"
apfake; stfake; MAXS=8; run
W=$R/r/state/wifi
if has "passphrase from the kernel RNG (new, saved in the flash state))" && apshape && [ "$(mode "$W")" = drwx------ ] && [ "$(mode "$W/passphrase")" = -rw------- ] &&
   [ "$(cat "$W/passphrase")" = "$(appass)" ] && [ ! -e "$W/passphrase.new" ] && [ -z "$(ls "$R/r/state" | grep -v '^wifi$')" ] && ! apleak; then
	ok "our template, writeable flash state: the new passphrase is saved in wifi/passphrase (0600 in 0700, outside root/), not printed"
else
	bad "own template, state save: $(grep 'flash carry' "$T/out" | sed 's/wpa_passphrase=.*//') [$(ls -l "$W" 2>&1 | tr '\n' ' ')]"
fi
P2=$(appass); cp -R "$R/r/state" "$T/keepstate"
apfake; stfake; cp -R "$T/keepstate/wifi" "$R/r/state/wifi"; MAXS=8; run
has "passphrase from the flash state)" && [ -n "$P2" ] && [ "$(appass)" = "$P2" ] && [ "$(cat "$R/r/state/wifi/passphrase")" = "$P2" ] && ! apleak &&
	ok "our template: the next start uses the saved passphrase (the access point keeps its passphrase across starts and flashes)" ||
	bad "own template, state reuse: $(grep 'flash carry' "$T/out" | sed 's/wpa_passphrase=.*//')"
# a passphrase the owner put there (to keep an existing one), also with a read-only or unlisted flash state
apfake; mkdir -p "$R/r/state/wifi"; printf '%s\n' "$PASS" > "$R/r/state/wifi/passphrase"; MAXS=8; run
has "passphrase from the flash state)" && [ "$(appass)" = "$PASS" ] && [ "$(grep -c '^wpa_passphrase=' "$R/carry/hostapd.conf")" = 1 ] && [ -z "$(leaks)" ] &&
	ok "our template: a passphrase placed in the flash state by the owner is used as it is, not printed" ||
	bad "own template, owner passphrase: $(grep 'flash carry' "$T/out" | sed 's/wpa_passphrase=.*//') leaks:$(leaks)"
for badp in short 'bad\001control-characters' "$(printf '%064d' 0)"; do
	apfake; stfake; mkdir -p "$R/r/state/wifi"; printf "$badp\n" > "$R/r/state/wifi/passphrase"; MAXS=8; run
	has "passphrase from the kernel RNG (new, saved in the flash state))" && apshape && [ "$(cat "$R/r/state/wifi/passphrase")" = "$(appass)" ] ||
		{ bad "own template: unusable saved passphrase not replaced"; continue; }
done
ok "our template: an unusable saved passphrase (too short, too long, control characters) is replaced by a new one"
apfake; stfake; mkdir -p "$R/r/state"; ln -s "$R/stock/etc/udhcpd.conf" "$R/r/state/wifi"; MAXS=8; run
has "passphrase from the kernel RNG (new, for this start only: saving it in the flash state FAILED))" && apshape && [ "$(cnt '^NET_UP')" = 1 ] &&
	cmp -s "$R/stock/etc/udhcpd.conf" "$APT/udhcpd.conf" &&
	ok "our template: when saving fails the access point still starts with the new passphrase (this start only), nothing else is overwritten" ||
	bad "own template, save fails: $(grep 'flash carry' "$T/out" | sed 's/wpa_passphrase=.*//')"
# an image built with AP_PASSPHRASE_FILE (a passphrase in its template) wins over the flash state
fake; flashfake; echo static > "$R/ubi/ubi0_0/type"; rm -rf "$R/stock/etc/p2000-ssh"; ownfake; stfake; mkdir -p "$R/r/state/wifi"; echo otherpassphrase1 > "$R/r/state/wifi/passphrase"; MAXS=8; run
has "passphrase from the template)" && [ "$(appass)" = "$PASS" ] && [ "$(cat "$R/r/state/wifi/passphrase")" = otherpassphrase1 ] && [ -z "$(leaks)" ] &&
	ok "a template with its own passphrase (stock root, AP_PASSPHRASE_FILE image) is used as before; the flash state is neither read nor changed" ||
	bad "template passphrase over state: $(grep 'flash carry' "$T/out" | sed 's/wpa_passphrase=.*//')"

# ---- the Wi-Fi country (research/wifi-country-20261212.md) ---------------------------
# ccset VALUE: the owner's setting as the flash state holds it (written by the web
# interface in the root, copied by p2000-state flash-sync)
CCF=root/var/lib/openp2000/wifi-country.conf
ccset() { mkdir -p "$R/r/state/${CCF%/*}"; printf '%s\n' "$1" > "$R/r/state/$CCF"; }
ccband() {	# ccband HW CH [CC]: the band lines of the carry's hostapd.conf, exactly
	h=$R/carry/hostapd.conf
	[ "$(grep -cx "hw_mode=$1" "$h")" = 1 ] && [ "$(grep -cx "channel=$2" "$h")" = 1 ] &&
	[ "$(grep -c '^hw_mode=\|^channel=\|^ht_capab=' "$h")" = 3 ] || return 1
	if [ -n "${3:-}" ]; then [ "$(grep -cx "country_code=$3" "$h")" = 1 ] && [ "$(grep -cx ieee80211d=1 "$h")" = 1 ]
	else ! grep -q '^country_code=\|^ieee80211d=' "$h"; fi
}
apfake; stfake; ccset country=AU; MAXS=8; run
ccband a 36 AU && has "SAY wifi country: access point on 5 GHz channel 36, 20 MHz, country AU" && [ "$(cnt '^NET_UP')" = 1 ] &&
	[ "$(tr '\n' ' ' < "$R/run/ap.info")" = "country=AU band=5 channel=36 " ] && apshape && ! apleak &&
	ok "wifi country AU: 5 GHz channel 36 with country_code=AU and ieee80211d=1 (hostapd sets the regulatory domain); ap.info says so" ||
	bad "country AU: $(grep 'wifi country' "$T/out") [$(grep '^hw_mode\|^channel\|^country' "$R/carry/hostapd.conf" | tr '\n' ' ')]"
for cc in NZ US; do
	apfake; stfake; ccset "country=$cc"; MAXS=8; run
	ccband a 36 "$cc" || bad "country $cc: not 5 GHz channel 36 with country_code=$cc"
done
ok "wifi country NZ, US: 5 GHz channel 36 with their country code"
for cc in DE FR GB CH JP CA NO; do
	apfake; stfake; ccset "country=$cc"; MAXS=8; run
	ccband g 6 "$cc" && has "SAY wifi country: access point on 2.4 GHz channel 6, 20 MHz, country $cc" || bad "country $cc: not 2.4 GHz channel 6 with country_code=$cc"
done
ok "wifi country DE, FR, GB, CH, JP, CA, NO: 2.4 GHz channel 6 with their country code (no power cap possible on rtw88; CA: indoor only)"
# not set, or a value that is not a usable choice: the worldwide default, with the reason in the log
apfake; stfake; ccset country=00; MAXS=8; run
ccband g 6 && has "SAY wifi country: access point on 2.4 GHz channel 6, 20 MHz, no country set (worldwide domain 00)$" &&
	ok "wifi country 00 (set back to not set): 2.4 GHz channel 6, no country code" || bad "country 00: $(grep 'wifi country' "$T/out")"
apfake; stfake; ccset country=ZZ; MAXS=8; run
ccband g 6 && has "SAY wifi country: access point on 2.4 GHz channel 6, 20 MHz, no country set (worldwide domain 00) (no usable row for ZZ in the in-car table)" &&
	ok "wifi country not in the table (ZZ): the worldwide default, the log says why" || bad "country ZZ: $(grep 'wifi country' "$T/out")"
for v in 'country=au' 'country=AUS' 'country=A1' 'country=$(reboot)'; do
	apfake; stfake; ccset "$v"; MAXS=8; run
	ccband g 6 && has "(the setting is not a country code)" || bad "country setting '$v' not refused: $(grep 'wifi country' "$T/out")"
done
ok "wifi country: a malformed setting (lower case, three letters, a digit, shell text) is refused: worldwide default"
apfake; stfake; mkdir -p "$R/r/state/${CCF%/*}"; printf 'country=US\n' > "$T/cclink"; ln -s "$T/cclink" "$R/r/state/$CCF"; MAXS=8; run
ccband g 6 && has "(the setting is not a regular file)" && ok "wifi country: a setting that is a link is not followed" || bad "country link: $(grep 'wifi country' "$T/out")"
apfake; stfake; ccset "country=US$(printf '%0300d' 0)"; MAXS=8; run
ccband g 6 && has "(the setting file is too large)" && ok "wifi country: an oversized setting file is refused" || bad "country large: $(grep 'wifi country' "$T/out")"
# a broken table: a 5 GHz row with a power cap, a DFS channel, no table at all
sed -e 's/^AU|Australia|5|36|-|/AU|Australia|5|36|16|/' -e 's/^US|United States|5|36|/US|United States|5|52|/' "$K/install/wifi-country.tab" > "$T/bad.tab"
# (FCTAB: the table run() gives the flash carry, instead of the repository's)
FCTAB=$T/bad.tab; apfake; stfake; ccset country=AU; MAXS=8; run
ccband g 6 && has "(no usable row for AU in the in-car table)" || bad "country AU with a power cap in the table: $(grep 'wifi country' "$T/out")"
apfake; stfake; ccset country=US; MAXS=8; run
ccband g 6 && has "(no usable row for US in the in-car table)" && ok "wifi country: a table row with a power cap or a DFS channel is refused: worldwide default" ||
	bad "country US with channel 52 in the table: $(grep 'wifi country' "$T/out")"
FCTAB=$T/no-table; apfake; stfake; ccset country=AU; MAXS=8; run; unset FCTAB
ccband g 6 && [ "$(cnt '^NET_UP')" = 1 ] && has "(no usable row for AU in the in-car table; no usable worldwide row in the in-car table)" &&
	ok "wifi country: without the table the access point still starts, 2.4 GHz channel 6" || bad "country no table: $(grep 'wifi country' "$T/out")"
# every source of the carry gets the setting: a kboot carry and a stick's p2000-carry.cpio with 5 GHz lines
fake; flashfake; stfake; ccset country=DE; mkdir -m 700 "$R/carry"
printf '%s\n' interface=wlan0 ssid=x hw_mode=a channel=44 'ht_capab=[HT40+][SHORT-GI-40]' ieee80211ac=1 vht_oper_chwidth=1 country_code=AU ieee80211d=1 \
	"wpa_passphrase=$PASS" > "$R/carry/hostapd.conf"; chmod 600 "$R/carry/hostapd.conf"; run
ccband g 6 DE && ! grep -q '^ieee80211ac=\|^vht_oper_chwidth=\|HT40' "$R/carry/hostapd.conf" && grep -qx ssid=x "$R/carry/hostapd.conf" &&
	[ "$(appass)" = "$PASS" ] && [ "$(mode "$R/carry/hostapd.conf")" = -rw------- ] && ! has "flash carry:" && [ -z "$(leaks)" ] &&
	ok "wifi country: a kboot carry's 5 GHz/HT40/VHT lines are replaced by the setting (DE: 2.4 GHz ch 6), the rest kept, 0600" ||
	bad "country kboot carry: $(grep 'wifi country' "$T/out") [$(grep -v passphrase "$R/carry/hostapd.conf" | tr '\n' ' ')]"
fake; flashfake; mkdir -m 700 "$R/carry"; run
[ "$(cnt '^NET_UP')" = 1 ] && has "SAY wifi country: no hostapd.conf in the carry, nothing to set" &&
	ok "wifi country: a carry without hostapd.conf is left alone, net_up still runs" || bad "country empty carry"
# the round trip: the web interface writes the file in the root, p2000-state flash-sync copies it to
# the flash state, the next start's flash carry reads it, carplay-config.sh describes it to LIVI
apfake; stfake; mkdir -p "$R/newroot/var/lib/openp2000"; printf 'country=US\n' > "$R/newroot/var/lib/openp2000/wifi-country.conf"
echo "ubi2:p2000-state $R/r/state ubifs rw,sync,relatime 0 0" > "$T/smounts"
sed "s#/proc/mounts#$T/smounts#g" "$K/install/p2000-state" > "$T/p2000-state-sync"
(NEWROOT=$R/newroot NAND_STATE_FLASH_DIR=$R/r/state P2000_NAND_ROOT_LIB=$K/install/nand-root.sh P2000_HYGIENE_LIB=$K/install/stick-hygiene.sh \
	sh "$T/p2000-state-sync" flash-sync-once) > "$T/syncout" 2>&1
cp -R "$R/r/state" "$T/ccstate"
apfake; stfake; rm -rf "$R/r/state"; cp -R "$T/ccstate" "$R/r/state"; MAXS=8; run
HOSTAPD_CONFS=$R/carry/hostapd.conf OUT=$T/cc-config.json UI_SETTINGS=$T/none UI_SETTINGS_LOG=$T/ui.log sh "$K/rootfs/outer/carplay-config.sh" > "$T/ccout" 2>&1
if [ "$(cat "$R/r/state/$CCF" 2>/dev/null)" = country=US ] && ccband a 36 US &&
   grep -qx '  "wifiType": "5ghz",' "$T/cc-config.json" && grep -qx '  "wifiChannel": 36,' "$T/cc-config.json" &&
   grep -qx '  "wifiChannelWidth": 20,' "$T/cc-config.json" && grep -qx '  "country": "US",' "$T/cc-config.json" && ! grep -qF -- "$(appass)" "$T/ccout"; then
	ok "wifi country round trip: written in the root, kept in the flash state by flash-sync, read at the next start, LIVI told 5ghz/36/20/US"
else
	bad "country round trip: $(cat "$T/syncout") $(grep 'wifi country' "$T/out") $(cat "$T/ccout" | sed 's/wpa_passphrase.*//')"
fi
apfake; MAXS=8; run
HOSTAPD_CONFS=$R/carry/hostapd.conf OUT=$T/cc-config.json UI_SETTINGS=$T/none UI_SETTINGS_LOG=$T/ui.log sh "$K/rootfs/outer/carplay-config.sh" > /dev/null 2>&1
grep -qx '  "wifiType": "2.4ghz",' "$T/cc-config.json" && grep -qx '  "wifiChannel": 6,' "$T/cc-config.json" &&
	grep -qx '  "wifiChannelWidth": 20,' "$T/cc-config.json" && ! grep -q '"country"' "$T/cc-config.json" &&
	ok "wifi country default: LIVI is told 2.4ghz, channel 6, 20 MHz and no country (what the access point runs)" ||
	bad "country default LIVI config: $(grep wifi "$T/cc-config.json" | tr '\n' ' ')"
# the stock root still in mtd6 wins over a trimmed stick root that has the copy too
fake; flashfake; stick; mkdir -p "$R/stickimg"; ownfake "$R/stickimg"; run
[ "$(src)" = "USB stick p2000-root.sqsh (NAND root not used: volume rootfs is dynamic, not static (stock UBIFS?))" ] &&
	has "Dropbear from the stock root, read-only" && [ "$(cnt '^MOUNT -t ubifs')" = 2 ] && [ "$(cnt '^NET_UP')" = 1 ] &&
	ok "stock root in mtd6 + trimmed root on a stick: the stock root is read (today's path), not the stick root's copy" || bad "stock over stick copy: $(grep 'flash carry' "$T/out")"
fake; flashfake; stick; mkdir -p "$R/stickimg"; ownfake "$R/stickimg"; rm -f "$R/stock/usr/sbin/dropbear"; run
has "SAY flash carry: SSH identity from userdata, access point (ssid carplay_eeff; passphrase from the template), DHCP and Dropbear from our root image (usr/share/p2000-stock; stock root: no usable usr/sbin/dropbear), read-only" &&
	cmp -s "$R/carry/dropbear" "$R/stickimg/usr/share/p2000-stock/usr/sbin/dropbear" &&
	ok "stock root without Dropbear + trimmed stick root: the stick root's copy is used (the stock mount was undone first)" || bad "stock broken, stick copy: $(grep 'flash carry' "$T/out")"
# our root in mtd6 + a stick with the OLD full root (no copy): the NAND root wins, the carry comes from it
fake; flashfake; echo static > "$R/ubi/ubi0_0/type"; rm -rf "$R/stock/etc/p2000-ssh"; ownfake; stick; mkdir -p "$R/stickimg/etc"; run
[ "$(src)" = "NAND (UBI volume rootfs on mtd6, read-only)" ] && ! has STICK_ROOT_UP && [ "$(cnt '^AUTOSTART p2000 NAND root')" = 1 ] &&
	has "$OWNMSG" && [ "$(cnt '^NET_UP')" = 1 ] && before "SAY root: NAND" "SAY no carry archive" &&
	ok "our root in mtd6 + stick with the old full root: NAND root wins (root_up prefers it), its p2000-root.sqsh unused, carry from the NAND root" ||
	bad "own + old stick: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
fake; flashfake; echo static > "$R/ubi/ubi0_0/type"; ownfake; stick; mkdir -p "$R/stickimg/etc"; : > "$R/mnt/p2000-nand-root.off"; run
[ "$(cnt '^AUTOSTART stick')" = 1 ] && has "SAY flash carry: stock root: volume rootfs on rootfs is static, not a UBIFS volume; our root image: the root in use has no /usr/share/p2000-stock" &&
	[ ! -e "$R/carry" ] && [ "$(cat "$R/net.status" 2>/dev/null)" = none ] &&
	ok "our root in mtd6 + old full stick root with p2000-nand-root.off: stick root, no Wi-Fi/SSH (its root has no copy; the reason is logged)" ||
	bad "own + old stick forced: $(grep -v SLEEP "$T/out" | tr '\n' '|')"

# ---- boot logs and the stick wait --------------------------------------------------------
fake; stick; : > "$R/mnt/p2000-diag.on"; run
before "SAY stick: kernel log saved" "SAY root: NAND" && has "SAY logging to" && [ -f "$R/mnt/p2000-diag/run1/started.txt" ] &&
	ok "p2000-diag.on: boot logs written before the root, as before" || bad "diag order: $(grep SAY "$T/out" | tr '\n' '|')"
fake; stick; AUTODONE=0; run
[ "$(cnt '^AUTOSTART p2000 NAND root')" = 1 ] && ! has "SAY stick: kernel log saved" && [ ! -e "$R/mnt/p2000-diag/run1" ] && ! has "SAY init quiet" &&
	ok "no p2000-diag.on, autostart still running: nothing written to the stick, init not quiet yet" || bad "deferred: $(grep SAY "$T/out" | tr '\n' '|')"
fake; stick; run
grep -q 'run started at 5 s, logs saved at' "$R/mnt/p2000-diag/run1/started.txt" 2>/dev/null && [ -f "$R/mnt/p2000-diag/run1/coldboot.txt" ] &&
	before "AUTOSTART p2000 NAND" "SAY stick: first write done" && has "SAY init quiet" &&
	ok "no p2000-diag.on: kmsg.log and coldboot.txt saved once the autostart is done, then init goes quiet" || bad "deferred save: $(grep SAY "$T/out" | tr '\n' '|')"
fake; stick; echo dynamic > "$R/ubi/ubi0_0/type"; STICKROOT=0; run
has "SAY stick: kernel log saved" && ! has AUTOSTART && ok "no root at all: the boot logs are saved at once" || bad "no root logs: $(grep SAY "$T/out" | tr '\n' '|')"
fake; usbstorage; : > "$R/dev/sda"; MAXS=20; run
has "SAY USB disk without a FAT file system init can mount after 3 s: NAND root" && [ "$(cnt '^AUTOSTART p2000 NAND root')" = 1 ] &&
	! has "no stick mounted within 15 s" && before "SAY USB disk without a FAT" "SLEEP 2" &&
	[ "$(sed -n '1,/USB disk without a FAT/p' "$T/out" | grep -c '^SLEEP 0.25$')" -le 18 ] &&
	ok "USB disk without FAT: NAND root after 3 s, not 15" || bad "nofat: $(grep -v SLEEP "$T/out" | tr '\n' '|')"
fake; usbstorage; MAXS=20; run
before "SAY no stick mounted within 15 s" "SLEEP 2" && [ "$(cnt '^SLEEP 0.25$')" -ge 56 ] &&
	ok "waiting for a stick: polled every 0.25 s (init's 2 s pause skipped meanwhile)" || bad "poll: $(cnt '^SLEEP 2$') x 2 s, $(cnt '^SLEEP 0.25$') x 0.25 s"

# ---- quiet, the RAM record on a stick plugged in later (diag.sh) -------------------------
# NAND root, no stick: quiet once the network has a status, not after ~60 rounds (the "init
# quiet at 135 s" of 2026-12-06); then a 5 s poll for a stick instead of one sleep 60
fake; MAXS=30; run
q=$(grep -n -m1 '^SAY init quiet at' "$T/out" | cut -d: -f1)
[ -n "$q" ] && [ "$(sed -n "1,${q}p" "$T/out" | grep -c '^SLEEP 2$')" -le 5 ] && has "^WIFI_WATCH_START" && [ "$(cnt '^WIFI_WATCH_START')" = 1 ] &&
	[ "$(sed -n "$q,\$p" "$T/out" | grep -c '^SLEEP 5$')" -ge 10 ] && ! has '^SLEEP 60$' && grep -q 'init: quiet (network status none)' "$R/diag/events.log" &&
	ok "NAND root without a stick: quiet as soon as the network has a status (no ~2 minute stick wait), then a 5 s stick poll; watcher started once" ||
	bad "quiet: q=$q, 2 s before: $(sed -n "1,${q:-1}p" "$T/out" | grep -c '^SLEEP 2$'), 5 s after: $(sed -n "${q:-1},\$p" "$T/out" | grep -c '^SLEEP 5$'), events: $(tr '\n' '|' < "$R/diag/events.log"), tail: $(grep -v 'SLEEP 0.25' "$T/out" | tail -n 12 | tr '\n' '|')"
# the stick root still needs its stick: without root, quiet only after the ~60 rounds as before
fake; echo dynamic > "$R/ubi/ubi0_0/type"; MAXS=40; run
! has "SAY init quiet" && ok "no root in use: init keeps looking for a stick (no early quiet)" || bad "no root quiet"
# plugged in while quiet (with the cold-start carry from the fake flash: fake secrets in /carry),
# pulled again, a second stick: two records, each masked and complete
fake; flashfake; echo static > "$R/ubi/ubi0_0/type"; rm -rf "$R/stock/etc/p2000-ssh"; ownfake; mkdir -p "$R/logs" "$R/tmp"; printf 'x: wlan0: AP-STA-CONNECTED 12:34:56:78:9a:bc\nx: wpa_passphrase=%s\n' "$PASS" > "$R/logs/hostapd.log"
MAXS=30; SLEEPHOOK="[ \$SLEEPS = 10 ] && : > $R/dev/sda1; [ \$SLEEPS = 14 ] && rm -rf $R/dev/sda1 $R/sys/\"block\"/sda; [ \$SLEEPS = 18 ] && mkdir -p $R/sys/\"block\"/sda/device && echo running > $R/sys/\"block\"/sda/device/state && : > $R/dev/sda1"
# (\"block\": the harness rewrites every /sys/block/ in init's text, this hook included)
run
D1=$R/mnt/p2000-diag/run1 D2=$R/mnt/p2000-diag/run2
dleaks() { for v in "$HK" "$CRED" "$PASS" "$SEED" "${OKEY#ssh-ed25519 }"; do grep -r -q -F -- "$v" "$R/mnt" && echo leak; done; return 0; }
before "SAY init quiet" "plugged in: saving the diagnostic record to p2000-diag/run2" && [ -f "$D1/done.txt" ] && [ -f "$D2/done.txt" ] && [ -f "$D1/summary.txt" ] &&
	[ "$(cnt "^MOUNT -o remount,ro $R/dev/sda1 $R/mnt")" = 2 ] && before "MOUNT -o remount,async $R/dev/sda1" "SAY diag: record saved" && has "^UMOUNT -l $R/mnt" && has "SAY stick $R/dev/sda1 removed; the next stick gets the diagnostic record" &&
	grep -q 'stick read-only now, safe to remove' "$R/run/diag.status" && ! has COLLECT && [ "$(cnt '^AUTOSTART')" = 1 ] &&
	ok "hot plug: record saved to a stick plugged in after the start (stick then read-only), pulled = unmounted, the next one (while quiet) gets run2" ||
	bad "hot plug: $(grep -v 'SLEEP' "$T/out" | grep -v '^#\|^$\|heartbeat\|^  ' | sed -n '/init quiet/,$p' | tr '\n' '|' | cut -c1-2500) [$(ls "$R/mnt/p2000-diag" 2>&1 | tr '\n' ' ')]"
[ -z "$(dleaks)" ] && [ -d "$R/carry" ] && ! ls "$D1" | grep -q -E 'carry|hostapd\.conf|hostkey|credential|config\.json' &&
	! grep -q -r '12:34:56:78:9a:bc' "$R/mnt" && grep -q '<addr>' "$D1/hostapd.log" &&
	ok "hot plug: none of the fake secrets of /carry (host key, credential, passphrase, keys, seed) on the stick; addresses masked" ||
	bad "hot plug leaked: $(dleaks | wc -l) [$(ls "$D1" | tr '\n' ' ')]"

# a stick with p2000-diag.on plugged in later: record saved, the stick stays writable for the log follower
fake; MAXS=12; SLEEPHOOK="[ \$SLEEPS = 6 ] && : > $R/\"mnt\"/p2000-diag.on && : > $R/dev/sda1"; run
has "SAY diag: record saved to $R/dev/sda1 p2000-diag/run1" && has "stick kept writable (p2000-diag.on" && ! has "MOUNT -o remount,ro $R/dev/sda1" &&
	! has "MOUNT -o remount,async" && ok "hot plug with p2000-diag.on: record saved, stick stays writable (-o sync) for the kernel log" ||
	bad "hot plug diag.on: $(grep -v SLEEP "$T/out" | sed -n '/init quiet/,$p' | tr '\n' '|' | cut -c1-900)"

# ---- the update rule for kernel + filesystem (nand_update_hygiene) ------------------------
H=$T/h
hyg() {	# hyg TOKENS-printf ROOTSRC SAME(1/0) ZIMAGE-OK(1/0): result line in $H/res
	rm -rf "$H"; mkdir -p "$H/mnt"
	printf "$1" > "$H/mnt/update"; printf 'zimage ZID\n' > "$H/mnt/zImage"; [ "$4" = 1 ] || printf 'zimage other\n' > "$H/mnt/zImage"
	python3 -I - "$H/mnt/rootfs.img" "$H/blk" "$3" <<'PY'
import os, sys
peb = 131072
sb = b"hsqs" + os.urandom(92)
img = bytearray(b"\xff" * (3 * peb))
img[2 * peb:2 * peb + 4] = b"UBI#"
img[2 * peb + 2048:2 * peb + 2048 + 16] = bytes.fromhex("55424921010200000000000000000000")
img[2 * peb + 4096:2 * peb + 4096 + 96] = sb
open(sys.argv[1], "wb").write(img)
open(sys.argv[2], "wb").write((sb if sys.argv[3] == "1" else b"hsqs" + os.urandom(92)) + b"\0" * 4000)
PY
	(
		STICK=$H/mnt NAND_STICK=$H/mnt
		. "$K/install/stick-hygiene.sh"
		. "$K/install/nand-root.sh"
		STICK=$H/mnt NAND_STICK=$H/mnt
		running_zimage_id() { echo ZID; }
		stick_mode() { echo rw; }
		root_src=$2 nand_blk=$H/blk
		nand_update_hygiene > "$H/res"
	)
}
hyg 'kernel\r\nfilesystem\r\n' nand 1 1
[ "$(cat "$H/res")" = "renamed to update.done (kernel and root flash)" ] && [ ! -e "$H/mnt/update" ] && [ -f "$H/mnt/update.done" ] &&
	ok "update rule: kernel+filesystem renamed once the running zImage and the NAND volume are the stick's" || bad "hyg ok: $(cat "$H/res")"
hyg 'filesystem\nkernel\n' nand 1 1
[ "$(cat "$H/res")" = "renamed to update.done (kernel and root flash)" ] && ok "update rule: token order and line ends do not matter" || bad "hyg order: $(cat "$H/res")"
hyg 'kernel\r\nfilesystem\r\n' nand 0 1
[ "$(cat "$H/res")" = "kept (kernel+filesystem: the NAND volume is not the stick's rootfs.img)" ] && [ -f "$H/mnt/update" ] &&
	ok "update rule: kept when the NAND volume is another build (U-Boot did not write this rootfs.img)" || bad "hyg other vol: $(cat "$H/res")"
hyg 'kernel\r\nfilesystem\r\n' stick 1 1
[ "$(cat "$H/res")" = "kept (kernel+filesystem: the NAND root is not in use)" ] && [ -f "$H/mnt/update" ] &&
	ok "update rule: kept when the root in use is not the NAND root" || bad "hyg stick root: $(cat "$H/res")"
hyg 'kernel\r\nfilesystem\r\n' nand 1 0
[ "$(cat "$H/res")" = "kept (the stick's zImage is not the running kernel)" ] && [ -f "$H/mnt/update" ] &&
	ok "update rule: kept when the stick's zImage is not the running kernel" || bad "hyg zimage: $(cat "$H/res")"
hyg 'kernel\r\nfilesystem\r\nuserdata\r\n' nand 1 1
[ "$(cat "$H/res")" = "kept (not kernel-only)" ] && [ -f "$H/mnt/update" ] &&
	ok "update rule: any other token set goes to stick_hygiene (kept)" || bad "hyg userdata: $(cat "$H/res")"
hyg 'kernel\r\n' nand 1 1
[ "$(cat "$H/res")" = "renamed to update.done" ] && ok "update rule: kernel alone is stick_hygiene's rule, unchanged" || bad "hyg kernel: $(cat "$H/res")"
rm -rf "$H"

echo "nand checks failed: $fails"
exit "$fails"
