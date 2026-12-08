#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Runs in p2000-perf-report (perf/report.sh): /data/$DATA the perf.data,
# /stick.sqsh the stick image, /kernel kernel-boot/build/k612/perf,
# $SYMROOT the symbol root for this image (in a volume, kept), /perf this
# directory, optionally /ui (UI binary) and /livi-syms (unstripped LIVI builds).
set -eu
export HOME=/tmp/home
mkdir -p "$HOME"
D=/data/$DATA
OUT=/data/$DATA.report.txt
S=$SYMROOT
mkdir -p "$S"
LIMIT=${LIMIT:-0.5}
# The three open questions (research/profiling-perf.md). Thread names are the
# kernel's 15-character comm: rtpjitterbuffer0:src is "rtpjitterbuffer".
COMMS=${COMMS:-rtpjitterbuffer,wireplumber,tokio-rt-worker,pipewire,pipewire-pulse,livi-gst-host,data-loop.0}

# 1. Symbol root, once per stick image.
if [ ! -f "$S/.extracted" ]; then
  echo "extracting the stick image into the symbol root"
  rm -rf "$S/root" && unsquashfs -q -n -no-xattrs -d "$S/root" /stick.sqsh >/dev/null
  ln -sfn . "$S/root/newroot"
  touch "$S/.extracted"
fi
R=$S/root
if [ -f /ui ]; then mkdir -p "$R/tmp/openp2000-ui" && cp /ui "$R/tmp/openp2000-ui/openp2000-ui"; fi
# Kernel: vmlinux by -k; modules through the build-ID cache (perf looks for
# modules under the host's own /lib/modules, not the symbol root).
for ko in $(find /kernel/symbols -name '*.ko'); do perf buildid-cache -a "$ko" 2>/dev/null || true; done
[ -d /livi-syms ] && python3 -I /perf/livi-syms.py /livi-syms "$R" || true

# 2. Which DSOs were hit, and is their build ID available here?
perf buildid-list -i "$D" --with-hits 2>/dev/null > /tmp/bids.txt || true
want_dbg=
{
  echo "== capture"
  perf report -i "$D" --header-only 2>/dev/null | grep -E '^# (hostname|os release|arch|cpudesc|nrcpus|total memory|cmdline|event|sample duration|captured on)' || true
  perf report -i "$D" --stdio --sort dso -n -q 2>/dev/null | awk '{s+=$2} END {print "# samples: " s}'
  echo
  echo "== symbol coverage (hit DSOs; 'debug' = full symbol table available)"
  while read -r bid path; do
    case "$path" in
      \[kernel.kallsyms\]*) k=$(readelf -n /kernel/vmlinux 2>/dev/null | awk '/Build ID/ {print $3}')
        [ "$k" = "$bid" ] && st="vmlinux matches" || st="vmlinux build ID $k DIFFERS (wrong kernel?)" ;;
      \[*\]|/*.ko) [ -e "$HOME/.debug/.build-id/${bid%"${bid#??}"}/${bid#??}" ] && st="module in cache" || st="MISSING module" ;;
      *) f=$R$path; d=$R/usr/lib/debug/.build-id/${bid%"${bid#??}"}/${bid#??}.debug
         if [ -f "$f" ] && [ "$(readelf -n "$f" 2>/dev/null | awk '/Build ID/ {print $3}')" = "$bid" ]; then
           if [ -f "$d" ]; then st="match, debug"
           elif readelf -S "$f" 2>/dev/null | grep -q ' \.symtab '; then st="match, symtab"
           else st="match, dynsym only"; want_dbg="$want_dbg $bid"; fi
         elif [ -f "$f" ]; then st="DIFFERENT FILE in the symbol root (other image?)"
         else st="NOT in the symbol root"; fi ;;
    esac
    printf '%-58s %s\n' "$path" "$st"
  done < /tmp/bids.txt
} > "$OUT"
# 3. Optional: debug files for the stripped Debian libraries.
if [ "${DEBUGINFOD:-0}" = 1 ] && [ -n "$want_dbg" ]; then
  export DEBUGINFOD_URLS=https://debuginfod.debian.net DEBUGINFOD_TIMEOUT=60
  for bid in $want_dbg; do
    d=$R/usr/lib/debug/.build-id/${bid%"${bid#??}"}/${bid#??}.debug
    if f=$(debuginfod-find debuginfo "$bid" 2>/dev/null); then
      mkdir -p "${d%/*}" && cp "$f" "$d" && echo "debuginfod: $bid fetched" >> "$OUT"
    else
      echo "debuginfod: $bid not available" >> "$OUT"
    fi
  done
fi
# 4. Tables.
P="perf report -i $D --symfs=$R -k /kernel/vmlinux --stdio --no-children -n -g none --percent-limit $LIMIT"
sec() { t=$1; shift; { echo; echo "== $t"; $P "$@" 2>/dev/null | grep -v '^#\|^$' || true; } >> "$OUT"; }
sec "per thread (tid:comm)" --sort pid,comm
sec "per thread name" --sort comm
sec "per DSO" --sort dso
sec "thread name x DSO" --sort comm,dso
sec "per symbol (all)" --sort dso,sym
sec "kernel only (per symbol)" --sort sym --dsos '[kernel.kallsyms]'
sec "kernel time per thread name" --sort comm --dsos '[kernel.kallsyms]'
# Kernel call chains (PERF_CALLGRAPH=kernel captures): callers of the hot
# kernel functions, 2 % and up.
if perf report -i "$D" --header-only 2>/dev/null | grep -q 'sample_type = [^,]*CALLCHAIN'; then
  { echo; echo "== kernel call chains (callee first, entries of 2 % and up)"
    perf report -i "$D" --symfs="$R" -k /kernel/vmlinux --stdio --no-children -n --percent-limit 2 \
      --dsos '[kernel.kallsyms]' --sort sym -g callee,0.5,2 2>/dev/null | grep -v '^#\|^$' || true; } >> "$OUT"
fi
for c in $(echo "$COMMS" | tr ',' ' '); do
  sec "thread name $c: per DSO and symbol" --comms "$c" --sort dso,sym
done
cat "$OUT"
echo
echo "report written to ${OUT#/data/} beside the perf.data"
