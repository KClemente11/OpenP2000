#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Yoni Gozman
# Run the web UI on this Mac against a mock unit: mock tree, mock livi-core
# socket, mock DSP backend; write actions on. Open http://127.0.0.1:8080
# (or http://127.0.0.1:8080/?demo for a simulated auto-tune measurement).
# Pairing code: 123456 (fixed for the mock only; the unit draws a new random one).
set -eu
cd "$(dirname "$0")"
make -s
T=${TMPDIR:-/tmp}/openp2000-webui-mock
mkdir -p "$T"
python3 -I mock/mktree.py "$T/tree" > /dev/null
SOCK=build/core.sock	# relative: macOS AF_UNIX paths are limited to 104 bytes
python3 -I mock/core.py "$SOCK" > "$T/core.out" 2>&1 &
CORE=$!
trap 'kill $CORE 2>/dev/null' EXIT INT TERM
echo "open http://127.0.0.1:${PORT:-8080}  (pairing code 123456)"
OPENP2000_DSP_STATE=$T/dsp.json OPENP2000_TESTSIGNAL_RUN=$T ./build/host/openp2000-webui --listen 127.0.0.1:"${PORT:-8080}" --prefix "$T/tree" \
	--core-sock "$SOCK" --dsp "$PWD/mock/openp2000-dsp" --tone "$PWD/mock/openp2000-testsignal" --pair-file "$T/pair-code" --pair-code 123456 \
	--host localhost --write --no-idle
