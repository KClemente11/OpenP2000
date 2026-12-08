#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# wp-bench/inside.sh - runs inside the armhf stick root under qemu-user (see bench.sh).
# Starts the services with openp2000-services, using the configuration under /v/etc (a copy of
# files/etc/{pipewire,wireplumber}), but with the two ARK ALSA nodes turned into null nodes of the
# same names and clock settings (no sound card in the container). Then replays a LIVI-like stream
# pattern with GStreamer pulsesink/pulsesrc and prints the CPU ticks (utime+stime, USER_HZ) of
# wireplumber, pipewire and pipewire-pulse per phase. qemu-user ticks are relative numbers only.
#
#   WATCH=1   also run LIVI's two watchers: `pactl subscribe` (one `pactl get-sink-volume` per
#             sink change event) and `gst-device-monitor-1.0 -f Audio/Sink Audio/Source`
#             (two one-shot monitor runs per "Device ...:" line)
#   CYCLES=N  Siri-like cycles (default 4)
#   MICKEEP=1 open the capture stream once before the cycles and keep it running (what LIVI would
#             do if it kept the mic stream open between Siri turns) instead of one per cycle
#   WPDEBUG=1 run wireplumber with event-dispatcher trace logging and count events/hooks
#             (logging costs CPU: do not compare those ticks with a WPDEBUG=0 run)
set -u
CYCLES=${CYCLES:-4}
WATCH=${WATCH:-0}
WPDEBUG=${WPDEBUG:-0}
MICKEEP=${MICKEEP:-0}
export HOME=/root XDG_RUNTIME_DIR=/run/user/0 GST_REGISTRY=/tmp/gst-registry.bin
export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/0/bus PULSE_SERVER=unix:/run/user/0/pulse/native

# ---- configuration of this variant
rm -rf /etc/wireplumber/wireplumber.conf.d /etc/pipewire/pipewire.conf.d /etc/pipewire/pipewire-pulse.conf.d
mkdir -p /etc/wireplumber/wireplumber.conf.d /etc/pipewire/pipewire.conf.d /etc/pipewire/pipewire-pulse.conf.d
cp -r /v/etc/. /etc/
# ALSA PCM sink -> null sink, ALSA PCM source -> silent live audiotestsrc (the null sink has no
# output ports); everything else (names, priorities, clock, extra props) unchanged
for f in /etc/pipewire/pipewire.conf.d/*.conf; do
	sed -i -e 's/api\.alsa\.pcm\.sink/support.null-audio-sink/' \
		-e 's/api\.alsa\.pcm\.source/audiotestsrc node.param.Props = { live = true volume = 0.0 }/' \
		-e 's/api\.alsa\.path *= *"[^"]*"//; s/api\.alsa\.period-size *= *[0-9]*//' "$f"
