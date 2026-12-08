#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Inside p2000-aec3-pwtest (armhf under qemu-user): PipeWire 1.4.2 + WirePlumber +
# pipewire-pulse with null nodes named like the unit's (ark_dac, ark_adc) and the unit's
# clock settings, then the helper and the client config. /b = audio/aec3-spa/build (ro),
# /c = audio/aec3-spa/call-aec (ro). Prints what happened; emulated time is not unit time.
# Ends with the helper's failure paths (no canceller may stay behind unless start returned
# 0, stop may be repeated); exits 1 if one of those checks fails.
set -u
export XDG_RUNTIME_DIR=/run/user/0
mkdir -p "$XDG_RUNTIME_DIR" /etc/pipewire/pipewire.conf.d /etc/openp2000
cat > /etc/pipewire/pipewire.conf.d/50-test.conf <<'CONF'
context.properties = { default.clock.rate = 48000 default.clock.allowed-rates = [ 44100 48000 ]
                       default.clock.quantum = 1024 default.clock.min-quantum = 1024 default.clock.max-quantum = 2048 }
context.objects = [
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = ark_dac
      media.class = Audio/Sink audio.rate = 48000 audio.channels = 2 audio.position = [ FL FR ]
      priority.driver = 2000 priority.session = 2000 } }
  { factory = adapter args = { factory.name = support.null-audio-sink node.name = ark_adc
      media.class = Audio/Source/Virtual audio.rate = 48000 audio.channels = 2 audio.position = [ FL FR ]
      priority.driver = 1500 priority.session = 1500 } }
]
CONF
cp /b/libspa-aec-p2000.so /usr/lib/arm-linux-gnueabihf/spa-0.2/aec/
cp /c/openp2000-call-aec /usr/local/bin/
cp /c/call-aec.conf /etc/openp2000/call-aec.conf
sed 's|node.latency   = 480/16000|node.latency   = 320/16000|' /c/call-aec.conf > /etc/openp2000/call-aec-320.conf
pipewire > /tmp/pipewire.log 2>&1 &
sleep 3
wireplumber > /tmp/wireplumber.log 2>&1 &
sleep 5
pipewire-pulse > /tmp/pulse.log 2>&1 &
sleep 3
echo "== daemon: $(pactl info 2>&1 | grep -E 'Server Name|Default S' | tr '\n' ';')"
echo "== sources before: $(pactl list short sources | awk '{print $2}' | tr '\n' ' ')"

cpu_ticks() { awk '{print $14 + $15}' "/proc/$1/stat" 2>/dev/null; }
# 10 s of noise to the DAC, like music playing.
music() { ( head -c 1920000 /dev/urandom | paplay --raw --rate=48000 --channels=2 --format=s16le -d ark_dac 2>/dev/null ) & music_pid=$!; }

