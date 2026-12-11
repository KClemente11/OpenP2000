#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build a minimal FFmpeg (AAC decoders only) and the matching gst-libav plugin
# for the stick root image (Debian 13 trixie armhf, GStreamer 1.26), offline
# from the unit. Output, in the ignored build tree:
#
#   kernel-boot/build/k612/ffmpeg-slim/ffmpeg-slim.tar   overlay of / (usr/lib/<multiarch>/...)
#   kernel-boot/build/k612/ffmpeg-slim/{SHA256SUMS,MANIFEST.txt,build.log,configure-license.txt}
#
# ../build.sh installs the overlay and adds the plugin to the allow-list when
# the tar exists (see there). Nothing here touches the unit.
#
# Why four libraries: gst-libav's meson build requires libavcodec, libavutil,
# libavformat and libavfilter. With --disable-everything the last two have no
# codecs/formats/filters and are tiny; they only satisfy the linker (their
# elements simply do not register). libswresample/libswscale are disabled.
# Licence: no --enable-gpl, no --enable-nonfree, no --enable-version3: the
# libraries are LGPL-2.1-or-later (configure prints "License: LGPL version 2.1
# or later", saved in configure-license.txt); gst-libav is LGPL-2.0-or-later.
# Both may be loaded by the GPL-3.0 livi-gst-host.
#
# Versions are pinned and the source tarballs are checked against these sha256
# values (gst-libav: the value published by GStreamer next to the tarball;
# FFmpeg: computed on the first download from ffmpeg.org, 2026-11-24).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT="$HERE/../../../build/k612/ffmpeg-slim"
# the stick root's base and package snapshot (rootfs/build.sh), so that the -dev packages are the
# image's GStreamer; DEBIAN_SNAPSHOT=none uses the live archive
BASE=${ROOTFS_BASE:-debian:trixie-20261104-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2}
DEBIAN_SNAPSHOT=${DEBIAN_SNAPSHOT:-$(sed -n 's/^DEBIAN_SNAPSHOT=${DEBIAN_SNAPSHOT:-\([0-9TZ]*\)}$/\1/p' "$HERE/../build.sh")}
[ -n "$DEBIAN_SNAPSHOT" ] || { echo "no DEBIAN_SNAPSHOT (rootfs/build.sh)" >&2; exit 1; }
FFMPEG_VER=7.1.1
FFMPEG_SHA=733984395e0dbbe5c046abda2dc49a5544e7e0e1e2366bba849222ae9e3a03b1
GSTLIBAV_VER=1.26.2
GSTLIBAV_SHA=2eceba9cae4c495bb4ea134c27f010356036f1fa1972db5f54833f5f6c9f8db0
# AAC_DECODERS: FFmpeg decoder names; "aac" is the float decoder (NEON), "aac_fixed" the integer one.
AAC_DECODERS=${AAC_DECODERS:-aac,aac_fixed}
# The unit is a Cortex-A5 with NEON and VFPv4-D16.
CPUFLAGS="-mcpu=cortex-a5 -mfpu=neon-vfpv4 -mfloat-abi=hard"
mkdir -p "$OUT"
NAME=p2000-ffmpeg-slim-$$
trap 'docker rm -f "$NAME" >/dev/null 2>&1 || true' EXIT
# FFSLIM_DL=<directory> (optional): already downloaded archives (checked against the hashes all the same)
DL=${FFSLIM_DL:-$OUT/empty-dl}; mkdir -p "$DL"
docker run --platform linux/arm/v7 --name "$NAME" -v "$HERE":/ffs:ro -v "$DL":/dl:ro \
	-e FFMPEG_VER=$FFMPEG_VER -e FFMPEG_SHA=$FFMPEG_SHA -e GSTLIBAV_VER=$GSTLIBAV_VER -e GSTLIBAV_SHA=$GSTLIBAV_SHA \
	-e AAC_DECODERS="$AAC_DECODERS" -e CPUFLAGS="$CPUFLAGS" -e DEBIAN_SNAPSHOT="$DEBIAN_SNAPSHOT" "$BASE" sh -ec '
	export DEBIAN_FRONTEND=noninteractive
	if [ "$DEBIAN_SNAPSHOT" != none ]; then
		printf "Types: deb\nURIs: http://snapshot.debian.org/archive/debian/%s\nSuites: trixie trixie-updates\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.pgp\n\nTypes: deb\nURIs: http://snapshot.debian.org/archive/debian-security/%s\nSuites: trixie-security\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.pgp\n" \
			$DEBIAN_SNAPSHOT $DEBIAN_SNAPSHOT > /etc/apt/sources.list.d/debian.sources
		printf "Acquire::Check-Valid-Until \"false\";\nAcquire::Retries \"8\";\nAcquire::http::Timeout \"60\";\n" > /etc/apt/apt.conf.d/80snapshot
	fi
	apt-get update -q
	# build tools; the -dev packages must be the same GStreamer as the image (1.26.x)
	apt-get install -y -q --no-install-recommends build-essential meson ninja-build pkg-config curl ca-certificates xz-utils python3 \
		libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libglib2.0-dev
	echo "build GStreamer: $(pkg-config --modversion gstreamer-1.0 gstreamer-audio-1.0)"
	MA=$(gcc -print-multiarch)
	mkdir -p /src /out/stage && cd /src
	if [ -f /dl/ffmpeg-$FFMPEG_VER.tar.xz ]; then cp /dl/ffmpeg-$FFMPEG_VER.tar.xz .; else curl -fsSLO https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VER.tar.xz; fi
	if [ -f /dl/gst-libav-$GSTLIBAV_VER.tar.xz ]; then cp /dl/gst-libav-$GSTLIBAV_VER.tar.xz .; else curl -fsSLO https://gstreamer.freedesktop.org/src/gst-libav/gst-libav-$GSTLIBAV_VER.tar.xz; fi
	echo "$FFMPEG_SHA  ffmpeg-$FFMPEG_VER.tar.xz
