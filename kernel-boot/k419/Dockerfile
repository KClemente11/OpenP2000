# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# p2000-k419:0.3 - build environment for the ArkMicro Linux 4.19 tree as kept by yogihybo's
# P305 project (github.com/yogihybo/linux-arkmicro) and for the Linux 6.12 kernels
# (kernel-boot/k612), plus the userspace for their initramfs: Debian's static BusyBox (armel)
# and a static hostapd built from Debian's signed wpa source package (armhf, libnl). 0.3 adds
# squashfs-tools 4.5.1 (lz4, zstd, -tar) and ubi_reader for the root image builds.
#
# Pinned: the base image by digest (debian:bookworm-20261104, arm64 and amd64) and every
# package by the snapshot.debian.org time DEBIAN_SNAPSHOT (the time the reference image
# 07b8799e... was built, 2026-11-19 09:49 UTC). Python packages by version.
#
#   docker build -t p2000-k419:0.3 kernel-boot/k419      (release/build-release.sh does this)
FROM debian:bookworm-20261104@sha256:268fb24c39bca92d326dd83ea3abebe4a3f7751c804ffef23bb6d857dd343ff8
ARG DEBIAN_SNAPSHOT=20261119T094900Z
RUN printf 'Types: deb deb-src\nURIs: http://snapshot.debian.org/archive/debian/%s\nSuites: bookworm bookworm-updates\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\n\nTypes: deb deb-src\nURIs: http://snapshot.debian.org/archive/debian-security/%s\nSuites: bookworm-security\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\n' \
      "$DEBIAN_SNAPSHOT" "$DEBIAN_SNAPSHOT" > /etc/apt/sources.list.d/debian.sources \
    && printf 'Acquire::Check-Valid-Until "false";\nAcquire::Retries "8";\nAcquire::http::Timeout "60";\n' > /etc/apt/apt.conf.d/80snapshot \
    && echo "$DEBIAN_SNAPSHOT" > /etc/debian-snapshot
RUN dpkg --add-architecture armel && dpkg --add-architecture armhf \
    && apt-get update && apt-get install -y --no-install-recommends \
      gcc-arm-linux-gnueabihf binutils-arm-linux-gnueabihf make bc bison flex libssl-dev libelf-dev \
      gcc libc6-dev ca-certificates git python3 file lzop xz-utils cpio device-tree-compiler kmod \
      dpkg-dev pkg-config libc6-dev:armhf libnl-3-dev:armhf libnl-genl-3-dev:armhf \
      squashfs-tools python3-pip \
    && cd /opt && apt-get download busybox-static:armel && dpkg-deb -x busybox-static_*_armel.deb /opt/busybox-armel \
    && mkdir -p /opt/wpa-src && cd /opt/wpa-src && apt-get source --download-only wpa \
    && dpkg-source -x wpa_*.dsc wpa \
    && python3 -m pip install --no-cache-dir --break-system-packages \
      ubi-reader==0.8.13 lzallright==0.2.6 cryptography==46.0.7 cffi==2.1.0 pycparser==3.0 typing-extensions==4.16.0 \
    && rm -rf /var/lib/apt/lists/*
