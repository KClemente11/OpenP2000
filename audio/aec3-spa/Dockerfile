# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Builder for the SPA plugin: Debian trixie (same release as the stick root) with
# the Debian armhf cross toolchain, the PipeWire 1.4.2 SPA headers (the exact
# version installed on the unit) and Meson 1.6.1 (the version the retired audio/aec3 build used).
FROM debian:trixie
RUN apt-get update && apt-get install -y --no-install-recommends \
        g++-arm-linux-gnueabihf gcc-arm-linux-gnueabihf binutils-arm-linux-gnueabihf \
        libspa-0.2-dev=1.4.2-1 ninja-build pkg-config python3 python3-venv ca-certificates \
    && python3 -m venv /opt/meson && /opt/meson/bin/pip install --no-cache-dir meson==1.6.1 \
    && ln -s /opt/meson/bin/meson /usr/local/bin/meson \
    && rm -rf /var/lib/apt/lists/*