done
echo 'context.spa-libs = { audiotestsrc = audiotestsrc/libspa-audiotestsrc }' > /etc/pipewire/pipewire.conf.d/00-bench-spa.conf
grep -h -v '^ *#' /etc/pipewire/pipewire.conf.d/*.conf | grep -E 'factory.name|support\.|module\.' | sed 's/^/  conf: /' | cut -c1-150
rm -rf /root/.local/state/wireplumber
[ "$WPDEBUG" = 1 ] && export WIREPLUMBER_DEBUG="2,wp-event-dispatcher:5"
gst-inspect-1.0 pulsesink > /dev/null 2>&1	# registry scan before anything is timed

/usr/local/sbin/openp2000-services start > /tmp/svc.out 2>&1 || { cat /tmp/svc.out; exit 1; }
unset WIREPLUMBER_DEBUG
sleep 3
pid() { cat /run/openp2000-services/$1.pid; }
WP=$(pid wireplumber) PW=$(pid pipewire) PP=$(pid pipewire-pulse)
ticks() { awk '{print $14 + $15}' /proc/$1/stat 2>/dev/null || echo 0; }
snap() { echo "$(ticks $WP) $(ticks $PW) $(ticks $PP)"; }
# report LABEL "before" "after" SECONDS
report() {
	set -- "$1" $2 $3 "$4"
	printf '%-26s wireplumber %4d  pipewire %4d  pipewire-pulse %4d   (ticks in %s s)\n' "$1" $(($5 - $2)) $(($6 - $3)) $(($7 - $4)) "$8"
}
ms() { echo $(( $(date +%s%N) / 1000000 )); }

pactl info 2>/dev/null | grep -E 'Default (Sink|Source)' | sed 's/^/  /'
S0=$(snap)
sleep 10
report "idle (nothing playing)" "$S0" "$(snap)" 10

if [ "$WATCH" = 1 ]; then
	# LIVI's livi-core/src/system_volume.rs: pactl subscribe -> get-sink-volume per sink change
	( pactl subscribe 2>/dev/null | while read -r l; do
		case $l in *"'change' on sink"*) pactl get-sink-volume ark_dac > /dev/null 2>&1; echo x >> /tmp/pactl-reads ;; esac
	done ) &
	# livi-core/src/audio_devices.rs: -f monitor, two one-shot runs per "Device <word>:" line
	( gst-device-monitor-1.0 -f Audio/Sink Audio/Source 2>/dev/null | while read -r l; do
		case $l in "Device "*:*) echo x >> /tmp/gdm-refresh
			timeout 20 gst-device-monitor-1.0 Audio/Sink > /dev/null 2>&1; timeout 20 gst-device-monitor-1.0 Audio/Source > /dev/null 2>&1 ;; esac
	done ) &
	sleep 15
	: > /tmp/pactl-reads; : > /tmp/gdm-refresh
fi

LIVE='audiotestsrc is-live=true wave=silence samplesperbuffer=480 ! audio/x-raw,format=S16LE,rate=48000,channels=2'
play() { # NAME SINKARGS: a playback stream like LIVI's pulsesink outputs
	gst-launch-1.0 -q $LIVE ! pulsesink client-name="$1" $2 > /dev/null 2>&1 &
	echo $!
}
# two parked low-latency outputs (they keep playing silence) and the music stream
P1=$(play parked1 "sync=false buffer-time=90000 latency-time=10000")
P2=$(play parked2 "sync=false buffer-time=90000 latency-time=10000")
sleep 6
S0=$(snap)
M=$(play music "sync=false buffer-time=300000 latency-time=30000")
sleep 6
report "music stream start (6 s)" "$S0" "$(snap)" 6
S0=$(snap)
sleep 10
report "steady: music + 2 parked" "$S0" "$(snap)" 10

# Siri-like cycles: music stops, mic capture opens (pulsesrc, 10 ms fragments), two speech
# outputs one after the other, mic closes, music comes back
mic() { gst-launch-1.0 -q pulsesrc client-name=mic device=ark_adc ! audio/x-raw,rate=16000,channels=1 ! fakesink sync=false > /dev/null 2>&1 & MIC=$!; }
[ "$MICKEEP" = 1 ] && { mic; sleep 5; }
C0=$(snap); t0=$(ms)
i=0
while [ $i -lt "$CYCLES" ]; do
	i=$((i + 1))
	kill $M; wait $M 2> /dev/null
	[ "$MICKEEP" = 1 ] || mic
	sleep 2
	SP=$(play speech "buffer-time=200000 latency-time=10000"); sleep 3
	[ $i = 1 ] && pw-link -l 2> /dev/null | grep -A4 -E '^ark_(adc|dac):(capture|output|playback)_FL' | sed 's/^/  link: /' | cut -c1-120
	kill $SP; wait $SP 2> /dev/null
	sleep 1
	SP=$(play speech "buffer-time=200000 latency-time=10000"); sleep 2; kill $SP; wait $SP 2> /dev/null
	[ "$MICKEEP" = 1 ] || { kill $MIC; wait $MIC 2> /dev/null; }
	sleep 1
	M=$(play music "sync=false buffer-time=300000 latency-time=30000")
	sleep 3
done
C1=$(snap); t1=$(ms)
report "$CYCLES Siri-like cycles" "$C0" "$C1" "$(( (t1 - t0) / 1000 ))"
set -- $C0; a=$1 b=$2 c=$3; set -- $C1
echo "per cycle: wireplumber $(( ($1 - a) / CYCLES ))  pipewire $(( ($2 - b) / CYCLES ))  pipewire-pulse $(( ($3 - c) / CYCLES )) ticks"
[ "$WATCH" = 1 ] && echo "watchers during the cycles: $(wc -l < /tmp/pactl-reads) pactl get-sink-volume runs, $(wc -l < /tmp/gdm-refresh) device-monitor refreshes (x2 runs)"
S0=$(snap)
sleep 10
report "steady again" "$S0" "$(snap)" 10

echo "-- graph at the end (pw-dump counts)"
pw-dump 2>/dev/null > /tmp/dump.json
for t in Node Port Link Client; do printf '  %s %s' "$t" "$(grep -c "\"type\": \"PipeWire:Interface:$t\"" /tmp/dump.json)"; done; echo
pw-link -l 2>/dev/null | grep -c -- '->' | sed 's/^/  port links: /'
echo "-- stream state files written by wireplumber"
ls -l /root/.local/state/wireplumber/ 2>/dev/null | sed 's/^/  /' || echo "  (none)"
grep -c . /root/.local/state/wireplumber/stream-properties 2>/dev/null | sed 's/^/  stream-properties lines: /'
echo "-- wireplumber log (warnings and errors)"
grep -v -E 'wp-event-dispatcher' /tmp/wireplumber.log | grep -E '^[EWC]|warn|crit|error' | sort | uniq -c | sort -rn | head -8 | cut -c1-200
if [ "$WPDEBUG" = 1 ]; then
	echo "-- event dispatcher counts (whole run)"
	echo "  events pushed: $(grep -c 'pushed event' /tmp/wireplumber.log)"
	echo "  hook runs:     $(grep -c 'running hook' /tmp/wireplumber.log)"
	echo "  events by type:"; sed -n 's/.*pushed event (\([^)]*\)).*/\1/p' /tmp/wireplumber.log | sed 's/^<[^>]*>//; s/@.*//' | sort | uniq -c | sort -rn | head -25 | sed 's/^/    /'
	echo "  hook runs by hook:"; sed -n 's/.*running hook <[^>]*>(\([^)]*\)).*/\1/p' /tmp/wireplumber.log | sort | uniq -c | sort -rn | head -40 | sed 's/^/    /'
fi
kill $P1 $P2 $M ${MIC:-} 2> /dev/null
/usr/local/sbin/openp2000-services stop > /dev/null 2>&1
exit 0
