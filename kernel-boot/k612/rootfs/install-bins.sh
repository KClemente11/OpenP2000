#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# install-bins.sh - runs in the build container (build.sh): install the LIVI
# application binaries from /p2000-bins (read-only mount, only present when
# find-bins.sh found some) into /opt/openp2000 and write their hashes to
# /opt/openp2000/MANIFEST.sha256. Without /p2000-bins the image gets no binaries
# (unit.sh carplay-612 then uploads them).
set -eu
[ -d /p2000-bins ] || { echo "install-bins: no binaries mounted; /opt/openp2000 not created"; exit 0; }
mkdir -p /opt/openp2000
for b in livi-core livi-helperd livi-gst-host openp2000-keys; do
	[ -f "/p2000-bins/$b" ] && install -m 0755 -o root -g root "/p2000-bins/$b" "/opt/openp2000/$b"
done
[ -f /p2000-ui ] && install -m 0755 -o root -g root /p2000-ui /opt/openp2000/openp2000-ui
cd /opt/openp2000
ls | grep -q . || { echo "install-bins: /p2000-bins has none of the four binaries" >&2; exit 1; }
sha256sum $(ls | grep -v '^MANIFEST') > MANIFEST.sha256
chmod 0644 MANIFEST.sha256
echo "install-bins: installed $(grep -c . MANIFEST.sha256) binaries:"; cat MANIFEST.sha256