$GSTLIBAV_SHA  gst-libav-$GSTLIBAV_VER.tar.xz" | sha256sum -c -
	tar -xf ffmpeg-$FFMPEG_VER.tar.xz && tar -xf gst-libav-$GSTLIBAV_VER.tar.xz
	cd ffmpeg-$FFMPEG_VER
	./configure --prefix=/usr --libdir=/usr/lib/$MA --incdir=/usr/include/ffmpeg-slim \
		--disable-everything --disable-programs --disable-doc --disable-network --disable-autodetect \
		--disable-debug --disable-static --enable-shared --enable-pic \
		--disable-swresample --disable-swscale --disable-avdevice --disable-postproc \
		--enable-avcodec --enable-avformat --enable-avfilter --enable-avutil \
		--enable-decoder=$AAC_DECODERS --enable-parser=aac \
		--arch=arm --cpu=cortex-a5 --enable-neon --enable-vfp --enable-thumb --disable-armv5te \
		--extra-cflags="$CPUFLAGS -O3" --extra-ldflags="-Wl,-O1,--as-needed"
	( cd /src/ffmpeg-$FFMPEG_VER && make -j$(nproc) && make DESTDIR=/out/stage install && make install )
	grep -E "^(CONFIG_(GPL|NONFREE|VERSION3|LGPL)|CONFIG_.*_DECODER=yes)" /src/ffmpeg-$FFMPEG_VER/ffbuild/config.mak | tr "\n" " "; echo
	# configure also prints "License: LGPL version 2.1 or later" (in build.log); config.h records it
	{ grep -E "define (FFMPEG_LICENSE|CONFIG_THIS_YEAR|FFMPEG_CONFIGURATION)" /src/ffmpeg-$FFMPEG_VER/config.h; } > /out/configure-license.txt
	ldconfig
	cd /src/gst-libav-$GSTLIBAV_VER
	meson setup build --prefix=/usr --libdir=lib/$MA --buildtype=release -Dtests=disabled -Ddoc=disabled \
		-Dc_args="$CPUFLAGS" -Dpackage-origin="p2000 research build"
	ninja -C build
	DESTDIR=/out/stage ninja -C build install
	cd /out/stage
	mkdir -p etc
	{ echo "FFmpeg $FFMPEG_VER (sha256 $FFMPEG_SHA) and gst-libav $GSTLIBAV_VER (sha256 $GSTLIBAV_SHA), AAC decoders only: $AAC_DECODERS"
	  grep FFMPEG_LICENSE /src/ffmpeg-$FFMPEG_VER/config.h; echo "built by kernel-boot/k612/rootfs/ffmpeg-slim/build.sh"; } > etc/ffmpeg-slim.info
	# runtime payload only: shared libraries (strip), plugin; no headers, pkg-config, static libs
	rm -rf usr/include usr/share usr/lib/$MA/pkgconfig
	find . -name "*.a" -delete
	find . -type f -name "*.so*" -exec strip --strip-unneeded {} +
	find . -name "*.la" -delete
	echo "--- payload"; find . -type f -o -type l | sort | xargs ls -l
	echo "--- NEEDED"; for f in usr/lib/$MA/libav*.so.*.* usr/lib/$MA/gstreamer-1.0/libgstlibav.so; do echo $f; readelf -d $f | sed -n "s/.*(NEEDED).*\[\(.*\)\]/    \1/p"; done
	readelf -A usr/lib/$MA/libavcodec.so.*.*.* | grep -E "Tag_CPU_name|Tag_FP_arch|Tag_Advanced_SIMD_arch" || true
	# fixed times: the same bytes on every build (the root build sets its own times anyway)
	tar -C /out/stage --owner=0 --group=0 --numeric-owner --sort=name --mtime=@0 -cf /out/ffmpeg-slim.tar .
	cp /src/ffmpeg-$FFMPEG_VER/config.h /out/ffmpeg-config.h
	( cd /out/stage; find . -type f | sort | xargs sha256sum ) > /out/MANIFEST.txt
	printf "%s  ffmpeg-%s.tar.xz\n%s  gst-libav-%s.tar.xz\n" $FFMPEG_SHA $FFMPEG_VER $GSTLIBAV_SHA $GSTLIBAV_VER > /out/SOURCES.sha256
' > "$OUT/build.log" 2>&1 || { tail -n 40 "$OUT/build.log" >&2; exit 1; }
for f in ffmpeg-slim.tar MANIFEST.txt SOURCES.sha256 configure-license.txt ffmpeg-config.h; do docker cp "$NAME:/out/$f" "$OUT/$f"; done
(cd "$OUT" && shasum -a 256 ffmpeg-slim.tar > ffmpeg-slim.tar.sha256 && cat ffmpeg-slim.tar.sha256 SOURCES.sha256 && ls -l ffmpeg-slim.tar && sed -n '/--- payload/,$p' build.log)
