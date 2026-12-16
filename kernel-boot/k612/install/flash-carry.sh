# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# flash-carry.sh (NAND-ROOT install kernel, /lib/p2000/flash-carry.sh): the
# carry archive of a cold start, built in RAM from the unit's own flash, read
# only. Sourced by init (install/init-nand.patch) after nand-root.sh; defines
# functions only. research/cold-start-credentials.md (2026-12-06).
#
# A kboot jump passes the carry archive (/carry: k419/carry.sh, built under
# stock). U-Boot passes nothing, so on a cold start this builds the same
# /carry that init's net_up and the autostart's LIVI configuration read:
#
#   from userdata (mtd7, UBI ubi1 volume "userdata", UBIFS), all optional
#   (a unit provisioned under the stock system has them; without them, or
#   without a readable userdata, the access point still comes up and
#   /bin/p2000-ssh keeps SSH off until Settings > SSH access turns it on):
#     hostkey          p2000-ssh/dropbear_ed25519_host_key   (if present)
#     owner.credential p2000-ssh/owner.credential            (if present)
#     authorized_keys  p2000-ssh/owner-keys/authorized_keys  (if present)
#   from the stock root (mtd6, UBI ubi0 volume "rootfs", UBIFS) while mtd6
#   still holds it (none of this is in userdata), otherwise from OUR root
#   image in use (NAND root or the trimmed root on a stick), which carries the
#   project's own files at the same paths under /usr/share/p2000-stock/
#   (rootfs-nand/build.sh: Dropbear from ssh/owner/build.sh, the templates of
#   rootfs-nand/ap/; root-only, with a SHA256SUMS that is checked here. The
#   directory keeps its name: installed kernels look for it;
#   research/stick-free-install.md):
#     dropbear         usr/sbin/dropbear                      (required)
#     hostapd.conf     etc/hostapd/hostapd.conf, the template, with the
#                      CarPlay access point settings applied (below)
#     udhcpd.conf      etc/udhcpd.conf                        (required)
#     authorized_keys  + etc/p2000-ssh/authorized_keys        (if present)
#   the access point passphrase: the template's own wpa_passphrase line if it
#   has one (the stock root's template; an image built with
#   AP_PASSPHRASE_FILE). Our template has none: then per unit, from the flash
#   state (/r/state/wifi/passphrase) or made here from the kernel RNG and
#   saved there (fc_passphrase below). Never in a tracked file, never printed.
#   the band, channel and country: from the owner's Wi-Fi country setting
#     (the flash state's root/var/lib/openp2000/wifi-country.conf, written by
#     the web interface and kept by p2000-state flash-sync) and the in-car
#     table /lib/p2000/wifi-country.tab; no setting: 2.4 GHz channel 6 under
#     the worldwide domain. Applied to every carry before net_up, whatever its
#     source (fc_ap_apply below; research/wifi-country-20261212.md).
#   fixed: wlan0.addr  192.168.43.1 255.255.255.0 (the stock UI's address)
#   ssh-provisioned    empty; only when userdata held an owner credential or
#                      owner keys (the unit had SSH before the Settings page)
#   never: seed, p2000-seed. userdata's p2000-ssh/seed* belong to the stock
#     system's next boot (single use, docs/SSH.md); 6.12 seeds itself.
#
# Read only, three ways: the MTD partitions are not writeable (checked here
# from sysfs) and UBI attached them in read-only mode (ro_mode, checked);
# UBIFS is mounted -o ro (an unclean journal is replayed in RAM, recovery is
# deferred, nothing is written: fs/ubifs/super.c, recovery.c); and init has no
# tool that writes MTD or UBI. Each volume is unmounted again at once.
# Private material: the files go to a 0700 directory in RAM with mode 0600
# (dropbear 0700) and are never printed; the messages name files only.
#
# Order of the sources (init): kboot's /carry, then p2000-carry.cpio on a stick
# present at start (carry_from_stick), then this: userdata always; for the
# rest the stock root in mtd6 if it is one and usable, else our root's copy.
# init (NAND variant) mounts the root before it starts the carry, so the root
# in use is known here (/run/p2000-root.src). init sources this file right
# after the install init's carry_start, so carry_start below replaces it from
# the first call on: it marks the start (/run/p2000-carry.started), and a stick
# mounted later can neither unpack an archive nor start the network again.

