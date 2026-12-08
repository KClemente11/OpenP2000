#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# check-image.sh [p2000-root.sqsh] - host-side check of a built root image.
# Unpacks the squashfs (in the p2000-k419 tools image), imports it as a local
# armhf docker image and runs check-inside.sh in it under qemu. Touches no
# hardware and writes nothing into the repository.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
IMG=${1:-$HERE/../../build/k612/rootfs/p2000-root.sqsh}
IMG=$(cd "$(dirname "$IMG")" && pwd)/$(basename "$IMG")
TOOLS=p2000-k419:0.3
TAG=p2000-rootfs-check:$$
trap 'docker rmi -f "$TAG" >/dev/null 2>&1 || true' EXIT
docker run --rm -v "$(dirname "$IMG")":/in:ro "$TOOLS" sh -ec \
	"unsquashfs -no-progress -d /tmp/r /in/$(basename "$IMG") >/dev/null && tar -C /tmp/r -c ." |
	docker import --platform linux/arm/v7 - "$TAG" >/dev/null
# LIVI service binaries, if built (research/livi-services-build.md): list their NEEDED libraries
# with readelf -d (in the tools image) and let check-inside.sh verify each exists in the image.
# find-bins.sh looks in the worktree and the main checkout, or $OPENP2000_BINS.
BINS=$(sh "$HERE/find-bins.sh")
NEEDED=$(mktemp); trap 'rm -f "$NEEDED"; docker rmi -f "$TAG" >/dev/null 2>&1 || true' EXIT
set --
if [ -n "$BINS" ] && [ -f "$BINS/livi-core" ] && [ -f "$BINS/livi-helperd" ] && [ -f "$BINS/livi-gst-host" ]; then
	BINS=$(cd "$BINS" && pwd)
	# openp2000-keys is listed too when present; /bins is also mounted so check-inside.sh can compare
	# the image's /opt/openp2000/MANIFEST.sha256 with these local files (a mismatch is a warning)
	docker run --rm -v "$BINS":/bins:ro "$TOOLS" sh -ec \
		'for b in livi-core livi-helperd livi-gst-host openp2000-keys; do [ -f /bins/$b ] && readelf -d -W /bins/$b | sed -n "s/.*(NEEDED).*\[\(.*\)\]/$b \1/p"; done; true' > "$NEEDED"
	set -- -v "$NEEDED":/needed.txt:ro -v "$BINS":/bins:ro
else
	echo "(LIVI binaries not found in ${BINS:-any known place}: skipping the NEEDED-library check)"
fi
# CAP_SYS_NICE as root has it on the unit: PipeWire's module-rt then really sets its nice levels
# and real-time data threads, so the nice checks of check-inside.sh test the shipped overrides
docker run --rm --cap-add SYS_NICE --platform linux/arm/v7 -v "$HERE":/chk:ro "$@" "$TAG" sh /chk/check-inside.sh
