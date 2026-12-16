#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# run.sh TAG MODE STALL_AT_S STALL_MS HOG [VAR=VALUE ...]: one case of the call-delay and
# first-stream reproducer (../audio-first-stream-and-call-delay-20261215.md) on one CPU.
# Needs: REPRO_BIN = the armhf build of the fork's livi-audio/examples/call_delay_repro;
# REPRO_IMAGE (default p2000-rtaudio:1) = an armhf image of the stick root with PipeWire 1.4.2,
# WirePlumber, pipewire-pulse and GStreamer 1.26.2; docker with qemu-user for arm.
# Results go to REPRO_OUT (default ./out). Offline only: nothing here talks to the unit.
set -eu
H=$(cd "$(dirname "$0")" && pwd)
R=$H/../../rootfs/files/etc
OUT=${REPRO_OUT:-$PWD/out}
TAG=$1 MODE=$2 SA=$3 SM=$4 HOG=$5; shift 5
[ -x "${REPRO_BIN:-}" ] || { echo "run.sh: set REPRO_BIN to the armhf call_delay_repro" >&2; exit 2; }
S=$OUT/stage
mkdir -p "$OUT" "$S/etc/pipewire/pipewire.conf.d" "$S/etc/pipewire/pipewire-pulse.conf.d" "$S/etc/wireplumber/wireplumber.conf.d"
# the image's own audio settings, with null nodes instead of the sound card
cp "$R"/pipewire/pipewire.conf.d/40-p2000-lean.conf "$R"/pipewire/pipewire.conf.d/45-p2000-nice.conf "$S/etc/pipewire/pipewire.conf.d/"
cp "$H/50-p2000-ark-null.conf" "$S/etc/pipewire/pipewire.conf.d/50-p2000-ark.conf"
cp "$R"/pipewire/pipewire-pulse.conf.d/40-p2000-lean.conf "$S/etc/pipewire/pipewire-pulse.conf.d/"
cp "$R"/wireplumber/wireplumber.conf.d/50-p2000.conf "$R"/wireplumber/wireplumber.conf.d/99-livi-hfp.conf "$S/etc/wireplumber/wireplumber.conf.d/"
cp "$H/run-inside.sh" "$H/dm-inside.sh" "$S/"
cp "$REPRO_BIN" "$S/call_delay_repro"
[ -s "$S/clicks48.wav" ] || python3 "$H/gen-clicks.py" "$S/clicks48.wav"
: > "$OUT/$TAG.env"; for v in "$@"; do printf '%s\n' "$v" >> "$OUT/$TAG.env"; done
docker run --rm --platform linux/arm/v7 --cpuset-cpus=0 --cap-add SYS_NICE --ulimit rtprio=99 --network none \
	-v "$S":/w:ro -v "$OUT":/out --env-file "$OUT/$TAG.env" "${REPRO_IMAGE:-p2000-rtaudio:1}" \
	sh /w/run-inside.sh "$TAG" "$MODE" "$SA" "$SM" "$HOG" > "$OUT/$TAG.log" 2>&1