# ---- PARAMETERS ---------------------------------------------------------------
FC_UD_MTD=userdata	# MTD partition name, and UBI volume name, of the stock /data
FC_UD_VOL=userdata
FC_ROOT_MTD=rootfs	# the stock root (UBIFS) while mtd6 holds it
FC_ROOT_VOL=rootfs
# Our root's copy of the stock files: the read-only squashfs of the root in use
# (init mounts it at /r/ro, NAND or stick alike), and init's note of that root.
FC_OWN=${FC_OWN:-/r/ro/usr/share/p2000-stock}
FC_ROOT_SRC=${FC_ROOT_SRC:-/run/p2000-root.src}
# The unit's own access point passphrase (only for a template without one):
# the flash state (nand-root.sh state_flash_up, mounted before the carry
# starts), the mount table that shows whether it is there and writeable, the
# kernel RNG, and the alphabet (32 characters, no 0 o 1 l: a byte modulo 32 is
# unbiased; 16 of them are 80 bits).
FC_STATE=${FC_STATE:-/r/state}
FC_MOUNTS=${FC_MOUNTS:-/proc/mounts}
FC_RANDOM=${FC_RANDOM:-/dev/random}
FC_ALPHA=abcdefghijkmnpqrstuvwxyz23456789
FC_ADDR="192.168.43.1 255.255.255.0"
# The stock UI's settings for its CarPlay access point (MsnCoreApp::enableHostApd
# with mode 1): these keys are replaced in the template; ssid is carplay_ + the
# last four hex digits of wlan0's address (stock: of the Bluetooth address). The
# template's own wpa_passphrase line is kept (the stock UI sets the same value:
# research/cold-start-credentials.md, section 2); a template without one gets the
# unit's own (fc_passphrase). The band, channel and country are not here: they
# come from the owner's country setting and the in-car table (fc_ap_apply).
FC_AP_KEYS="ssid preamble hw_mode channel dtim_period ht_capab ieee80211n wmm_enabled bssid vendor_elements"
FC_AP_SET="preamble=1 dtim_period=1 ieee80211n=1 wmm_enabled=1 vendor_elements=DD0800A0400000020023"
# The Wi-Fi country (research/wifi-country-20261212.md): the in-car table, the
# owner's setting (one line "country=XX"; 00 or no file = not set), and a short
# note of what the access point runs, for the web interface (nothing secret).
# The regulatory domain is set by hostapd itself (country_code=, ieee80211d=1):
# its NL80211_CMD_REQ_SET_REG ends in the same regulatory_hint_user() as the
# kernel parameter cfg80211.ieee80211_regdom, which is now "00" (worldwide).
FC_COUNTRY_TAB=${FC_COUNTRY_TAB:-/lib/p2000/wifi-country.tab}
FC_COUNTRY_FILE=${FC_COUNTRY_FILE:-$FC_STATE/root/var/lib/openp2000/wifi-country.conf}
FC_AP_INFO=${FC_AP_INFO:-/run/p2000-ap.info}
# keys of a carry's hostapd.conf that fc_ap_apply replaces (band, channel, width, country)
FC_BAND_KEYS="hw_mode channel ht_capab country_code country3 ieee80211d ieee80211h ieee80211ac vht_oper_chwidth vht_oper_centr_freq_seg0_idx vht_capab"
# How long the access point step waits for wlan0 (its address names the
# network). 150 s: the Wi-Fi watcher (wifi-watch.sh) starts repairing a
# missing wlan0 at 30 s and its USB steps take up to about 25 s each, so the
# carry is still waiting when wlan0 comes back (it was 60 s before 2026-12-06,
# when a late wlan0 meant no access point for the whole run).
FC_WLAN_WAIT_S=${FC_WLAN_WAIT_S:-150}
# Where the kernel's objects appear (the offline harnesses point these elsewhere).
FC_SYS_MTD=${FC_SYS_MTD:-/sys/class/mtd}
FC_SYS_UBI=${FC_SYS_UBI:-/sys/class/ubi}
FC_SYS_NET=${FC_SYS_NET:-/sys/class/net}
FC_MNT=${FC_MNT:-/run/p2000-flash}
FC_WORK=${FC_WORK:-/carry.flash}
FC_OUT=${FC_OUT:-/carry}
FC_STARTED=${FC_STARTED:-/run/p2000-carry.started}
FC_NETSTATUS=${FC_NETSTATUS:-/run/p2000-net.status}
# why the flash carry failed (one line, file names only), for the watcher and the record
FC_WHY=${FC_WHY:-/run/p2000-carry.why}
# ---------------------------------------------------------------------------------

