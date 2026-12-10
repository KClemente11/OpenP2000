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

check "no files: the shipped behaviour (aecm, +12 dB)" "$(args)" "$DEF"
: > "$t/etc.conf"
check "an empty file: defaults" "$(args)" "$DEF"
printf 'garbage\n not=a key\n=\nECHO_CANCELLER=\n' > "$t/etc.conf"
check "garbage lines: defaults" "$(args)" "$DEF"

cat > "$t/etc.conf" <<'EOC'
# the image's file
ECHO_CANCELLER=aecm
ECHO_STRENGTH=strong
NOISE_SUPPRESSION=very-high
VOICE_LEVEL=auto
MIC_BOOST_DB=6
AUTO_BOOST_LIMIT_DB=9
HIGH_PASS=off
EOC
check "all keys: strong AECM, very high, automatic, no high-pass" "$(args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 4 p2000.noise_level = 3 p2000.x.agc = adaptive p2000.max_gain_db = 9 p2000.hpf = false }'

for ec in aec3 aec3-full off turbo; do
  printf 'ECHO_CANCELLER=%s\nECHO_STRENGTH=gentle\n' "$ec" > "$t/etc.conf"
  check "ECHO_CANCELLER=$ec is ignored: the profile stays aecm" "$(args)" \
    'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 2 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 12 p2000.hpf = true }'
done

printf 'VOICE_LEVEL=off\nNOISE_SUPPRESSION=off\nMIC_BOOST_DB=0\n' > "$t/etc.conf"
check "level off, noise off; boost 0 is valid" "$(args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 3 p2000.x.ns = false p2000.x.agc = off p2000.hpf = true }'

printf 'ECHO_STRENGTH=strong\nMIC_BOOST_DB=25\nAUTO_BOOST_LIMIT_DB=13\nHIGH_PASS=maybe\nVOICE_LEVEL=fixed\nMIC_BOOST_DB=08\nMIC_BOOST_DB=-3\nMIC_BOOST_DB=1 2\nMIC_BOOST_DB=24\nUNKNOWN=1\n' > "$t/etc.conf"
check "bad values keep their defaults, good ones count (24 dB, strong AECM)" "$(args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 4 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 24 p2000.hpf = true }'

printf 'MIC_BOOST_DB=3\nHIGH_PASS=off' > "$t/etc.conf"   # no trailing newline
# what the r5 Call quality page wrote, kept in the NAND state: no longer read
printf 'ECHO_CANCELLER=aec3-full\nVOICE_LEVEL=auto\nMIC_BOOST_DB=9\n' > "$t/var.conf"
check "an r5 user file (aec3-full) is ignored; the image's file counts, last line without newline too" "$(args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 3 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 3 p2000.hpf = false }'

check "OPENP2000_CALL_AEC_PROFILE is ignored; _GAIN_DB overrides the file" "$(OPENP2000_CALL_AEC_PROFILE=proven OPENP2000_CALL_AEC_GAIN_DB=12 args)" \
  'aec.args = { p2000.profile = aecm p2000.x.aecm_mode = 3 p2000.noise_level = 2 p2000.x.agc = fixed p2000.fixed_gain_db = 12 p2000.hpf = false }'
OPENP2000_CALL_AEC_PROFILE=turbo sh "$H" conf >/dev/null 2>&1; check "any profile in the environment: still exit 0" $? 0
OPENP2000_CALL_AEC_GAIN_DB=99 sh "$H" conf >/dev/null 2>&1; check "gain above 24 in the environment: exit 1" $? 1
sh "$H" conf >/dev/null 2>&1; check "a normal conf: exit 0" $? 0

if [ "$fails" -eq 0 ]; then echo "all settings checks passed"; else echo "$fails FAILED"; exit 1; fi
