#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Offline simulation of the OpenP2000 call uplink chain (research/call-mic-sharp.md).
# Host: macOS with `say`, docker (armhf image p2000-audio-bench:0.2 = GStreamer 1.26.2 as on the stick),
# and a python venv with numpy+scipy ($PY). Everything lands in $OUT (default: ./out next to this script).
#
#   source (ark_adc stand-in): 48 kHz stereo, microphone on L only, R = 0 (docs/KERNEL_612.md:184)
#   chain: audioconvert ! audioresample quality=Q ! audio/x-raw,rate=16000,channels=1
#          ! opusenc bitrate=48000 frame-size=20 complexity=C [audio-type=voice] ! opusdec
# Note: on the unit pulsesrc asks for 16 kHz mono directly, so pipewire-pulse does the 48->16 kHz
# conversion with its own resampler, not GStreamer's; audioresample here is a stand-in.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$HERE/out}; PY=${PY:-python3}
mkdir -p "$OUT"
IMG=${IMG:-p2000-audio-bench:0.2}
say -v Samantha -o "$OUT/say.aiff" \
 "She sells sea shells by the seashore. Six sharp scissors, sixty seven thousand sheets. Please call me back at five fifty five, this is a test of the speech sounds."
"$PY" "$HERE/mksrc.py" "$OUT/say.aiff" "$OUT/src48.wav" "$OUT/tones48.wav"
run() { # name file quality complexity extra
  n=$1; f=$2; q=$3; c=$4; x=$5
  docker run --rm -v "$OUT":/w "$IMG" sh -c "gst-launch-1.0 -q filesrc location=/w/$f ! wavparse ! audioconvert ! audioresample quality=$q ! audio/x-raw,rate=16000,channels=1 ! opusenc bitrate=48000 frame-size=20 complexity=$c $x ! opusdec ! audioconvert ! audio/x-raw,format=S16LE ! wavenc ! filesink location=/w/$n.wav" >/dev/null
}
# resample only (no opus), for the alias test
rs() { n=$1; f=$2; q=$3
  docker run --rm -v "$OUT":/w "$IMG" sh -c "gst-launch-1.0 -q filesrc location=/w/$f ! wavparse ! audioconvert ! audioresample quality=$q ! audio/x-raw,rate=16000,channels=1,format=S16LE ! wavenc ! filesink location=/w/$n.wav" >/dev/null; }
for q in 0 1 4 10; do rs rs_q$q src48.wav $q; rs tone_q$q tones48.wav $q; done
for c in 2 5 10; do run opus_q4_c${c}_generic src48.wav 4 $c ""; done
run opus_q4_c2_voice src48.wav 4 2 "audio-type=voice"
run opus_q4_c5_voice src48.wav 4 5 "audio-type=voice"
run opus_q4_c10_voice src48.wav 4 10 "audio-type=voice"
run opus_q1_c2_generic src48.wav 1 2 ""
# PipeWire's own resampler (what pipewire-pulse runs for the 16 kHz mono microphone stream): armhf pipewire image
docker run --rm -v "$OUT":/w ${PWIMG:-p2000-aec3-pwtest:0.1} sh -c 'for q in 0 2 4 8; do spa-resample -q $q -r 16000 /w/tones48.wav /w/pw_tone_q$q.wav; spa-resample -q $q -r 16000 /w/src48.wav /w/pw_rs_q$q.wav; done' >/dev/null 2>&1 || true
"$PY" "$HERE/analyse.py" "$OUT"
