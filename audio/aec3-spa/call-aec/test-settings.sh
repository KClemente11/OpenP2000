#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# 2026 Yoni Gozman
# Offline test of the call-audio settings files read by openp2000-call-aec (no PipeWire, no docker):
#   sh audio/aec3-spa/call-aec/test-settings.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
H=$here/openp2000-call-aec
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export XDG_RUNTIME_DIR=$t OPENP2000_CALL_AEC_CONF=$here/call-aec.conf
export OPENP2000_CALL_AUDIO_FILE=$t/var.conf OPENP2000_CALL_AUDIO_DEFAULT=$t/etc.conf
unset OPENP2000_CALL_AEC_PROFILE OPENP2000_CALL_AEC_GAIN_DB
fails=0
args() { sh "$H" conf 2>&1; }
check() {  # what, got, want
    if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAIL: $1"; echo "   got:  $2"; echo "   want: $3"; fails=$((fails + 1)); fi
}
DEF='aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 3 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 12 p2000.hpf = true }'

check "no files: today's behaviour (aecm, +12 dB)" "$(args)" "$DEF"
: > "$t/var.conf"
check "an empty file: defaults" "$(args)" "$DEF"
printf 'garbage\n not=a key\n=\nECHO_CANCELLER=\n' > "$t/var.conf"
check "garbage lines: defaults" "$(args)" "$DEF"

cat > "$t/var.conf" <<'EOC'
# written by the Call quality page
ECHO_CANCELLER=aec3
ECHO_STRENGTH=strong
NOISE_SUPPRESSION=very-high
VOICE_LEVEL=auto
MIC_BOOST_DB=6
AUTO_BOOST_LIMIT_DB=9
HIGH_PASS=off
EOC
check "all keys: aec3, strong, very high, automatic, no high-pass" "$(args)" \
  'aec.args = { p2000.profile = fast p2000.echo_preset = strong p2000.noise_level = 3 p2000.x.agc = adaptive p2000.max_gain_db = 9 p2000.hpf = false }'

printf 'ECHO_CANCELLER=aec3-full\nVOICE_LEVEL=off\nNOISE_SUPPRESSION=off\nECHO_STRENGTH=gentle\n' > "$t/var.conf"
check "aec3-full, level off, noise off, gentle" "$(args)" \
  'aec.args = { p2000.profile = proven p2000.echo_preset = gentle p2000.x.ns = false p2000.x.agc = off p2000.hpf = true }'

printf 'ECHO_CANCELLER=off\nECHO_STRENGTH=gentle\nMIC_BOOST_DB=0\n' > "$t/var.conf"
check "canceller off keeps the rest; boost 0 is valid" "$(args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aec = off p2000.x.aecm_mode = 2 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 0 p2000.hpf = true }'

printf 'ECHO_CANCELLER=turbo\nECHO_STRENGTH=strong\nMIC_BOOST_DB=25\nAUTO_BOOST_LIMIT_DB=13\nHIGH_PASS=maybe\nVOICE_LEVEL=fixed\nMIC_BOOST_DB=08\nMIC_BOOST_DB=-3\nMIC_BOOST_DB=1 2\nMIC_BOOST_DB=24\nUNKNOWN=1\n' > "$t/var.conf"
check "bad values keep their defaults, good ones count (24 dB, strong AECM)" "$(args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 4 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 24 p2000.hpf = true }'

printf 'MIC_BOOST_DB=3\nHIGH_PASS=off\n' > "$t/etc.conf"
printf 'MIC_BOOST_DB=9' > "$t/var.conf"   # no trailing newline
check "the user's file wins over the image's, key by key; a last line without newline counts" "$(args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 3 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 9 p2000.hpf = false }'
rm -f "$t/var.conf"
check "image default alone" "$(args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 3 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 3 p2000.hpf = false }'

printf 'ECHO_CANCELLER=aec3\nVOICE_LEVEL=auto\nMIC_BOOST_DB=3\n' > "$t/var.conf"
check "OPENP2000_CALL_AEC_PROFILE and _GAIN_DB override the file" "$(OPENP2000_CALL_AEC_PROFILE=aecm OPENP2000_CALL_AEC_GAIN_DB=12 args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 3 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 12 p2000.hpf = false }'
OPENP2000_CALL_AEC_PROFILE=turbo sh "$H" conf >/dev/null 2>&1; check "unknown profile in the environment: exit 1" $? 1
OPENP2000_CALL_AEC_GAIN_DB=99 sh "$H" conf >/dev/null 2>&1; check "gain above 24 in the environment: exit 1" $? 1
sh "$H" conf >/dev/null 2>&1; check "a normal conf: exit 0" $? 0

if [ "$fails" -eq 0 ]; then echo "all settings checks passed"; else echo "$fails FAILED"; exit 1; fi
