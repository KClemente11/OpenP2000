#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Yoni Gozman
# openp2000-webui for the unit: armv7 (Debian armhf defaults: armv7-a, Thumb-2,
# VFPv3-D16, hard float; runs on the ARK1668 Cortex-A5), static, musl, -Os.
# Uses the musl toolchain image from the Dropbear work (p2000-dropbear-musl:
# arm-linux-gnueabihf-gcc 11 + musl in /opt/p2000-musl). Writes build/armv7/.
# The page header (build/assets.h) is generated on the host first (python3).
set -eu
cd "$(dirname "$0")"
IMAGE=${IMAGE:-p2000-dropbear-musl:1.2.6}
make -s build/assets.h
mkdir -p build/armv7
docker run --rm -v "$PWD":/w:ro -v "$PWD/build/armv7":/out "$IMAGE" sh -euc '
	cd /w
	/opt/p2000-musl/bin/musl-gcc -static -Os -std=gnu11 -Wall -Wextra -Wno-unused-parameter -Werror \
		-ffunction-sections -fdata-sections -Wl,--gc-sections -fno-asynchronous-unwind-tables -fno-ident \
		-Ibuild -Isrc -o /out/openp2000-webui src/webui.c src/util.c src/status.c src/core.c src/dsp.c src/mdns.c
	arm-linux-gnueabihf-strip -s /out/openp2000-webui
	arm-linux-gnueabihf-size /out/openp2000-webui
	file /out/openp2000-webui 2>/dev/null || true
	sha256sum /out/openp2000-webui
'
ls -l build/armv7/openp2000-webui
