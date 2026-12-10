# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Build environment for the ArkMicro Linux 4.19 tree as kept by yogihybo's P305 project (github.com/yogihybo/linux-arkmicro),
# plus the userspace for its initramfs: Debian's static BusyBox (armel) and a
# static hostapd built from Debian's signed wpa source package (armhf, libnl).
FROM debian:bookworm
RUN dpkg --add-architecture armel && dpkg --add-architecture armhf \
    && sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/debian.sources \
    && apt-get update && apt-get install -y --no-install-recommends \
      gcc-arm-linux-gnueabihf binutils-arm-linux-gnueabihf make bc bison flex libssl-dev libelf-dev \
      gcc libc6-dev ca-certificates git python3 file lzop xz-utils cpio device-tree-compiler kmod \
      dpkg-dev pkg-config libc6-dev:armhf libnl-3-dev:armhf libnl-genl-3-dev:armhf \
    && cd /opt && apt-get download busybox-static:armel && dpkg-deb -x busybox-static_*_armel.deb /opt/busybox-armel \
    && mkdir -p /opt/wpa-src && cd /opt/wpa-src && apt-get source --download-only wpa \
    && dpkg-source -x wpa_*.dsc wpa \
    && rm -rf /var/lib/apt/lists/*
