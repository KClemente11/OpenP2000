# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Builder for the SPA plugin: Debian trixie (same release as the stick root) with
# the Debian armhf cross toolchain, the PipeWire 1.4.2 SPA headers (the exact
# version installed on the unit) and Meson 1.6.1 (the version the retired audio/aec3 build used).
# Pinned: the base by digest (debian:trixie-20261104) and every package by the
# snapshot.debian.org time DEBIAN_SNAPSHOT (the reference builder 48fc5b2f... was made
# 2026-11-22 23:24 UTC); Meson by version.
FROM debian:trixie-20261104@sha256:9c6e381421d0f48d1b8133e573f33c185ee16cbf505eda9c4a8a4791b25ea8a6
ARG DEBIAN_SNAPSHOT=20261122T232400Z
RUN printf 'Types: deb\nURIs: http://snapshot.debian.org/archive/debian/%s\nSuites: trixie trixie-updates\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.pgp\n\nTypes: deb\nURIs: http://snapshot.debian.org/archive/debian-security/%s\nSuites: trixie-security\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.pgp\n' \
      "$DEBIAN_SNAPSHOT" "$DEBIAN_SNAPSHOT" > /etc/apt/sources.list.d/debian.sources \
    && printf 'Acquire::Check-Valid-Until "false";\nAcquire::Retries "8";\nAcquire::http::Timeout "60";\n' > /etc/apt/apt.conf.d/80snapshot \
    && echo "$DEBIAN_SNAPSHOT" > /etc/debian-snapshot
RUN apt-get update && apt-get install -y --no-install-recommends \
        g++-arm-linux-gnueabihf gcc-arm-linux-gnueabihf binutils-arm-linux-gnueabihf \
        libspa-0.2-dev=1.4.2-1 ninja-build pkg-config python3 python3-venv ca-certificates \
    && python3 -m venv /opt/meson && /opt/meson/bin/pip install --no-cache-dir meson==1.6.1 \
    && ln -s /opt/meson/bin/meson /usr/local/bin/meson \
    && rm -rf /var/lib/apt/lists/*
