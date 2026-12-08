#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# wp-bench/bench.sh OUTDIR VARIANT_DIR... - offline CPU comparison of PipeWire/WirePlumber/
# pipewire-pulse configurations in the stick root (research/wireplumber-cpu.md).
# Each VARIANT_DIR holds etc/pipewire/... and etc/wireplumber/... (like files/etc); every
# variant runs twice without and twice with LIVI's watchers (WATCH=1), four containers at a
# time, and OUTDIR/<variant>-w<0|1>-<n>.txt gets inside.sh's report. Also one WPDEBUG=1 run
# per variant (event and hook counts). Image: $IMG (default: the built p2000-root.sqsh,
# imported as an armhf docker image). Emulated under qemu-user: compare ratios only.
# Touches no hardware; writes only OUTDIR.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$1; shift
mkdir -p "$OUT"
SQSH=${SQSH:-$HERE/../../../build/k612/rootfs/p2000-root.sqsh}
TAG=${TAG:-p2000-wpbench:$$}
if ! docker image inspect "$TAG" > /dev/null 2>&1; then
	docker run --rm -v "$(cd "$(dirname "$SQSH")" && pwd)":/in:ro p2000-k419:0.3 sh -ec \
		"unsquashfs -no-progress -d /tmp/r /in/$(basename "$SQSH") >/dev/null && tar -C /tmp/r -c ." |
		docker import --platform linux/arm/v7 - "$TAG" > /dev/null
fi
CYCLES=${CYCLES:-6}
run() { # VARIANT_DIR WATCH WPDEBUG NAME
	docker run --rm --platform linux/arm/v7 -e CYCLES="$CYCLES" -e WATCH="$2" -e WPDEBUG="$3" \
		-v "$HERE":/b:ro -v "$(cd "$1" && pwd)":/v:ro "$TAG" sh /b/inside.sh > "$OUT/$4.txt" 2>&1
}
jobs=0
for rep in 1 2; do
	for v in "$@"; do
		for w in 0 1; do
			run "$v" $w 0 "$(basename "$v")-w$w-$rep" &
			jobs=$((jobs + 1)); [ $((jobs % 4)) -ne 0 ] || wait
		done
	done
done
wait
for v in "$@"; do run "$v" 1 1 "$(basename "$v")-debug" & done
wait
for f in "$OUT"/*.txt; do echo "== $(basename "$f")"; grep -E '^(idle|music|steady|[0-9]+ Siri|per cycle|watchers)' "$f"; done
