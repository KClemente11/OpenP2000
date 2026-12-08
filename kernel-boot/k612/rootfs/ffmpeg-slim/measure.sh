#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Offline decode cost of the AAC decoders under qemu-user (armhf Debian trixie, same
# GStreamer 1.26.2 as the image). Usage: measure.sh [clip.aac] [clip.wav-for-compare-not-needed]
# The clip is any AAC-LC 48 kHz stereo ADTS file (default: 300 s made on the host, see the note).
# Prints user CPU seconds per decoder; EMULATED, so only the ratios mean anything. Also writes
# the decoded PCM (S16LE) per decoder to $OUT/pcm-<dec>.raw and compares them with compare.py.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT="$HERE/../../../build/k612/ffmpeg-slim"
CLIP=${1:?clip.aac}
CLIP=$(cd "$(dirname "$CLIP")" && pwd)/$(basename "$CLIP")
IMG=p2000-aac-bench:1
if ! docker image inspect $IMG >/dev/null 2>&1; then
	docker build --platform linux/arm/v7 -q -t $IMG - <<'DF'
FROM debian:trixie-slim
RUN apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends \
	gstreamer1.0-tools gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad bash && rm -rf /var/lib/apt/lists/*
DF
fi
mkdir -p "$OUT/pcm"
docker run --rm --platform linux/arm/v7 -v "$OUT/ffmpeg-slim.tar":/ov.tar:ro -v "$CLIP":/clip.aac:ro -v "$OUT/pcm":/pcm "$IMG" bash -c '
set -e
tar -C / -xf /ov.tar && ldconfig
export GST_REGISTRY=/tmp/reg.bin HOME=/tmp
gst-inspect-1.0 avdec_aac | grep -E "Long-name|Rank" | head -3
t() { # label, pipeline
	l=$1; shift
	/usr/bin/env bash -c "TIMEFORMAT=\"$l user=%U sys=%S real=%R\"; time gst-launch-1.0 -q filesrc location=/clip.aac ! aacparse ! $*" 2>&1 | grep -E "user=" 
}
gst-inspect-1.0 >/dev/null   # registry scan outside the timings
for rep in 1 2; do
echo "-- run $rep"
t faad            "faad ! fakesink"
t avdec_aac       "avdec_aac ! fakesink"
t avdec_aac_fixed "avdec_aac_fixed ! fakesink"
t "faad+convert S16"      "faad ! audioconvert ! audio/x-raw,format=S16LE ! fakesink"
t "avdec_aac+convert S16" "avdec_aac ! audioconvert ! audio/x-raw,format=S16LE ! fakesink"
t "avdec_aac_fixed+convert S16" "avdec_aac_fixed ! audioconvert ! audio/x-raw,format=S16LE ! fakesink"
done
for d in faad avdec_aac avdec_aac_fixed; do
	gst-launch-1.0 -q filesrc location=/clip.aac ! aacparse ! $d ! audioconvert ! audio/x-raw,format=S16LE,rate=48000,channels=2 ! filesink location=/pcm/$d.raw
done
ls -l /pcm
'
