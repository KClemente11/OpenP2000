#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# quiet-test.sh INIT SCENARIO - run the main part of the initramfs init (from
# 'say "init started' to the end) on the build host with every side effect
# stubbed, and print a trace of what it does. verify.sh uses it to check that
# init goes quiet by default and keeps the diagnostics with p2000.diag=1.
# Not part of the initramfs. Nothing here mounts, writes outside a temporary
# directory or sleeps.
#
# SCENARIO: stick (a stick from the start), late (stick inserted after init
# went quiet), nostick, diag (p2000.diag=1 with a stick), rofail (read-only
# remount refused). Each stub prints one line: MOUNT, COLLECT, SLEEP, ROOT_UP,
# AUTOSTART.
set -u
INIT=$1 SC=$2
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/dev" "$T/mnt" "$T/sys/block/sda/device"
echo running > "$T/sys/block/sda/device/state"
CMDLINE="console=tty0 rdinit=/init" MAXS=70 RO_RC=0 LATE=
case "$SC" in
  stick) : > "$T/dev/sda1"; MAXS=5 ;;
  late) LATE=1; MAXS=64 ;;
  nostick) MAXS=63 ;;
  diag) : > "$T/dev/sda1"; CMDLINE="$CMDLINE p2000.diag=1"; MAXS=8 ;;
  rofail) : > "$T/dev/sda1"; RO_RC=1; MAXS=3 ;;
  *) echo "quiet-test.sh: unknown scenario $SC" >&2; exit 2 ;;
esac
{
  cat <<STUB
say() { echo "SAY \$*"; }
uptime_s() { echo 1.0; }
mirror() { :; }
irqs() { echo 0; }
collect() { echo "COLLECT \${1##*/}"; }
root_up() { echo ROOT_UP; }
autostart() { echo AUTOSTART; }
net_up() { return 0; }
dmesg() { echo kline; }
sync() { :; }
mount() { echo "MOUNT \$*"; case "\$*" in *remount,ro*) return $RO_RC;; esac; return 0; }
SLEEPS=0
sleep() { SLEEPS=\$((SLEEPS + 1)); [ "\$SLEEPS" = 61 ] && [ -n "$LATE" ] && : > "$T/dev/sda1"; echo "SLEEP \$1"; [ \$SLEEPS -ge $MAXS ] && exit 0; }
cat() { if [ "\$1" = /proc/cmdline ]; then echo "$CMDLINE"; else command cat "\$@"; fi; }
tail() { :; }
STUB
  sed -n '/^say "init started/,$p' "$INIT"
} | sed -e "s#/run/p2000-net.status#$T/status#g" -e "s#/dev/sd\[a-z\]#$T/dev/sd[a-z]#g" \
        -e "s#/sys/block/#$T/sys/block/#g" -e "s#/mnt#$T/mnt#g" -e 's#\[ -b "\$d" \]#[ -e "$d" ]#' \
        -e 's#\[ -d /carry \]#true#' -e 's#< /proc/kmsg#< /dev/null#' > "$T/test.sh"
${SH:-sh} "$T/test.sh" 2>&1 | sed -e "s#$T##g" -e '/^heartbeat/d' -e '/^  /d'
