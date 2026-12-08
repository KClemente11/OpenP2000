#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# perf-capture.sh SECONDS [FREQ] - one short, system-wide CPU profile on the
# unit, under the PROFILING kernel (zImage-spike-perf) only. Runs inside the
# stick root (p2000-root), so that the services' libraries are recorded under
# the paths they have in the image (/usr/lib/...):
#
#   p2000-root sh /tmp/perf/perf-capture.sh 10
#
# - Software sampling only: event cpu-clock (an hrtimer per CPU), FREQ samples
#   per second (default 249, 50..1000), every process and the kernel. The
#   ARK1668 device tree has no PMU node, so there are no hardware events.
#   249 rather than 250: 250 Hz (4 ms) repeats its phase against the 10 ms
#   tick every 20 ms, so tick-locked work would be over- or under-counted.
# - At most 30 s. perf runs at nice 10 with a 512 KiB ring buffer (about 40 s
#   of samples at 249 Hz, so a starved perf loses none) and writes to tmpfs.
# - No call graphs unless PERF_CALLGRAPH=kernel (kernel stacks only: -g
#   --kernel-callchains; user stacks are not usable without frame pointers).
# - perf does not copy libraries into a build-ID cache (-N): only their build
#   IDs go into perf.data. perf has no workload child; the script stops it
#   with SIGINT after SECONDS. Nothing keeps running afterwards: an
#   interrupted run (INT, TERM, HUP) stops perf too, and a watchdog stops it
#   SECONDS+20 s after the start should this script be killed outright.
# - Output: $PERF_DIR/perf-<date>.data (default /tmp/perf) and .info beside it
#   (kernel, load, /proc/stat before and after: user/system/idle split of the
#   window, free memory). Stream both to the host and delete them.
# Not run yet: see kernel-boot/k612/research/profiling-perf.md.
set -u
PERF=${PERF:-/tmp/perf/perf}
DIR=${PERF_DIR:-/tmp/perf}
die() { echo "perf-capture: $*" >&2; exit 1; }
isnum() { case $1 in ''|*[!0-9]*) return 1;; esac; }
[ $# -ge 1 ] && [ $# -le 2 ] || die "usage: perf-capture.sh SECONDS [FREQ]   (SECONDS 1..30, FREQ 50..1000, default 249)"
SECS=$1 FREQ=${2:-249}
isnum "$SECS" && [ "$SECS" -ge 1 ] && [ "$SECS" -le 30 ] || die "SECONDS must be 1..30 (got '$SECS')"
isnum "$FREQ" && [ "$FREQ" -ge 50 ] && [ "$FREQ" -le 1000 ] || die "FREQ must be 50..1000 (got '$FREQ')"
[ -e /proc/sys/kernel/perf_event_paranoid ] || die "this kernel has no perf events (boot zImage-spike-perf)"
[ -x "$PERF" ] || die "$PERF missing (upload the static perf there)"
for p in /proc/[0-9]*; do
  [ "$(cat "$p/comm" 2>/dev/null)" = perf ] && die "a perf process is already running (${p#/proc/})"
done
mkdir -p "$DIR" || die "cannot create $DIR"
# The output directory must be RAM-backed: longest mount point that prefixes it.
best= fstype=
while read -r _dev mnt typ _rest; do
  case "$DIR/" in "$mnt"/*|"$mnt"/) [ ${#mnt} -ge ${#best} ] && best=$mnt fstype=$typ;; esac
  [ "$mnt" = / ] && [ -z "$best" ] && best=/ fstype=$typ
done < /proc/mounts
case "$fstype" in tmpfs|ramfs|rootfs) ;; *) die "$DIR is on '$fstype' ($best), not tmpfs";; esac
avail=$(while read -r k v _u; do [ "$k" = MemAvailable: ] && echo "$v"; done < /proc/meminfo)
isnum "${avail:-x}" && [ "$avail" -ge 16384 ] || die "only ${avail:-?} KiB available; need 16 MiB"
CG=
case "${PERF_CALLGRAPH:-}" in
  "") ;;
  kernel) CG="-g --kernel-callchains" ;;
  *) die "PERF_CALLGRAPH must be empty or 'kernel'" ;;
esac
STAMP=$(date +%Y%m%d-%H%M%S)
OUT="$DIR/perf-$STAMP.data"
INFO="$DIR/perf-$STAMP.info"
{
  echo "kernel: $(cat /proc/version)"
  echo "command: perf record -a -e cpu-clock -F $FREQ -m 512K -N${CG:+ $CG}, stopped with SIGINT after $SECS s"
  echo "start: $(date) uptime $(cat /proc/uptime)"
  echo "loadavg before: $(cat /proc/loadavg)"
  echo "stat before: $(head -n 1 /proc/stat)"
  echo "MemAvailable before: $avail kB"
} > "$INFO"
PERF_PID= WD_PID= SL_PID=
# kill_tree PID: PID's children first (ppid from /proc/N/stat), then PID.
kill_tree() {
  for st in /proc/[0-9]*/stat; do
    read -r line < "$st" 2>/dev/null || continue
    # shellcheck disable=SC2086
    set -- ${line##*) }		# state ppid ...
    [ "${2:-}" = "$KT" ] && { c=${st#/proc/}; kill "${c%/stat}" 2>/dev/null; }
  done
  kill "$KT" 2>/dev/null
}
# stop_perf: SIGINT (perf writes its data and exits), at most 15 s, then SIGKILL.
stop_perf() {
  [ -n "$PERF_PID" ] || return 0
  kill -INT "$PERF_PID" 2>/dev/null
  n=0
  while kill -0 "$PERF_PID" 2>/dev/null && [ $n -lt 15 ]; do sleep 1; n=$((n + 1)); done
  kill -0 "$PERF_PID" 2>/dev/null && { echo "perf-capture: perf did not stop; killed" >&2; kill -KILL "$PERF_PID" 2>/dev/null; }
}
cleanup() {
  [ -n "$SL_PID" ] && kill "$SL_PID" 2>/dev/null
  stop_perf
  [ -n "$WD_PID" ] && { KT=$WD_PID; kill_tree; }
}
trap 'cleanup; echo "perf-capture: interrupted; $OUT may be incomplete" >&2; exit 130' INT TERM HUP
# No workload command: perf samples until it gets SIGINT, so no child of perf
# can outlive it.
# shellcheck disable=SC2086
nice -n 10 "$PERF" record -a -e cpu-clock -F "$FREQ" -m 512K -N $CG -o "$OUT" 2> "$DIR/perf-$STAMP.log" &
PERF_PID=$!
# Watchdog, in case this script is killed outright: it stops perf by itself.
( sleep $((SECS + 20)); kill -INT "$PERF_PID" 2>/dev/null; sleep 15; kill -KILL "$PERF_PID" 2>/dev/null ) &
WD_PID=$!
sleep "$SECS" & SL_PID=$!
wait "$SL_PID"; SL_PID=
stop_perf
wait "$PERF_PID"; rc=$?
PERF_PID=
[ "$rc" = 130 ] && rc=0	# perf record exits 130 after the SIGINT that ends it
KT=$WD_PID; kill_tree; wait "$WD_PID" 2>/dev/null; WD_PID=
trap - INT TERM HUP
{
  echo "end: $(date) uptime $(cat /proc/uptime) perf exit $rc"
  echo "loadavg after: $(cat /proc/loadavg)"
  echo "stat after: $(head -n 1 /proc/stat)"
  echo "MemAvailable after: $(while read -r k v _u; do [ "$k" = MemAvailable: ] && echo "$v"; done < /proc/meminfo) kB"
  echo "perf messages:"; cat "$DIR/perf-$STAMP.log"
} >> "$INFO"
rm -f "$DIR/perf-$STAMP.log"
cat "$INFO"
for p in /proc/[0-9]*; do
  [ "$(cat "$p/comm" 2>/dev/null)" = perf ] && echo "perf-capture: WARNING: perf still running (${p#/proc/})" >&2
done
[ -s "$OUT" ] || die "no perf.data written (exit $rc)"
echo "perf.data: $OUT $(wc -c < "$OUT") bytes"
command -v sha256sum >/dev/null 2>&1 && sha256sum "$OUT" "$INFO"
exit "$rc"
