#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# ssh-access-test.sh K612_DIR [DROPBEAR_TARBALL] - offline checks of SSH
# access as a Settings page (install/p2000-ssh, install/p2000-sshkey.c;
# research/ssh-access.md), in the build image p2000-k419:0.3 with its own
# throwaway state (nothing of a unit, no real key, password or seed):
#
#   docker run --rm -v "$PWD":/w -v p2000-k612-src:/s:ro -w /w p2000-k419:0.3 \
#     sh kernel-boot/k612/install/ssh-access-test.sh /w/kernel-boot/k612 [/db/dropbear-2026.94.tar.bz2]
#   from the repository root (ssh/owner is read for the end-to-end part);
#   for that part also -v <checkout>/ssh/build/sources:/db:ro (the pinned,
#   ignored source download of ssh/build-dropbear.sh). Without /s the ARM
#   build of p2000-sshkey is skipped.
#
# 1. p2000-sshkey built for the host and for the unit (ARM, nolibc, when the
#    kernel source volume is mounted at /s) and checked against openssl.
# 2. p2000-ssh under the unit's own BusyBox (the static ARM build the
#    initramfs gets, /opt/busybox-armel) with a stub Dropbear: the default
#    is off; on refused without a password; newpass; on; a restart keeps the
#    choice, the hash and the host key; a new password replaces the old one
#    at once; off; the stick switches p2000-ssh.on / .off; a unit provisioned
#    before the page (legacy credential and keys); no flash state; a damaged
#    saved host key; the watcher's ensure; the fixed interface; and no
#    password, hash or private key in any log, status or trace.
# 3. With DROPBEAR_TARBALL: Dropbear and dbclient built from the pinned
#    source with ssh/owner/dropbear-owner.patch (the owner build's password
#    store), real logins over 127.0.0.1 with a strict known_hosts made from
#    the key p2000-ssh reports: password, wrong password, a new password
#    (old one refused without a restart), key login, host key stable across
#    a restart, refused after off.
# Prints "ok:"/"FAIL:" lines; exit status = number of failures.
set -u
export LC_ALL=C
K=$1 TB=${2:-}
T=$(mktemp -d) || exit 1
fails=0
ok() { echo "ok: ssh: $*"; }
bad() { echo "FAIL: ssh: $*"; fails=$((fails + 1)); }
pids_of() {	# processes whose program is $1 (no ps in the image)
	for d in /proc/[0-9]*; do
		[ "$(tr '\0' '\n' < "$d/cmdline" 2>/dev/null | head -n 1)" = "$1" ] && echo "${d#/proc/}"
	done
}
cleanup() {
	for f in "$T"/varrun/dropbear.pid "$T"/stubpids; do [ -f "$f" ] && kill $(cat "$f") 2>/dev/null; done
	for p in $(pids_of "$T/carry/dropbear"); do kill "$p" 2>/dev/null; done
	rm -rf "$T" /data/p2000-ssh
}
trap cleanup EXIT

# ---- 1. the key tool ----------------------------------------------------------------------
MC=$K/ota/monocypher
gcc -std=gnu11 -O2 -Wall -Wextra -Werror -I "$K/ota" -o "$T/p2000-sshkey" "$K/install/p2000-sshkey.c" "$MC/monocypher.c" "$MC/monocypher-ed25519.c" ||
	{ echo "FAIL: ssh: p2000-sshkey does not build"; exit 1; }
NL=/s/linux-6.12.118/tools/include/nolibc
if [ -d "$NL" ]; then
	arm-linux-gnueabihf-gcc -Os -static -nostdlib -fno-asynchronous-unwind-tables -fno-ident -ffunction-sections -fdata-sections \
		-Wl,--gc-sections -Wall -Wextra -Werror -I "$K/ota/nolibc-shim" -I "$K/ota" -I "$NL" -include "$NL/nolibc.h" -DP2000_NOLIBC \
		-o "$T/p2000-sshkey-arm" "$K/install/p2000-sshkey.c" "$MC/monocypher.c" "$MC/monocypher-ed25519.c" -lgcc &&
		arm-linux-gnueabihf-strip "$T/p2000-sshkey-arm" &&
		ok "p2000-sshkey for the unit: static ARM, nolibc, $(wc -c < "$T/p2000-sshkey-arm") bytes" || bad "p2000-sshkey (ARM, nolibc) does not build"
	# the unit's binary where this container runs ARM code
	"$T/p2000-sshkey-arm" > /dev/null 2>&1; [ $? = 2 ] && cp "$T/p2000-sshkey-arm" "$T/p2000-sshkey"
