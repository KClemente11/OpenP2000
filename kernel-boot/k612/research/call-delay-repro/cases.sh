#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# The cases of ../audio-first-stream-and-call-delay-20261215.md, then the analyses.
# REPRO_BIN must be set (see run.sh). About 15 minutes.
set -u
H=$(cd "$(dirname "$0")" && pwd)
C=$H/case.sh
# call: a 2.5 s stall of the whole call process 6 s in; a 2 s stall at its start; a busy loop (HOG=1)
$C r6-stall call 6 2500 0 r6.env REPRO_SECONDS=24
$C new-stall call 6 2500 0 new.env REPRO_SECONDS=24
$C r6-startstall call 0 2000 0 r6.env REPRO_SECONDS=16
$C new-startstall call 0 2000 0 new.env REPRO_SECONDS=16
$C r6-hog call 6 0 1 r6.env REPRO_SECONDS=20
$C new-hog call 6 0 1 new.env REPRO_SECONDS=20
$C new-hog-stall call 6 2500 1 new.env REPRO_SECONDS=20
$C new80-hog-stall call 6 2500 1 new.env REPRO_SECONDS=20 LIVI_AUDIO_REALTIME_MAX_DELAY_MS=80
# a new stream while music plays: cold, prewarmed (with the microphone), a navigation prompt
$C st-cold stutter 0 0 1 r6.env REPRO_SECONDS=14
$C st-warm stutter 0 0 1 r6.env REPRO_SECONDS=14 REPRO_PREWARM=1 LIVI_UPLINK_PREWARM=mic_bus.monitor
$C st-nav-cold stutter 0 0 1 r6.env REPRO_SECONDS=14 REPRO_PREWARM=1 REPRO_PT=101 REPRO_LATENCY_MS=60
$C st-nav-warm stutter 0 0 1 r6.env REPRO_SECONDS=14 REPRO_PREWARM=1 REPRO_PT=101 REPRO_LATENCY_MS=60 LIVI_AUDIO_WARM_ACROSS_TYPES=1
$C mem stutter 0 0 0 r6.env REPRO_SECONDS=10 REPRO_PREWARM=1 REPRO_PREWARM_RATES=24000,16000,48000 LIVI_AUDIO_WARM_MAX=3 LIVI_UPLINK_PREWARM=mic_bus.monitor
O=${REPRO_OUT:-$PWD/out}
python3 "$H/analyse.py" "$O" r6-stall new-stall r6-startstall new-startstall r6-hog new-hog new-hog-stall new80-hog-stall
python3 "$H/stutter.py" "$O" st-cold st-warm st-nav-cold st-nav-warm mem