fc_cat() { c=; read -r c 2>/dev/null < "$1"; echo "$c"; }

# fc_ubi MTDNAME VOLNAME: sets fc_dev (ubiN:VOLNAME) for a dynamic volume on a
# READ-ONLY UBI device attached to a NOT WRITEABLE MTD partition, else fc_why.
fc_ubi() {
	fc_dev= m= fl=
	for d in "$FC_SYS_MTD"/mtd[0-9]*; do
		case ${d##*/} in *ro) continue ;; esac
		[ "$(fc_cat "$d/name")" = "$1" ] && { m=${d##*/mtd}; fl=$(fc_cat "$d/flags"); break; }
	done
	[ -n "$m" ] || { fc_why="no MTD partition $1 (NAND driver not registered)"; return 1; }
	case $fl in 0x[0-9a-fA-F]*) ;; *) fc_why="MTD $1: unreadable flags"; return 1 ;; esac
	[ $((fl & 0x400)) -eq 0 ] || { fc_why="MTD $1 is writeable: refused"; return 1; }
	u=
	for d in "$FC_SYS_UBI"/ubi[0-9]*; do
		case ${d##*/} in *_*) continue ;; esac
		[ "$(fc_cat "$d/mtd_num")" = "$m" ] && { u=$d; break; }
	done
	[ -n "$u" ] || { fc_why="UBI did not attach $1"; return 1; }
	[ "$(fc_cat "$u/ro_mode")" = 1 ] || { fc_why="${u##*/} ($1) is not read-only: refused"; return 1; }
	v=
	for d in "$u"_[0-9]*; do
		[ "$(fc_cat "$d/name")" = "$2" ] && { v=$d; break; }
	done
	[ -n "$v" ] || { fc_why="no UBI volume $2 on $1"; return 1; }
	[ "$(fc_cat "$v/type")" = dynamic ] || { fc_why="volume $2 on $1 is $(fc_cat "$v/type"), not a UBIFS volume"; return 1; }
	fc_dev=${u##*/}:$2
}

# fc_mount DEV: UBIFS read-only at $FC_MNT/v; fc_umount undoes it.
fc_mount() {
	mkdir -p "$FC_MNT/v" && chmod 700 "$FC_MNT" &&
		mount -t ubifs -o ro,nosuid,nodev,noexec "$1" "$FC_MNT/v"
}
fc_umount() { umount "$FC_MNT/v" 2>/dev/null; rmdir "$FC_MNT/v" "$FC_MNT" 2>/dev/null; return 0; }

# fc_copy SRC DEST MAXBYTES: SRC (under fc_base: the mount, or our root's copy)
# into the work directory if it is a regular file, not a link, 1..MAXBYTES
# bytes. Nothing is printed.
fc_copy() {
	f=${fc_base:-$FC_MNT/v}/$1
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	n=$(wc -c < "$f" 2>/dev/null) || return 1
	n=$((n))
	[ "$n" -ge 1 ] && [ "$n" -le "$3" ] || return 1
	cat "$f" > "$FC_WORK/$2"
}

fc_fail() { say "flash carry: $1"; echo "$1" > "$FC_WHY"; rm -rf "$FC_WORK"; return 1; }

# fc_take: Dropbear, the access point template, the DHCP settings and the
# image's keys from fc_base into the work directory, checked; else fc_why.
fc_take() {
	rm -f "$FC_WORK/dropbear" "$FC_WORK/ap.template" "$FC_WORK/udhcpd.conf" "$FC_WORK/ak.image"
	fc_copy usr/sbin/dropbear dropbear 4194304; db=$?
	fc_copy etc/hostapd/hostapd.conf ap.template 65536; ap=$?
	fc_copy etc/udhcpd.conf udhcpd.conf 65536; dh=$?
	fc_copy etc/p2000-ssh/authorized_keys ak.image 65536
	[ "$db" = 0 ] && [ "$(dd if="$FC_WORK/dropbear" bs=4 count=1 2>/dev/null)" = "$(printf '\177ELF')" ] ||
		{ fc_why="no usable usr/sbin/dropbear"; return 1; }
	[ "$dh" = 0 ] || { fc_why="no usable etc/udhcpd.conf"; return 1; }
	[ "$ap" = 0 ] && grep -q '^interface=wlan0$' "$FC_WORK/ap.template" ||
		{ fc_why="no usable etc/hostapd/hostapd.conf (for wlan0)"; return 1; }
	# a passphrase in the template must be one hostapd takes (8..63
	# characters); checked without printing it. A template without the line
	# (our own) is fine: fc_passphrase supplies the unit's.
	grep -q '^wpa_passphrase=' "$FC_WORK/ap.template" || return 0
	n=$(sed -n 's/^wpa_passphrase=//p' "$FC_WORK/ap.template" | head -n 1 | tr -d '\r\n' | wc -c); n=$((n))
	[ "$n" -ge 8 ] && [ "$n" -le 63 ] || { fc_why="the access point template has no usable wpa_passphrase"; return 1; }
}

# fc_pass_ok FILE: its first line is 8..63 printable ASCII characters.
fc_pass_ok() {
	n=$(head -n 1 "$1" 2>/dev/null | tr -d '\r\n' | wc -c); n=$((n))
	[ "$n" -ge 8 ] && [ "$n" -le 63 ] || return 1
	[ -z "$(head -n 1 "$1" | tr -d '\r\n' | tr -d ' -~')" ]
}

# fc_passphrase: the access point passphrase of a template that has none, into
# $FC_WORK/ap.pass (one line, no newline). Per unit, never in an image: the
# flash state's wifi/passphrase (0600 in a 0700 directory, outside
# $FC_STATE/root, so never bound or copied into the Debian root) if it holds a
# usable one; else 16 characters from the kernel RNG, saved there. Without a
# writeable flash state the new one lasts for this start only (LIVI hands SSID
# and passphrase to the phone at each CarPlay start). To keep an existing
# passphrase, put it into that file once, or build the image with
# AP_PASSPHRASE_FILE (rootfs-nand/build.sh). Never printed; fc_pass_from names
# the source.
fc_passphrase() {
	fc_pass_from= pf=$FC_STATE/wifi/passphrase
	if [ -f "$pf" ] && [ ! -L "$pf" ] && fc_pass_ok "$pf"; then
		head -n 1 "$pf" | tr -d '\r\n' > "$FC_WORK/ap.pass"
		fc_pass_from="the flash state"
		return 0
	fi
	dd if="$FC_RANDOM" bs=16 count=1 2>/dev/null | od -An -v -tu1 |
		awk -v a="$FC_ALPHA" '{ for (i = 1; i <= NF; i++) s = s substr(a, $i % length(a) + 1, 1) } END { printf "%s", s }' > "$FC_WORK/ap.pass"
	n=$(wc -c < "$FC_WORK/ap.pass"); n=$((n))
	[ "$n" = 16 ] || { rm -f "$FC_WORK/ap.pass"; fc_why="reading the kernel RNG for the access point passphrase FAILED"; return 1; }
	if grep -q " $FC_STATE ubifs rw" "$FC_MOUNTS" 2>/dev/null && [ -d "$FC_STATE" ]; then
		if { [ -d "$FC_STATE/wifi" ] || mkdir -m 700 "$FC_STATE/wifi"; } && chmod 700 "$FC_STATE/wifi" &&
			cat "$FC_WORK/ap.pass" > "$pf.new" && chmod 600 "$pf.new" && sync && mv -f "$pf.new" "$pf" && sync; then
			fc_pass_from="the kernel RNG (new, saved in the flash state)"
		else
			rm -f "$pf.new"
			fc_pass_from="the kernel RNG (new, for this start only: saving it in the flash state FAILED)"
		fi
	else
		fc_pass_from="the kernel RNG (new, for this start only: no flash state)"
	fi
}

# fc_stock: fc_take from the stock root in mtd6 (UBIFS, mounted read-only).
fc_stock() {
	fc_base=
	fc_ubi "$FC_ROOT_MTD" "$FC_ROOT_VOL" || return 1
	fc_mount "$fc_dev" || { fc_umount; fc_why="read-only UBIFS mount of $fc_dev FAILED (nothing was written)"; return 1; }
	fc_take; r=$?
	fc_umount
	return $r
}

# fc_own: fc_take from our root image's copy (the root in use, read-only), each
# copied file checked against the copy's SHA256SUMS.
fc_own() {
	[ -s "$FC_ROOT_SRC" ] || { fc_why="no root file system in use"; return 1; }
	[ -d "$FC_OWN" ] && [ ! -L "$FC_OWN" ] && [ -f "$FC_OWN/SHA256SUMS" ] ||
		{ fc_why="the root in use has no /usr/share/p2000-stock (a stick p2000-root.sqsh older than the trimmed root?)"; return 1; }
	fc_base=$FC_OWN
	fc_take; r=$?
	fc_base=
	[ "$r" = 0 ] || return 1
	for kv in dropbear=usr/sbin/dropbear ap.template=etc/hostapd/hostapd.conf udhcpd.conf=etc/udhcpd.conf ak.image=etc/p2000-ssh/authorized_keys; do
		w=${kv%%=*} p=${kv#*=}
		[ -f "$FC_WORK/$w" ] || continue
		want=$(sed -n "s#^\([0-9a-f]\{64\}\)  $p\$#\1#p" "$FC_OWN/SHA256SUMS" | head -n 1)
		got=$(sha256sum "$FC_WORK/$w" | cut -c1-64)
		[ -n "$want" ] && [ "$want" = "$got" ] || { fc_why="$p does not match /usr/share/p2000-stock/SHA256SUMS"; return 1; }
	done
}

# fc_build: the body of flash_carry (runs in a subshell with umask 077).
fc_build() {
	rm -rf "$FC_WORK" && mkdir -m 700 "$FC_WORK" || { say "flash carry: cannot create the RAM directory"; return 1; }
	# 1. userdata: the SSH identity and login of a unit provisioned under the
	# stock system, if there is one. Optional since SSH access became a
	# Settings page (/bin/p2000-ssh, research/ssh-access.md): without it the
	# access point still comes up, SSH stays off until the user turns it on
	# (the host key is then made on the unit and kept in the flash state).
	s=p2000-ssh ud=
	if ! fc_ubi "$FC_UD_MTD" "$FC_UD_VOL"; then
		ud="userdata: $fc_why"
	elif ! fc_mount "$fc_dev"; then
		fc_umount; ud="userdata: read-only UBIFS mount of $fc_dev FAILED (nothing was written)"
	else
		fc_copy $s/dropbear_ed25519_host_key hostkey 16384 || ud="userdata: no $s/dropbear_ed25519_host_key"
		fc_copy $s/owner.credential owner.credential 4096
		fc_copy $s/owner-keys/authorized_keys ak.owner 65536
		fc_umount
	fi
	[ -z "$ud" ] || say "flash carry: no SSH identity from userdata ($ud): access point only; SSH as Settings > SSH access says"
	# 2. Dropbear, the access point template, DHCP: the stock root in mtd6 if it
	# is one and usable (today's path), else our root image's copy.
	if fc_stock; then
		from="the stock root"
	else
		sw=$fc_why
		rm -f "$FC_WORK/dropbear" "$FC_WORK/ap.template" "$FC_WORK/udhcpd.conf" "$FC_WORK/ak.image"
		fc_own || fc_fail "stock root: $sw; our root image: $fc_why (the access point template, Dropbear and the DHCP settings are in neither)" || return 1
		from="our root image (usr/share/p2000-stock; stock root: $sw)"
	fi
	# 3. login material, as k419/carry.sh: owner keys, then the image's keys.
	# ssh-provisioned marks a unit whose OWN userdata holds an SSH login (owner
	# credential or keys): /bin/p2000-ssh keeps SSH on for it until the user
	# chooses (its legacy rule). Keys that come with an image never count.
	if [ -f "$FC_WORK/owner.credential" ] || [ -s "$FC_WORK/ak.owner" ]; then : > "$FC_WORK/ssh-provisioned"; fi
	: > "$FC_WORK/authorized_keys"
	for k in ak.owner ak.image; do
		[ -f "$FC_WORK/$k" ] && cat "$FC_WORK/$k" >> "$FC_WORK/authorized_keys"
		rm -f "$FC_WORK/$k"
	done
	[ -s "$FC_WORK/authorized_keys" ] || rm -f "$FC_WORK/authorized_keys"
	# (no login material is no longer a failure: /bin/p2000-ssh keeps SSH off)
	# 4. the access point (a passphrase in the template was checked by
	# fc_take; a template without one gets the unit's own)
	i=0
	while [ ! -r "$FC_SYS_NET/wlan0/address" ] && [ "$i" -lt "$FC_WLAN_WAIT_S" ]; do sleep 1; i=$((i + 1)); done
	mac=$(fc_cat "$FC_SYS_NET/wlan0/address")
	sfx=$(printf '%s' "$mac" | tr -d ':' | tr 'A-F' 'a-f')
	case $sfx in [0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) sfx=${sfx#????????} ;;
	*) fc_fail "no wlan0 address after $FC_WLAN_WAIT_S s (Wi-Fi driver not attached)"; return 1 ;; esac
	pass="the template"
	if ! grep -q '^wpa_passphrase=' "$FC_WORK/ap.template"; then
		fc_passphrase || { fc_fail "$fc_why"; return 1; }
		pass=$fc_pass_from
	fi
	re=
	for k in $FC_AP_KEYS; do re="$re${re:+|}$k"; done
	{
		grep -v -E '^[[:space:]]*(#|$)' "$FC_WORK/ap.template" | grep -v -E "^($re)="
		echo "ssid=carplay_$sfx"
		for kv in $FC_AP_SET; do echo "$kv"; done
		# band, channel, country (carry_start's fc_ap_apply sets the same again
		# and logs it; here so that the file is complete by itself)
		fc_ap_band; printf '%s\n' "$fc_ap_lines"
		[ ! -f "$FC_WORK/ap.pass" ] || { printf 'wpa_passphrase='; cat "$FC_WORK/ap.pass"; echo; }
	} > "$FC_WORK/hostapd.conf"
	rm -f "$FC_WORK/ap.template" "$FC_WORK/ap.pass"
	echo "$FC_ADDR" > "$FC_WORK/wlan0.addr"
	[ ! -e "$FC_OUT" ] || fc_fail "$FC_OUT appeared meanwhile: kept, nothing added" || return 1
	chmod 600 "$FC_WORK"/* && chmod 700 "$FC_WORK/dropbear" && mv "$FC_WORK" "$FC_OUT" ||
		fc_fail "cannot move the material into $FC_OUT" || return 1
	say "flash carry: SSH identity from $([ -f "$FC_OUT/hostkey" ] && echo userdata || echo 'nowhere (none in userdata)'), access point (ssid carplay_$sfx; passphrase from $pass), DHCP and Dropbear from $from, read-only; login:$([ -f "$FC_OUT/owner.credential" ] && echo ' owner credential')$([ -f "$FC_OUT/authorized_keys" ] && echo ' authorized keys')$([ -f "$FC_OUT/owner.credential" ] || [ -f "$FC_OUT/authorized_keys" ] || echo ' none (Settings > SSH access)')"
}

flash_carry() { ( umask 077; fc_build ); }

# ---- the Wi-Fi country (research/wifi-country-20261212.md) -------------------------
# fc_country: fc_cc = the owner's choice from $FC_COUNTRY_FILE: its first
# "country=" line if the file is a regular file (not a link) of at most 256
# bytes and the value is two capital letters; 00 otherwise (not set). fc_cc_why
# says why a file that is there was not used.
fc_country() {
	fc_cc=00 fc_cc_why=
	f=$FC_COUNTRY_FILE
	[ -e "$f" ] || [ -L "$f" ] || return 0
	if [ -L "$f" ] || [ ! -f "$f" ]; then fc_cc_why="the setting is not a regular file"; return 0; fi
	n=$(wc -c < "$f" 2>/dev/null) || n=999
	n=$((n))
	[ "$n" -le 256 ] || { fc_cc_why="the setting file is too large"; return 0; }
	v=$(sed -n 's/^country=//p' "$f" | head -n 1 | tr -d '\r')
	case $v in
	'' | 00) ;;
	[A-Z][A-Z]) fc_cc=$v ;;
	*) fc_cc_why="the setting is not a country code" ;;
	esac
}

# fc_row CC: the in-car table's row for CC, checked: fc_name fc_band fc_chan.
# Accepted only band 2.4 with channel 1, 6 or 11, or band 5 with channel 36,
# and cap "-" (rtw88 cannot hold a power cap: the table's header). Else 1.
fc_row() {
	fc_name= fc_band= fc_chan=
	[ -f "$FC_COUNTRY_TAB" ] || return 1
	r=$(awk -F'|' -v c="$1" '/^[[:space:]]*(#|$)/ { next } $1 == c { print $2 "|" $3 "|" $4 "|" $5; exit }' "$FC_COUNTRY_TAB" 2>/dev/null)
	[ -n "$r" ] || return 1
	nm=${r%%|*}; r=${r#*|}
	b=${r%%|*}; r=${r#*|}
	ch=${r%%|*}; cap=${r#*|}
	[ "$cap" = - ] || return 1
	case $b:$ch in 2.4:1 | 2.4:6 | 2.4:11 | 5:36) ;; *) return 1 ;; esac
	fc_name=$nm fc_band=$b fc_chan=$ch
}

# fc_ap_band: the access point's band settings for the owner's choice:
# fc_ap_lines (hostapd lines), fc_ap_desc (for the log), fc_ap_cc (the country
# in use, 00 = worldwide). A country without a usable row gets the 00 row;
# without a usable 00 row (no table), 2.4 GHz channel 6 all the same.
fc_ap_band() {
	fc_country
	fc_ap_cc=$fc_cc fc_ap_why=$fc_cc_why
	if [ "$fc_ap_cc" != 00 ] && ! fc_row "$fc_ap_cc"; then
		fc_ap_why="no usable row for $fc_ap_cc in the in-car table"
		fc_ap_cc=00
	fi
	if [ "$fc_ap_cc" = 00 ] && ! fc_row 00; then
		fc_band=2.4 fc_chan=6
		fc_ap_why="${fc_ap_why:+$fc_ap_why; }no usable worldwide row in the in-car table"
	fi
	if [ "$fc_band" = 5 ]; then fc_ap_lines="hw_mode=a"; else fc_ap_lines="hw_mode=g"; fi
	fc_ap_lines="$fc_ap_lines
channel=$fc_chan
ht_capab=[SHORT-GI-20][SHORT-GI-40]"
	if [ "$fc_ap_cc" = 00 ]; then
		fc_ap_desc="$fc_band GHz channel $fc_chan, 20 MHz, no country set (worldwide domain 00)"
	else
		fc_ap_lines="$fc_ap_lines
country_code=$fc_ap_cc
ieee80211d=1"
		fc_ap_desc="$fc_band GHz channel $fc_chan, 20 MHz, country $fc_ap_cc"
	fi
	[ -z "$fc_ap_why" ] || fc_ap_desc="$fc_ap_desc ($fc_ap_why)"
}

# fc_ap_apply: the band settings into the carry's hostapd.conf ($FC_OUT), for
# every source of the carry (kboot, a stick's p2000-carry.cpio, the flash
# carry): the keys of FC_BAND_KEYS are dropped and fc_ap_band's lines added,
# through a 0600 file in the same directory. $FC_AP_INFO (country, band,
# channel; nothing secret) tells the web interface what runs.
fc_ap_apply() {
	h=$FC_OUT/hostapd.conf
	[ -f "$h" ] && [ ! -L "$h" ] || { say "wifi country: no hostapd.conf in the carry, nothing to set"; return 0; }
	fc_ap_band
	re=
	for k in $FC_BAND_KEYS; do re="$re${re:+|}$k"; done
	if (umask 077; { grep -v -E "^[[:space:]]*($re)=" "$h"; printf '%s\n' "$fc_ap_lines"; } > "$h.new") && mv -f "$h.new" "$h"; then
		printf 'country=%s\nband=%s\nchannel=%s\n' "$fc_ap_cc" "$fc_band" "$fc_chan" > "$FC_AP_INFO" 2>/dev/null
		say "wifi country: access point on $fc_ap_desc"
	else
		rm -f "$h.new"
		say "wifi country: rewriting hostapd.conf FAILED; it is used as it is"
	fi
	return 0
}

# carry_start (replaces the install init's): /carry from kboot or the stick if
# it is there, else this; at most once per boot.
carry_start() {
	[ -e "$FC_STARTED" ] && return 0
	: > "$FC_STARTED"
	if [ -d "$FC_OUT" ]; then
		say "carry archive present: bringing up Wi-Fi and SSH"
		(fc_ap_apply; net_up; echo "$?" > "$FC_NETSTATUS") &
	else
		say "no carry archive: reading the unit's flash (userdata, and the stock root or our root image's copy of its files; read-only)"
		(if flash_carry; then fc_ap_apply; net_up; echo "$?" > "$FC_NETSTATUS"; else echo none > "$FC_NETSTATUS"; fi) &
	fi
}

# carry_tick: from init's main loop. Starts carry_start once no stick that
# could hold p2000-carry.cpio is still expected (nand-root.sh's wait).
carry_tick() {
	[ -e "$FC_STARTED" ] && return 0
	[ -f "$FC_NETSTATUS" ] && return 0
	[ -z "$dir" ] && [ -n "$nand_deadline" ] && return 0
	carry_start
}
