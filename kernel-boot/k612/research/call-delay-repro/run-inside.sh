#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Inside the armhf stick-root container (run.sh): one reproducer case.
# run-inside.sh TAG MODE STALL_AT_S STALL_MS HOG   (MODE call|stutter; HOG 0|1)
set -u
TAG=$1 MODE=$2 STALL_AT=$3 STALL_MS=$4 HOG=$5
O=/out; B=/w/call_delay_repro
rm -f /etc/pipewire/pipewire.conf.d/*; cp -r /w/etc/. /etc/
export XDG_RUNTIME_DIR=/run/user/0 HOME=/root GST_REGISTRY=/tmp/reg.bin
mkdir -p $XDG_RUNTIME_DIR && chmod 700 $XDG_RUNTIME_DIR
pipewire > /tmp/pw.log 2>&1 &
sleep 1
wireplumber > /tmp/wp.log 2>&1 &
pipewire-pulse > /tmp/pp.log 2>&1 &
i=0; while ! pactl info >/dev/null 2>&1 && [ $i -lt 100 ]; do sleep 0.2; i=$((i+1)); done
gst-inspect-1.0 opusenc > /dev/null 2>&1   # registry outside the measurement
[ "$HOG" = 1 ] && { nice -n 0 sh -c 'while :; do :; done' & HOGPID=$!; }
ms() { date +%s%3N; }
paplay -d mic_bus /w/clicks48.wav &
PLAY=$!
parec -d ark_dac.monitor --raw --format=s16le --rate=48000 --channels=2 > $O/$TAG.raw &
REC=$!
echo "rec_start $(ms)" > $O/$TAG.meta
if [ "$MODE" = call ]; then
	REPRO_ROLE=receive REPRO_PORT=47000 $B > $O/$TAG.rx.txt 2> $O/$TAG.rx.err &
	RX=$!
	sleep 0.5
	REPRO_ROLE=call REPRO_PORT=47000 REPRO_INPUT_DEVICE=mic_bus.monitor $B > /dev/null 2> $O/$TAG.err &
	P=$!
	# the stall: counted from the start of the push schedule
	i=0; while ! grep -q 'push t0' $O/$TAG.err 2>/dev/null && [ $i -lt 600 ]; do sleep 0.1; i=$((i+1)); done
	if [ "$STALL_MS" -gt 0 ]; then
		sleep "$STALL_AT"
		echo "stall_start $(ms)" >> $O/$TAG.meta
		kill -STOP $P; sleep "$(awk "BEGIN{print $STALL_MS/1000}")"; kill -CONT $P
		echo "stall_end $(ms)" >> $O/$TAG.meta
	fi
	wait $P; wait $RX
else
	REPRO_ROLE=stutter REPRO_INPUT_DEVICE=mic_bus.monitor $B > /dev/null 2> $O/$TAG.err &
	P=$!
	top -b -d 1 -n 40 > $O/$TAG.top 2>&1 &
	TOP=$!
	wait $P
	kill $TOP 2>/dev/null
fi
kill $REC $PLAY 2>/dev/null
[ "$HOG" = 1 ] && kill $HOGPID
grep -h 'pid\|ERR\|err' /tmp/pp.log | tail -3 >> $O/$TAG.meta
cp /tmp/pw.log $O/$TAG.pw.log
echo done
