#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Run by hand: docker run --rm --platform linux/arm/v7 --cpuset-cpus=0 --network none -v <out/stage>:/w:ro <image> sh /w/dm-inside.sh
# CPU of one gst-device-monitor-1.0 list run (what LIVI's audio device monitor runs twice per topology change)
rm -f /etc/pipewire/pipewire.conf.d/*; cp -r /w/etc/. /etc/
export XDG_RUNTIME_DIR=/run/user/0 HOME=/root GST_REGISTRY=/tmp/reg.bin
mkdir -p $XDG_RUNTIME_DIR && chmod 700 $XDG_RUNTIME_DIR
pipewire > /tmp/pw.log 2>&1 & sleep 1
wireplumber > /tmp/wp.log 2>&1 &
pipewire-pulse > /tmp/pp.log 2>&1 &
i=0; while ! pactl info >/dev/null 2>&1 && [ $i -lt 100 ]; do sleep 0.2; i=$((i+1)); done
gst-inspect-1.0 opusenc > /dev/null 2>&1; times
tick() { awk '{print $14+$15}' /proc/$1/stat; }
for k in 1 2 3; do
  a=$(date +%s%3N); gst-device-monitor-1.0 Audio/Sink > /tmp/s.txt 2>/dev/null; gst-device-monitor-1.0 Audio/Source > /tmp/o.txt 2>/dev/null; b=$(date +%s%3N)
  echo "device-monitor refresh (sinks + sources) wall $((b-a)) ms; devices $(grep -c 'Device found' /tmp/s.txt) + $(grep -c 'Device found' /tmp/o.txt)"
done
times
a=$(date +%s%3N); for k in 1 2 3 4 5 6 7 8 9 10; do pactl list short sources > /dev/null; done; b=$(date +%s%3N)
echo "10 x pactl list short sources: wall $((b-a)) ms"
times
