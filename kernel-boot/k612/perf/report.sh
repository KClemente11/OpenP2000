#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Host-side report for a perf.data recorded on the unit by perf-capture.sh:
#
#   rtk proxy sh kernel-boot/k612/perf/report.sh PERF_DATA [STICK_IMAGE]
#
# Prints, and writes to PERF_DATA.report.txt: the capture header, symbol
# coverage per hit DSO (build ID found in the symbol root or not), then
# per-thread, per-thread-name, per-DSO, thread x DSO, per-symbol, kernel-only
# and per focus thread tables (samples and share of all samples).
#
# Symbol root (Docker volume p2000-perf-symroot, one directory per stick image
# sha256 prefix, built on first use and reused; a volume because the macOS
# file system is case-insensitive and Debian trees are not):
# - the stick root image (default kernel-boot/build/k612/rootfs/p2000-root.sqsh;
#   it must be the image that ran during the capture), extracted: Debian
#   libraries (stripped, .dynsym only) and /opt/openp2000 binaries, found by the
#   paths the unit recorded; "newroot -> ." for a capture made outside the
#   chroot; the UI binary at /tmp/openp2000-ui/openp2000-ui (UI=path to override).
# - the profiling kernel's vmlinux and unstripped modules (perf/build.sh).
# - debug files in usr/lib/debug/.build-id/: with DEBUGINFOD=1 fetched from
#   debuginfod.debian.net for every hit DSO lacking one (sends build IDs only);
#   with LIVI_SYMS=DIR made from unstripped LIVI builds whose loaded segments
#   equal the deployed stripped binaries (perf/livi-syms.py).
# Options (environment): COMMS="name,name" focus threads (default: the three
# open questions), LIMIT=0.5 (percent cut-off), DEBUGINFOD=1, LIVI_SYMS=DIR, UI=FILE.
# perf matches every file by build ID: a library that differs from the one
# that ran is reported as unresolved, never as wrong symbols.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
B="$HERE/../../build/k612"
IMAGE=p2000-perf-report:1
[ $# -ge 1 ] || { sed -n '4,32p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
DATA=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
[ -f "$DATA" ] || { echo "report.sh: $1 not found" >&2; exit 1; }
STICK=${2:-$B/rootfs/p2000-root.sqsh}
[ -f "$STICK" ] || { echo "report.sh: stick image $STICK not found" >&2; exit 1; }
[ -f "$B/perf/vmlinux" ] || { echo "report.sh: run kernel-boot/k612/perf/build.sh first" >&2; exit 1; }
# The UI binary unit.sh uploads (same default as unit.sh).
UI=${UI:-${OPENP2000_UI:-$(dirname "$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir)")/.local/mrlivi-build/artifacts/openp2000-ui-armv7}}
docker image inspect "$IMAGE" >/dev/null 2>&1 || docker build -t "$IMAGE" "$HERE/report"
SHA=$(shasum -a 256 "$STICK" | cut -c1-16)
docker volume create p2000-perf-symroot >/dev/null
set -- -v "$HERE":/perf:ro -v "$B/perf":/kernel:ro -v p2000-perf-symroot:/symvol -v "$(dirname "$DATA")":/data \
  -v "$(cd "$(dirname "$STICK")" && pwd)/$(basename "$STICK")":/stick.sqsh:ro
[ -n "$UI" ] && [ -f "$UI" ] && set -- "$@" -v "$UI":/ui:ro
[ -n "${LIVI_SYMS:-}" ] && set -- "$@" -v "$(cd "$LIVI_SYMS" && pwd)":/livi-syms:ro
docker run --rm "$@" -e SYMROOT="/symvol/$SHA" -e DATA="$(basename "$DATA")" -e COMMS="${COMMS:-}" -e LIMIT="${LIMIT:-0.5}" \
  -e DEBUGINFOD="${DEBUGINFOD:-0}" "$IMAGE" sh /perf/report/inner.sh
