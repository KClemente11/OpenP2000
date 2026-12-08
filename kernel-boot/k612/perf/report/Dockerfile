# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Host-side perf report for perf.data recorded on the unit (armhf, Linux
# 6.12.118). Debian trixie's perf is 6.12 too and reads armhf perf.data on any
# host architecture. Built by kernel-boot/k612/perf/report.sh.
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      linux-perf squashfs-tools elfutils debuginfod binutils-multiarch python3 file ca-certificates \
 && rm -rf /var/lib/apt/lists/*
