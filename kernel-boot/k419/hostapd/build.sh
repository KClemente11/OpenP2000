#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Inside the build container: static armhf hostapd from Debian's wpa source.
# $1 = output path.
set -eu
out=$1
rm -rf /tmp/wpa && cp -a /opt/wpa-src/wpa /tmp/wpa
cp /k419/hostapd/hostapd.config /tmp/wpa/hostapd/.config
export PKG_CONFIG_LIBDIR=/usr/lib/arm-linux-gnueabihf/pkgconfig PKG_CONFIG_PATH=
make -s -C /tmp/wpa/hostapd -j"$(nproc)" CC=arm-linux-gnueabihf-gcc \
  EXTRA_CFLAGS="-Os -I/usr/include/libnl3" LDFLAGS="-static" LIBS="-lnl-genl-3 -lnl-3 -lpthread -lm" hostapd >/dev/null
arm-linux-gnueabihf-strip -o "$out" /tmp/wpa/hostapd/hostapd
