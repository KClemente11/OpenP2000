# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Builder for out-of-tree modules matching the unit's vendor Linux 3.4.0
# (vermagic "3.4.0 mod_unload ARMv7 p2v8"). Vanilla 3.4 headers only.
FROM debian:bookworm
RUN apt-get update && apt-get install -y --no-install-recommends \
      gcc-arm-linux-gnueabi binutils-arm-linux-gnueabi make bc gcc libc6-dev \
      ca-certificates curl xz-utils python3 file lzop libc6-dev-armel-cross && rm -rf /var/lib/apt/lists/*
WORKDIR /opt
RUN curl -fsSL -o linux-3.4.tar.xz https://cdn.kernel.org/pub/linux/kernel/v3.x/linux-3.4.tar.xz \
 && echo 'ff3dee6a855873d12487a6f4070ec2f7996d073019171361c955639664baa0c6  linux-3.4.tar.xz' | sha256sum -c - && tar xf linux-3.4.tar.xz && rm linux-3.4.tar.xz
WORKDIR /work