for variant in 480 320; do
    conf=/etc/openp2000/call-aec.conf
    [ "$variant" = 320 ] && conf=/etc/openp2000/call-aec-320.conf
    echo "===== node.latency = $variant/16000"
    export OPENP2000_CALL_AEC_CONF=$conf
    t0=$(date +%s%N)
    PIPEWIRE_DEBUG="2,mod.echo-cancel:4" openp2000-call-aec start
    echo "start exit=$? after $(( ($(date +%s%N) - t0) / 1000000 )) ms (emulated)"
    pid=$(cat "$XDG_RUNTIME_DIR/openp2000-call-aec.pid")
    echo "sources: $(pactl list short sources | awk '{print $2}' | tr '\n' ' ')"
    grep -E "Setting node latency|aec-p2000" "$XDG_RUNTIME_DIR/openp2000-call-aec.log" | sed 's/^/  log: /' | head -4
    # A: music only, nobody reads the canceller's source.
    music; sleep 2
    a0=$(cpu_ticks "$pid"); sleep 5; a1=$(cpu_ticks "$pid")
    pw-top -b -n 2 2>/dev/null | awk '/^[SRIC ]/ {l[++n]=$0} END {for (i = int(n/2) + 1; i <= n; i++) print "  pw-top(music only): " l[i]}' | grep -E "QUANT|ark_|p2000|paplay" | cut -c1-110
    wait "$music_pid"
    # B: music and a reader on the canceller's source, like a call.
    music; sleep 1
    b0=$(cpu_ticks "$pid")
    timeout 8 parec -d p2000_mic --rate=16000 --channels=1 --format=s16le --latency-msec=60 > /tmp/mic.raw 2>/dev/null
    b1=$(cpu_ticks "$pid")
    echo "canceller process CPU ticks: music only 5 s = $((a1 - a0)), with a reader 8 s = $((b1 - b0))"
    echo "reader got $(($(wc -c < /tmp/mic.raw) / 2)) samples in 8 s (16 kHz: 128000 expected, less the stream start)"
    wait "$music_pid"
    echo "ring overruns logged by the module: $(grep -c 'ringbuffer xrun' "$XDG_RUNTIME_DIR/openp2000-call-aec.log")"
    openp2000-call-aec stop
    sleep 1
    # PID 1 of this container does not reap, so a killed canceller stays as a zombie (state Z).
    echo "after stop: sources: $(pactl list short sources | awk '{print $2}' | tr '\n' ' '); process state: $(awk '/^State/ {print $2}' "/proc/$pid/status" 2>/dev/null || echo gone)"
done

echo "===== helper robustness"
unset OPENP2000_CALL_AEC_CONF
conf=$XDG_RUNTIME_DIR/openp2000-call-aec.conf   # what the helper hands to pipewire -c
fails=0
# Canceller processes alive now (a killed one stays as a zombie here: empty cmdline, not counted).
cancellers() {
    n=0
    for p in /proc/[0-9]*; do
        { tr '\0' ' ' < "$p/cmdline"; } 2>/dev/null | grep -q -- "pipewire -c $conf" && n=$((n + 1))
    done
    echo "$n"
}
check() {  # what, got, want
    if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAIL: $1 (got '$2', want '$3')"; fails=$((fails + 1)); fi
}
wait_cancellers() {  # want, tenths
    i=0
    while [ "$(cancellers)" != "$1" ] && [ "$i" -lt "$2" ]; do sleep 0.1; i=$((i + 1)); done
}
files() { ls "$XDG_RUNTIME_DIR"/openp2000-call-aec.pid "$XDG_RUNTIME_DIR"/openp2000-call-aec.ready 2>/dev/null | wc -l; }
check "nothing runs before the checks" "$(cancellers)" 0

OPENP2000_CALL_AEC_SOURCE=no_such_source OPENP2000_CALL_AEC_WAIT_DS=20 openp2000-call-aec start 2>/dev/null
check "start returns 1 when the source does not appear" $? 1
check "  and leaves no canceller" "$(cancellers)" 0
check "  and no pid or ready file" "$(files)" 0

OPENP2000_CALL_AEC_SOURCE=no_such_source OPENP2000_CALL_AEC_WAIT_DS=600 openp2000-call-aec start 2>/dev/null &
h=$!
wait_cancellers 1 100
check "a waiting start has its canceller running" "$(cancellers)" 1
kill -9 "$h"; wait "$h" 2>/dev/null
wait_cancellers 0 50
check "a start killed with SIGKILL leaves no canceller (guard)" "$(cancellers)" 0
check "  and no pid or ready file" "$(files)" 0

OPENP2000_CALL_AEC_SOURCE=no_such_source OPENP2000_CALL_AEC_WAIT_DS=600 openp2000-call-aec start 2>/dev/null &
h=$!
wait_cancellers 1 100
kill -TERM "$h"; wait "$h"
check "a start that gets SIGTERM returns 1" $? 1
check "  and leaves no canceller" "$(cancellers)" 0

