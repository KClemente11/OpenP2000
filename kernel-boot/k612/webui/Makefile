# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Yoni Gozman
# openp2000-webui prototype. Host: `make` (cc), `make test`.
# armv7 musl static for the unit: ./build-armv7.sh (p2000-dropbear-musl container).
CC ?= cc
CFLAGS ?= -Os -Wall -Wextra -Wno-unused-parameter -std=gnu11
B ?= build/host
SRC = src/webui.c src/util.c src/status.c src/core.c src/dsp.c src/mdns.c src/wifi.c src/carplay.c

all: $(B)/openp2000-webui $(B)/openp2000-testsignal

build/assets.h: ui/index.html ui/tune.js tools/mkassets.py
	@mkdir -p build
	python3 tools/mkassets.py ui $@

$(B)/openp2000-webui: $(SRC) src/*.h build/assets.h
	@mkdir -p $(B)
	$(CC) $(CFLAGS) -Ibuild -Isrc -o $@ $(SRC) $(LDFLAGS)

$(B)/openp2000-testsignal: src/testsignal.c
	@mkdir -p $(B)
	$(CC) $(CFLAGS) -o $@ src/testsignal.c $(LDFLAGS) -lm

test: all
	node tests/test_tune.mjs
	python3 -I tests/test_webui.py -v
	python3 -I tests/test_testsignal.py -v

clean:
	rm -rf build

.PHONY: all test clean