else
	echo "note: no kernel source at /s (-v p2000-k612-src:/s:ro): the ARM build is not checked"
fi
(umask 077; cd "$T" && ./p2000-sshkey gen k1)
pubkey() { python3 -I -c '
import sys; d = open(sys.argv[1], "rb").read()
assert len(d) == 83 and d[:19] == bytes.fromhex("0000000b7373682d6564323535313900000040")
sys.stdout.write(d[51:83].hex())' "$1"; }
seedpub() { python3 -I -c '
import sys, subprocess; d = open(sys.argv[1], "rb").read()
der = bytes.fromhex("302e020100300506032b657004220420") + d[19:51]
out = subprocess.run(["openssl", "pkey", "-inform", "DER", "-pubout", "-outform", "DER"], input=der, capture_output=True).stdout
sys.stdout.write(out[-32:].hex())' "$1"; }
[ "$(ls -l "$T/k1" | cut -c1-10)" = -rw------- ] && [ "$(wc -c < "$T/k1")" = 83 ] && [ "$(pubkey "$T/k1")" = "$(seedpub "$T/k1")" ] &&
	"$T/p2000-sshkey" check "$T/k1" && ok "p2000-sshkey gen: an 83-byte Dropbear Ed25519 key, 0600, public half = openssl's from the seed" || bad "p2000-sshkey gen"
"$T/p2000-sshkey" gen "$T/k1" 2> /dev/null; r1=$?
cp "$T/k1" "$T/k2"; printf '\001' | dd of="$T/k2" bs=1 seek=82 conv=notrunc 2> /dev/null
"$T/p2000-sshkey" check "$T/k2" 2> /dev/null; r2=$?
"$T/p2000-sshkey" 2> /dev/null; r3=$?
[ "$r1" = 1 ] && [ "$r2" = 3 ] && [ "$r3" = 2 ] && ok "p2000-sshkey: never overwrites a key (exit 1), refuses a damaged one (3), usage (2)" || bad "p2000-sshkey refusals $r1 $r2 $r3"
"$T/p2000-sshkey" gen "$T/k3"; [ "$(pubkey "$T/k1")" != "$(pubkey "$T/k3")" ] && ok "p2000-sshkey: two keys differ" || bad "p2000-sshkey: same key twice"

# ---- 2. the helper under the unit's BusyBox -------------------------------------------------
BB=/opt/busybox-armel/bin/busybox
mkdir -p "$T/bb" && "$BB" --install -s "$T/bb" 2> /dev/null && [ -x "$T/bb/mkpasswd" ] ||
	{ echo "FAIL: ssh: the unit's BusyBox ($BB) cannot run here"; exit 1; }
# The fingerprint as ssh-keygen -l prints it, computed independently of the helper.
fpr() { python3 -I -c '
import sys, hashlib, base64; d = open(sys.argv[1], "rb").read()
blob = b"\0\0\0\x0bssh-ed25519\0\0\0\x20" + d[51:83]
print("SHA256:" + base64.b64encode(hashlib.sha256(blob).digest()).decode().rstrip("="))' "$1"; }
khline() { python3 -I -c '
import sys, base64; d = open(sys.argv[1], "rb").read()
print(sys.argv[2] + " ssh-ed25519 " + base64.b64encode(b"\0\0\0\x0bssh-ed25519\0\0\0\x20" + d[51:83]).decode())' "$1" "$2"; }
cryptok() { python3 -I -W ignore -c '
import sys, crypt; pw, h = sys.argv[1], sys.argv[2]
sys.exit(0 if crypt.crypt(pw, h) == h else 1)' "$1" "$2"; }

# the stub Dropbear: records its arguments, runs a sleeper as the listener;
# "owner.credential" in it marks a password-capable (owner) build
mkdir -p "$T/stub"
cat > "$T/stub/dropbear" <<EOF
#!/bin/sh
# owner.credential
echo "DROPBEAR \$*" >> "$T/trace"
while [ \$# -gt 0 ]; do [ "\$1" = -P ] && pf=\$2; shift; done
sleep 1000 > /dev/null 2>&1 &
echo \$! > "\$pf"; echo \$! >> "$T/stubpids"
EOF
chmod 755 "$T/stub/dropbear"
DATA=$T/data/p2000-ssh
world() {	# a fresh unit: no SSH in userdata, the flash state mounted
	rm -rf "$T/state" "$T/run" "$T/data" "$T/home" "$T/varrun" "$T/logs" "$T/mnt" "$T/carry" "$T/kmsg" "$T/trace"
	mkdir -p "$T/state" "$T/run" "$T/data" "$T/home" "$T/varrun" "$T/logs" "$T/mnt" "$T/carry"
	chmod 700 "$T/carry"
	cp "$T/stub/dropbear" "$T/carry/dropbear"
	echo "192.168.43.1 255.255.255.0" > "$T/carry/wlan0.addr"
	echo "ubi2:p2000-state $T/state ubifs rw,sync,relatime 0 0" > "$T/mounts"
	: > "$T/kmsg"; : > "$T/trace"
}
restart() {	# what a power cycle keeps: the flash state and the carry; RAM is new
	[ -f "$T/varrun/dropbear.pid" ] && kill "$(cat "$T/varrun/dropbear.pid")" 2>/dev/null
	rm -rf "$T/run" "$T/data" "$T/home" "$T/varrun"; mkdir -p "$T/run" "$T/data" "$T/home" "$T/varrun"
}
h() {	# h ARGS: the helper as the UI or init run it, under BusyBox ash
	env -i PATH="$T/bb" P2000_SSH_TEST=1 SSH_FLASH="$T/state" SSH_RUN="$T/run/p2000-ssh" SSH_CARRY="$T/carry" \
		SSH_DATA="${XDATA:-$DATA}" SSH_HOME="${XHOME:-$T/home}" SSH_VARRUN="$T/varrun" SSH_LOGS="$T/logs" SSH_STICK="$T/mnt" \
		SSH_MOUNTS="$T/mounts" SSH_KMSG="$T/kmsg" SSH_RANDOM=/dev/urandom SSH_KEYGEN="$T/p2000-sshkey" \
		"$BB" sh "$K/install/p2000-ssh" "$@" 2>> "$T/stderr"
}
sv() { sed -n "s/^$1=//p" "$T/run/p2000-ssh/status"; }
alive() { p=$(cat "$T/varrun/dropbear.pid" 2>/dev/null) && [ -n "$p" ] && kill -0 "$p" 2>/dev/null; }
mode() { ls -ld "$1" 2>/dev/null | cut -c1-10; }
: > "$T/stderr"; : > "$T/secrets"
secret() { printf '%s\n' "$1" >> "$T/secrets"; }
PWRE='^[a-km-np-z2-9]{4}-[a-km-np-z2-9]{4}-[a-km-np-z2-9]{4}-[a-km-np-z2-9]{4}$'

# the default: a new unit, SSH off, nothing written
world; h boot
[ "$(sv enabled)" = off ] && [ "$(sv reason)" = default ] && [ "$(sv running)" = no ] && [ "$(sv password)" = none ] && [ "$(sv hostkey)" = none ] &&
	[ "$(sv saved)" = yes ] && ! grep -q DROPBEAR "$T/trace" && [ ! -e "$DATA/owner.credential" ] && [ -z "$(ls -A "$T/state")" ] &&
	grep -q "SSH off (the default; Settings > SSH access turns it on)" "$T/kmsg" &&
	ok "a new unit: SSH off by default, no Dropbear, no credential, nothing written to the flash state" || bad "default: $(tr '\n' ' ' < "$T/run/p2000-ssh/status")"
h on; r=$?
[ "$r" = 3 ] && [ ! -e "$T/state/enabled" ] && ! grep -q DROPBEAR "$T/trace" && [ "$(sv enabled)" = off ] &&
	ok "on without any password: refused (exit 3), nothing saved, no Dropbear" || bad "on without password: exit $r"
P1=$(h newpass); r=$?; secret "$P1"
[ "$r" = 0 ] && printf '%s\n' "$P1" | grep -qE "$PWRE" && [ "$(printf '%s\n' "$P1" | wc -l)" = 1 ] &&
	[ "$(mode "$T/state/ssh")" = drwx------ ] && [ "$(mode "$T/state/ssh/password.hash")" = -rw------- ] &&
	H1=$(cat "$T/state/ssh/password.hash") && secret "$H1" && cryptok "$P1" "$H1" &&
	case $H1 in '$6$rounds=10000$'*) [ "${#H1}" = 119 ] ;; *) false ;; esac &&
	[ "$(sv password)" = set ] && [ "$(sv enabled)" = off ] && [ ! -e "$T/run/p2000-ssh/password.hash" ] &&
	ok "newpass: 16 characters of 32 (four groups), printed once; only its crypt SHA-512 hash kept (owner credential format, 0600 in a 0700 dir); SSH stays off" ||
	bad "newpass: exit $r [$P1] $(ls -la "$T/state/ssh" 2>&1 | tr '\n' ' ')"
h on; r=$?
HK=$T/state/ssh/hostkey
[ "$r" = 0 ] && [ "$(cat "$T/state/ssh/enabled")" = on ] && [ "$(mode "$HK")" = -rw------- ] && "$T/p2000-sshkey" check "$HK" &&
	[ "$(sv running)" = yes ] && alive && [ "$(sv hostkey)" = state ] && [ "$(sv fingerprint)" = "$(fpr "$HK")" ] &&
	[ "$(sv address)" = root@192.168.43.1 ] && [ "$(sv reason)" = settings ] && [ "$(cat "$DATA/owner.credential")" = "$H1" ] &&
	[ "$(mode "$DATA")" = drwx------ ] && [ "$(mode "$DATA/owner.credential")" = -rw------- ] &&
	grep -q "^DROPBEAR -E -j -k -T 3 -r $HK -p 192.168.43.1:22 -P $T/varrun/dropbear.pid\$" "$T/trace" &&
	grep -q "host key made on the unit, kept in the flash state (SHA256:" "$T/kmsg" &&
	ok "on: choice saved, host key made on the unit (Ed25519, flash state, 0600), Dropbear on 192.168.43.1:22 only with the stock options, the hash as its credential; status shows the fingerprint" ||
	bad "on: exit $r $(tr '\n' ' ' < "$T/run/p2000-ssh/status") $(cat "$T/trace")"
FP1=$(sv fingerprint); secret "$(od -An -tx1 -j19 -N32 "$HK" | tr -d ' \n')"
restart; h boot
[ "$(sv enabled)" = on ] && [ "$(sv reason)" = settings ] && alive && [ "$(sv fingerprint)" = "$FP1" ] && [ "$(cat "$DATA/owner.credential")" = "$H1" ] &&
	ok "restart: the saved choice brings SSH back with the same host key and password" || bad "restart on"
P2=$(h newpass); secret "$P2"; H2=$(cat "$T/state/ssh/password.hash"); secret "$H2"
[ "$P2" != "$P1" ] && [ "$H2" != "$H1" ] && cryptok "$P2" "$H2" && ! cryptok "$P1" "$H2" && [ "$(cat "$DATA/owner.credential")" = "$H2" ] &&
	[ "$(grep -c DROPBEAR "$T/trace")" = 2 ] && [ "$(sv fingerprint)" = "$FP1" ] &&
	ok "newpass while on: the running Dropbear's credential replaced at once (the old password no longer matches), no restart, host key unchanged" || bad "regenerate"
h off
[ "$(cat "$T/state/ssh/enabled")" = off ] && ! alive && [ ! -e "$DATA/owner.credential" ] && [ "$(sv running)" = no ] && [ "$(sv enabled)" = off ] &&
	[ -f "$T/state/ssh/password.hash" ] && [ -f "$HK" ] &&
	ok "off: saved, Dropbear stopped, the credential gone from RAM; hash and host key kept for the next on" || bad "off"
restart; h boot
[ "$(sv enabled)" = off ] && [ "$(sv reason)" = settings ] && ! alive && [ ! -e "$DATA/owner.credential" ] &&
	ok "restart after off: stays off" || bad "restart off"

# the stick switches (start only, the existing logins only)
echo "/dev/sda1 $T/mnt vfat rw,sync 0 0" >> "$T/mounts"; : > "$T/mnt/p2000-ssh.on"
restart; h boot
[ "$(sv enabled)" = on ] && [ "$(sv reason)" = stick-on ] && alive && [ "$(cat "$T/state/ssh/enabled")" = off ] && [ "$(cat "$DATA/owner.credential")" = "$H2" ] &&
	grep -q "p2000-ssh.on on the stick: SSH on for this start" "$T/kmsg" &&
	ok "p2000-ssh.on on a stick present at start: SSH on for that start (recovery without a screen), the saved choice untouched" || bad "stick on"
restart; rm -f "$T/mnt/p2000-ssh.on"; h boot
[ "$(sv enabled)" = off ] && ! alive && ok "the stick removed: off again (the saved choice)" || bad "stick on is not one-off"
grep -v " $T/mnt " "$T/mounts" > "$T/m2"; mv "$T/m2" "$T/mounts"; : > "$T/mnt/p2000-ssh.on"
restart; h boot
[ "$(sv enabled)" = off ] && ok "p2000-ssh.on in an unmounted /mnt is ignored" || bad "unmounted stick switch"
echo "/dev/sda1 $T/mnt vfat rw,sync 0 0" >> "$T/mounts"; rm -f "$T/mnt/p2000-ssh.on"
h on > /dev/null; restart; : > "$T/mnt/p2000-ssh.off"; h boot
[ "$(sv enabled)" = off ] && [ "$(sv reason)" = stick-off ] && ! alive && [ "$(cat "$T/state/ssh/enabled")" = on ] &&
	ok "p2000-ssh.off on a stick: off for that start although the saved choice is on" || bad "stick off"
: > "$T/mnt/p2000-ssh.on"; restart; h boot
[ "$(sv reason)" = stick-off ] && ok "both switches on the stick: off wins" || bad "both switches"
rm -f "$T/mnt/p2000-ssh.on" "$T/mnt/p2000-ssh.off"

# the watcher's ensure: Dropbear again only while SSH is on
restart; h boot; kill "$(cat "$T/varrun/dropbear.pid")"; sleep 0.2; n=$(grep -c DROPBEAR "$T/trace")
h ensure; [ "$(grep -c DROPBEAR "$T/trace")" = $((n + 1)) ] && alive && ok "ensure: SSH on and Dropbear gone: started again" || bad "ensure on"
h off; n=$(grep -c DROPBEAR "$T/trace"); h ensure
[ "$(grep -c DROPBEAR "$T/trace")" = "$n" ] && ! alive && ok "ensure: SSH off: nothing started" || bad "ensure off"

# a unit provisioned before the page (the owner's): userdata host key, credential, keys
world
"$T/p2000-sshkey" gen "$T/carry/hostkey"; secret "$(od -An -tx1 -j19 -N32 "$T/carry/hostkey" | tr -d ' \n')"
LH=$(printf 'legacypass%s' "$$" | "$T/bb/mkpasswd" -m sha512 -S 'rounds=10000$legacysaltabcdef' -P 0); secret "$LH"
printf '%s' "$LH" > "$T/carry/owner.credential"; : > "$T/carry/ssh-provisioned"; echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAK owner" > "$T/carry/authorized_keys"
chmod 600 "$T/carry"/*; chmod 700 "$T/carry/dropbear"
h boot
[ "$(sv enabled)" = on ] && [ "$(sv reason)" = legacy ] && alive && [ "$(sv hostkey)" = userdata ] && [ "$(sv fingerprint)" = "$(fpr "$T/carry/hostkey")" ] &&
	[ "$(sv password)" = legacy ] && [ "$(sv keys)" = 1 ] && [ "$(cat "$DATA/owner.credential")" = "$LH" ] && cmp -s "$T/home/.ssh/authorized_keys" "$T/carry/authorized_keys" &&
	[ "$(mode "$T/home/.ssh")" = drwx------ ] && [ ! -e "$T/state/ssh/hostkey" ] && [ ! -e "$T/state/ssh/enabled" ] &&
	grep -q "^DROPBEAR -E -j -k -T 3 -r $T/carry/hostkey -p 192.168.43.1:22 " "$T/trace" &&
	ok "legacy unit (the owner's): SSH stays on as before with the userdata host key (the pinned one), owner credential and keys; nothing saved until the user chooses" || bad "legacy $(tr '\n' ' ' < "$T/run/p2000-ssh/status")"
P3=$(h newpass); secret "$P3"; H3=$(cat "$T/state/ssh/password.hash"); secret "$H3"
[ "$(cat "$DATA/owner.credential")" = "$H3" ] && [ "$(sv password)" = set ] && [ "$(sv hostkey)" = userdata ] && [ -f "$T/home/.ssh/authorized_keys" ] &&
	ok "legacy unit, new password: it replaces the old stock password at once; keys and the userdata host key stay" || bad "legacy newpass"
h off; restart; h boot
[ "$(sv enabled)" = off ] && [ "$(sv reason)" = settings ] && ! alive && ok "legacy unit turned off in Settings: off from then on (the legacy rule no longer applies)" || bad "legacy off"
world; printf '!' > "$T/carry/owner.credential"; chmod 600 "$T/carry/owner.credential"; "$T/p2000-sshkey" gen "$T/carry/hostkey"; h boot
[ "$(sv reason)" = legacy ] && [ "$(sv password)" = keys-only ] && [ "$(cat "$DATA/owner.credential")" = '!' ] && alive &&
	ok "legacy keys-only credential ('!'): on, password login closed, keys as before" || bad "legacy keys-only"

world; "$T/p2000-sshkey" gen "$T/carry/hostkey"; : > "$T/carry/ssh-provisioned"
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAK owner" > "$T/carry/authorized_keys"; h boot
[ "$(sv reason)" = legacy ] && [ "$(sv password)" = keys-only ] && [ "$(cat "$DATA/owner.credential")" = '!' ] && alive &&
	ok "legacy unit with owner keys only (ssh-provisioned from the flash carry): on, keys only" || bad "legacy owner keys"
world; echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAK image" > "$T/carry/authorized_keys"; h boot
[ "$(sv enabled)" = off ] && [ "$(sv reason)" = default ] && ! alive && [ "$(sv password)" = keys-only ] &&
	ok "keys that come with an image alone: SSH stays off by default (the image never turns it on)" || bad "image keys turned SSH on"

# no flash state (no opt-in): works for this start only, says so
world; : > "$T/mounts"; P4=$(h newpass); secret "$P4"; h on
[ "$(sv saved)" = no ] && [ "$(sv hostkey)" = ram ] && alive && [ -z "$(ls -A "$T/state")" ] && [ -f "$T/run/p2000-ssh/password.hash" ] &&
	grep -q "in RAM only (no flash state" "$T/kmsg" && grep -q "holds for this start only" "$T/kmsg" &&
	ok "no flash state: on and newpass work for this start, say so (status saved=no), nothing written to flash" || bad "no flash state"
secret "$(cat "$T/run/p2000-ssh/password.hash")"

# a damaged saved host key is set aside and replaced (never used)
world; P5=$(h newpass); secret "$P5"; h on; h off; printf 'x' | dd of="$T/state/ssh/hostkey" bs=1 seek=80 conv=notrunc 2> /dev/null; h on
[ -f "$T/state/ssh/hostkey.bad" ] && "$T/p2000-sshkey" check "$T/state/ssh/hostkey" && alive && grep -q "saved host key is damaged" "$T/kmsg" &&
	ok "a damaged saved host key: kept aside, a new one made (Dropbear never gets a bad key)" || bad "damaged host key"
secret "$(od -An -tx1 -j19 -N32 "$T/state/ssh/hostkey" | tr -d ' \n')"

# the interface
h status > "$T/st.txt"; [ "$(cut -d= -f1 "$T/st.txt" | tr '\n' ' ')" = "enabled running reason choice saved password keys password_login hostkey fingerprint address available " ] &&
	[ "$(mode "$T/run/p2000-ssh/status")" = -rw-r--r-- ] && [ "$(mode "$T/run/p2000-ssh")" = drwx------ ] &&
	ok "status: fixed keys, no secret; status file 0644 inside a 0700 directory" || bad "status keys: $(tr '\n' ' ' < "$T/st.txt")"
h newpass extra > /dev/null; r1=$?; h rm-rf > /dev/null; r2=$?; h > /dev/null; r3=$?
[ "$r1" = 2 ] && [ "$r2" = 2 ] && [ "$r3" = 2 ] && ok "no arguments taken: extra or unknown words are a usage error (exit 2)" || bad "usage $r1 $r2 $r3"
# without the test flag the environment is ignored (the container's own /run is throwaway)
env -i PATH="$T/bb" SSH_RUN="$T/xrun" SSH_CARRY="$T/carry" SSH_KMSG="$T/kmsg-x" "$BB" sh "$K/install/p2000-ssh" status > "$T/st2.txt" 2>&1
[ ! -e "$T/xrun" ] && [ ! -e "$T/kmsg-x" ] && [ -f /run/p2000-ssh/status ] && grep -q '^available=no$' "$T/st2.txt" &&
	ok "the paths are fixed unless P2000_SSH_TEST=1 (the UI cannot redirect the helper)" || bad "path override without the test flag: $(tr '\n' ' ' < "$T/st2.txt")"
rm -rf /run/p2000-ssh
mkdir -p "$T/run/p2000-ssh/lock"; echo 999999 > "$T/run/p2000-ssh/lock/pid"; h off; [ ! -e "$T/run/p2000-ssh/lock" ] && [ "$(sv enabled)" = off ] &&
	ok "a stale lock (dead holder) is taken over and released" || bad "stale lock"

# no secret anywhere it should not be
leak=
for f in "$T/kmsg" "$T/trace" "$T/stderr" "$T/run/p2000-ssh/status" "$T/logs"/* "$T/st.txt"; do
	[ -f "$f" ] || continue
	while IFS= read -r s; do [ -n "$s" ] && grep -qF -- "$s" "$f" && leak="$leak ${f##*/}"; done < "$T/secrets"
done
[ -z "$leak" ] && [ "$(grep -c . "$T/secrets")" -ge 12 ] && ok "no password, hash or private key half in the kernel log, status, Dropbear's arguments, stderr or logs" || bad "secret in:$leak"

# ---- 3. end to end with the owner Dropbear build ------------------------------------------------
if [ -z "$TB" ] || [ ! -f "$TB" ]; then
	echo "note: no Dropbear source given: the end-to-end part is not run"
	echo "ssh access checks failed: $fails"; exit "$fails"
fi
B=$T/build; mkdir -p "$B"
echo "dropbear source: $(sha256sum "$TB" | cut -c1-64)"
if ! { tar -xjf "$TB" -C "$B" && cd "$B"/dropbear-* && patch -s -F 0 -p1 < "$K/../../ssh/owner/dropbear-owner.patch" &&
	cp "$K/../../ssh/owner/credential.h" src/p2000-ssh-credential.h && printf '#define P2000_SSH_OWNER_AUTH 1\n' > localoptions.h &&
	./configure --disable-zlib --disable-pam --disable-lastlog --disable-utmp --disable-utmpx --disable-wtmp --disable-wtmpx > "$B/configure.log" 2>&1 &&
	make -j8 PROGRAMS="dropbear dbclient dropbearkey" > "$B/make.log" 2>&1; }; then
	bad "the owner Dropbear does not build here ($(tail -n 3 "$B/make.log" 2>/dev/null | tr '\n' ' '))"
	echo "ssh access checks failed: $fails"; exit "$fails"
fi
DB=$(pwd); cd /
ok "owner Dropbear (ssh/owner/dropbear-owner.patch) and dbclient built from the pinned source"
XDATA=/data/p2000-ssh XHOME=/root	# the owner build reads exactly this path; root's home for its keys
world; cp "$DB/dropbear" "$T/carry/dropbear"; chmod 700 "$T/carry/dropbear"; echo "127.0.0.1 255.0.0.0" > "$T/carry/wlan0.addr"
rm -rf /data/p2000-ssh; mkdir -p /data /root/.ssh
CH=$T/client; mkdir -p "$CH/.ssh"
login() {	# login PASSWORD [IDENTITY]: dbclient with strict host key checking against $CH/.ssh/known_hosts
	if [ -n "${2:-}" ]; then
		HOME=$CH "$DB/dbclient" -i "$2" root@127.0.0.1 echo LOGIN-OK < /dev/null 2> "$T/dbclient.err"
	else
		HOME=$CH DROPBEAR_PASSWORD="$1" "$DB/dbclient" root@127.0.0.1 echo LOGIN-OK < /dev/null 2> "$T/dbclient.err"
	fi
}
E1=$(h newpass); h on; sleep 0.5
khline "$T/state/ssh/hostkey" 127.0.0.1 > "$CH/.ssh/known_hosts"
[ "$(sv password_login)" = yes ] && [ "$(sv running)" = yes ] && [ "$(login "$E1")" = LOGIN-OK ] &&
	ok "e2e: password login with the generated password; the host key matches the fingerprint p2000-ssh shows (strict known_hosts)" || bad "e2e login: $(cat "$T/dbclient.err" | tail -n 2 | tr '\n' ' ') $(tail -n 3 "$T/logs/dropbear.log" | tr '\n' ' ')"
[ "$(login "wrong-$E1")" != LOGIN-OK ] && ok "e2e: a wrong password is refused" || bad "e2e wrong password accepted"
E2=$(h newpass); [ "$(login "$E1")" != LOGIN-OK ] && [ "$(login "$E2")" = LOGIN-OK ] &&
	ok "e2e: after newpass the old password is refused and the new one works, without a restart" || bad "e2e regenerate"
HOME=$CH "$DB/dropbearkey" -t ed25519 -f "$CH/id" > "$CH/id.out" 2>&1; grep '^ssh-ed25519 ' "$CH/id.out" > "$T/carry/authorized_keys"; chmod 600 "$T/carry/authorized_keys"
restart; rm -rf /data/p2000-ssh; h boot; sleep 0.5
[ "$(login "" "$CH/id")" = LOGIN-OK ] && [ "$(login "$E2")" = LOGIN-OK ] &&
	ok "e2e: restart with the saved choice: the same host key (same known_hosts), key login and the password both work" || bad "e2e restart: $(tail -n 2 "$T/dbclient.err" | tr '\n' ' ')"
cp "$CH/.ssh/known_hosts" "$T/kh.good"; khline "$T/k3" 127.0.0.1 > "$CH/.ssh/known_hosts"
[ "$(login "$E2")" != LOGIN-OK ] && ok "e2e: another host key in known_hosts is refused by the client (the pin is checked)" || bad "e2e: host key not checked"
cp "$T/kh.good" "$CH/.ssh/known_hosts"
h off; sleep 0.3
[ "$(login "$E2")" != LOGIN-OK ] && [ -z "$(pids_of "$T/carry/dropbear")" ] && ok "e2e: after off no login (no listener, no Dropbear left)" || bad "e2e off"
for s in "$E1" "$E2"; do grep -qF -- "$s" "$T/logs/dropbear.log" "$T/kmsg" "$T/run/p2000-ssh/status" && leak=1; done
[ -z "$leak" ] && ok "e2e: no password in Dropbear's log, the kernel log or the status" || bad "e2e: password leaked"
echo "ssh access checks failed: $fails"
exit "$fails"