OPENP2000_CALL_AEC_CONF=/nonexistent.conf openp2000-call-aec start 2>/dev/null
check "start returns 1 without a config" $? 1
printf 'context.modules = [ { name = libpipewire-module-no-such-module } ]\n' > /tmp/broken.conf
OPENP2000_CALL_AEC_CONF=/tmp/broken.conf OPENP2000_CALL_AEC_WAIT_DS=100 openp2000-call-aec start 2>/dev/null
check "start returns 1 when the canceller exits by itself" $? 1
check "  and no pid or ready file" "$(files)" 0

OPENP2000_CALL_AEC_PROFILE=turbo openp2000-call-aec start 2>/dev/null
check "start returns 1 for an unknown profile" $? 1
check "  and leaves no canceller" "$(cancellers)" 0
OPENP2000_CALL_AEC_GAIN_DB=99 openp2000-call-aec start 2>/dev/null
check "start returns 1 for a gain above 24" $? 1
check "  and leaves no canceller" "$(cancellers)" 0
OPENP2000_CALL_AEC_PROFILE=aecm OPENP2000_CALL_AEC_GAIN_DB=3 openp2000-call-aec start
check "start with profile aecm and 3 dB returns 0" $? 0
check "  the canceller's config says aecm and 3 dB" "$(grep -c 'p2000.profile = aecm .*p2000.fixed_gain_db = 3 ' "$conf")" 1
check "  with one canceller" "$(cancellers)" 1
openp2000-call-aec stop
openp2000-call-aec start
check "a normal start returns 0" $? 0
check "  the default profile is aecm (the settings defaults)" "$(grep -c 'p2000.profile = aecm .*p2000.fixed_gain_db = 12 ' "$conf")" 1
# every value the Call quality page can write must be accepted by the engine (a rejected key makes the module exit)
for set in 'ECHO_CANCELLER=aec3 ECHO_STRENGTH=strong NOISE_SUPPRESSION=very-high VOICE_LEVEL=auto AUTO_BOOST_LIMIT_DB=9 HIGH_PASS=off' \
           'ECHO_CANCELLER=aec3-full ECHO_STRENGTH=gentle NOISE_SUPPRESSION=off VOICE_LEVEL=off' \
           'ECHO_CANCELLER=off NOISE_SUPPRESSION=low MIC_BOOST_DB=24' \
           'ECHO_CANCELLER=aecm ECHO_STRENGTH=gentle NOISE_SUPPRESSION=moderate VOICE_LEVEL=fixed MIC_BOOST_DB=0'; do
    printf '%s\n' $set > /tmp/call-audio.conf
    OPENP2000_CALL_AUDIO_FILE=/tmp/call-audio.conf openp2000-call-aec start
    check "settings file '$set': start returns 0" $? 0
    check "  with one canceller" "$(cancellers)" 1
    echo "  engine: $(grep -h 'canceller=' "$XDG_RUNTIME_DIR/openp2000-call-aec.log" | tail -n 1 | cut -c1-160)"
done
rm -f /tmp/call-audio.conf
check "  with one canceller" "$(cancellers)" 1
openp2000-call-aec status; check "  and status 0" $? 0
sleep 1
check "  which the guard leaves alone" "$(cancellers)" 1
openp2000-call-aec start
check "a second start returns 0" $? 0
wait_cancellers 1 20
check "  and replaces the canceller instead of adding one" "$(cancellers)" 1
openp2000-call-aec stop; check "stop returns 0" $? 0
check "  and the canceller is gone" "$(cancellers)" 0
openp2000-call-aec status; check "  and status 1" $? 1
openp2000-call-aec stop; check "a second stop returns 0" $? 0
check "  and leaves no file" "$(files)" 0
echo 999999 > "$XDG_RUNTIME_DIR/openp2000-call-aec.pid"
openp2000-call-aec stop; check "stop with a stale pid file returns 0" $? 0
check "  and removes it" "$(files)" 0
check "the microphone source is gone" "$(pactl list short sources | awk '$2 == "p2000_mic"' | wc -l)" 0
echo "helper robustness: $fails failed"
[ "$fails" = 0 ]
