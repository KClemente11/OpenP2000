#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Runs on the unit (vendor 3.4, BusyBox ash) right before a 4.19 jump.
# Collects what the 4.19 boot needs to bring up the same access point and the
# same SSH identity, into a newc cpio archive in RAM, for kboot initrd=.
#
#   sh carry.sh OUTPUT.cpio
#
# The archive holds the unit's own Dropbear host key, its owner SSH credential
# (salted password hash) and enrolled public keys, and a fresh 512-byte seed
# from the unit's initialised random device. It is created mode 0600 in the
# 0700 kboot directory on tmpfs, never leaves the unit, and is never printed.
# Nothing here writes NAND.
set -eu
umask 077
out=$1
dir=${out%/*}
work=$dir/carry.$$

die() { echo "carry.sh: $*" >&2; rm -rf "$work"; rm -f "$out"; exit 1; }

for a in wc dd sed grep cp cat rm ifconfig printf; do
  command -v "$a" >/dev/null 2>&1 || die "the unit lacks '$a'"
done

# The vendor kernel's random device is trusted only once the persistent seed
# was credited for this boot (p2000-ssh-state writes this marker).
ready=
read -r ready < /var/run/p2000-ssh-seed/ready 2>/dev/null || true
[ "$ready" = ready ] || die "the unit's SSH seed is not ready for this boot; refusing to sample /dev/urandom"

for f in /usr/sbin/dropbear /usr/sbin/p2000-seed \
         /data/p2000-ssh/dropbear_ed25519_host_key /tmp/hostapd.conf /etc/udhcpd.conf; do
  [ -f "$f" ] && [ ! -L "$f" ] || die "missing or not a regular file: $f"
done
# Login material, whichever the unit has: the owner build's credential and
# enrolled keys, and/or the key-only build's authorized_keys. The persistent
# seed files (seed, seed.in-use, seed.next) are never carried.
cred=/data/p2000-ssh/owner.credential
okeys=/data/p2000-ssh/owner-keys/authorized_keys
ikeys=/etc/p2000-ssh/authorized_keys
have=
for f in $cred $okeys $ikeys; do
  if [ -f "$f" ] && [ ! -L "$f" ]; then have="$have $f"; fi
done
[ -n "$have" ] || die "no SSH login material (owner credential or authorized_keys) on the unit"
grep -q '^interface=wlan0$' /tmp/hostapd.conf || die "/tmp/hostapd.conf is not for wlan0"

# wlan0's address and mask, as the vendor scripts configured it.
addr=$(ifconfig wlan0 | sed -n 's/.*inet addr:\([0-9.]*\).*Mask:\([0-9.]*\).*/\1 \2/p')
[ -n "$addr" ] || die "wlan0 has no IPv4 address"

rm -rf "$work"
mkdir -m 700 "$work"
cp /usr/sbin/dropbear "$work/dropbear"
cp /usr/sbin/p2000-seed "$work/p2000-seed"
: > "$work/authorized_keys"
for f in $okeys $ikeys; do
  if [ -f "$f" ] && [ ! -L "$f" ]; then cat "$f" >> "$work/authorized_keys"; fi
done
if [ -f $cred ] && [ ! -L $cred ]; then cp $cred "$work/owner.credential"; fi
cp /data/p2000-ssh/dropbear_ed25519_host_key "$work/hostkey"
cp /tmp/hostapd.conf "$work/hostapd.conf"
cp /etc/udhcpd.conf "$work/udhcpd.conf"
echo "$addr" > "$work/wlan0.addr"
dd if=/dev/urandom of="$work/seed" bs=512 count=1 2>/dev/null
[ "$(wc -c < "$work/seed")" -eq 512 ] || die "seed sample failed"

# newc cpio writer. Header fields are ASCII hex; names and data are padded
# to 4 bytes.
ino=1
pad() { n=$(( (4 - $1 % 4) % 4 )); [ "$n" -eq 0 ] || dd if=/dev/zero bs=1 count="$n" 2>/dev/null; }
entry() { # name mode(hex, st_mode) [file]
  name=$1 mode=$2 file=${3:-}
  size=0
  [ -n "$file" ] && size=$(wc -c < "$file")
  size=$((size))
  namesize=$(( ${#name} + 1 ))
  printf '070701%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X%08X' \
    "$ino" "$mode" 0 0 1 0 "$size" 0 0 0 0 "$namesize" 0
  printf '%s' "$name"
  dd if=/dev/zero bs=1 count=1 2>/dev/null
  pad $(( 110 + namesize ))
  if [ -n "$file" ]; then cat "$file"; pad "$size"; fi
  ino=$((ino + 1))
}
{
  entry carry 0x41C0
  entry carry/dropbear 0x81C0 "$work/dropbear"
  entry carry/p2000-seed 0x81C0 "$work/p2000-seed"
  entry carry/authorized_keys 0x8180 "$work/authorized_keys"
  entry carry/hostkey 0x8180 "$work/hostkey"
  if [ -f "$work/owner.credential" ]; then entry carry/owner.credential 0x8180 "$work/owner.credential"; fi
  entry carry/hostapd.conf 0x8180 "$work/hostapd.conf"
  entry carry/udhcpd.conf 0x8180 "$work/udhcpd.conf"
  entry carry/wlan0.addr 0x8180 "$work/wlan0.addr"
  entry carry/seed 0x8180 "$work/seed"
  entry TRAILER!!! 0
} > "$out"
rm -rf "$work"
echo "carry.sh: $(wc -c < "$out") bytes; login material from:$have"
