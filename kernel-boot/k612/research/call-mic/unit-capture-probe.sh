#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# NEEDS THE USER'S GO-AHEAD BEFORE IT RUNS ON THE UNIT (it records the cabin microphone and, with
# ADCR0_SWEEP=1, writes the capture block's ADCR0 register through devmem). Not run by anyone yet.
# Run on the unit (stick root, PipeWire up, no call in progress). Needs: pw-record (or parecord), devmem.
# Result: /run/mic-probe/*.wav (RAM). Copy them off with the operator's usual ssh/scp, then
#   python3 -I analyse-capture.py mic-*.wav
# Speak as prompted: "She sells sea shells, six sharp scissors" and a few sibilant words, normal call volume.
set -eu
D=/run/mic-probe; mkdir -p $D
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/0}
rec() { # name seconds
  echo ">> $1 ($2 s)"; timeout "$2" pw-record --target ark_adc --rate 48000 --channels 2 --format s16 $D/$1.wav || true; }
echo "Register state (read-only):"
for o in 0x00 0x1C; do printf 'E82000%s = ' "$o"; devmem $((0xE8200000 + o)) 32; done
echo "1. silence: do not speak, music and fan as in a normal call"; sleep 2; rec mic-1-silence 6
echo "2. speech: speak now"; sleep 1; rec mic-2-speech 10
if [ "${ADCR0_SWEEP:-0}" = 1 ]; then
  # The driver wrote ADCR0 = 0x1ff at capture start; a recording is running only while pw-record runs,
  # so write the register again a moment after the stream starts. Values: 0x0ff = mic enhance off,
  # 0x100 = enhance on / gain 0, 0x000 = both off. Meaning of the low byte is not documented.
  for v in 0x0ff 0x100 0x000; do
    ( sleep 2; devmem 0xE820001C 32 $v ) &
    echo "3. ADCR0=$v after 2 s: speak the same sentences"; rec mic-3-adcr0-$v 10; wait
  done
  devmem 0xE820001C 32 0x1ff
fi
echo "done; files:"; ls -l $D
