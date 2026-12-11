#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# find-bins.sh - print the directory holding the LIVI application binaries
# (livi-core, livi-helperd, livi-gst-host, openp2000-keys), or nothing if there is
# none. $OPENP2000_BINS wins. .local is ignored by Git, so in a worktree the
# artifacts live in the main checkout: look in both. Used by build.sh,
# check-image.sh and ../../unit.sh.
HERE=$(cd "$(dirname "$0")" && pwd)
if [ -n "${OPENP2000_BINS:-}" ]; then
	[ -d "$OPENP2000_BINS" ] && (cd "$OPENP2000_BINS" && pwd)
	exit 0
fi
for d in "$(git -C "$HERE" rev-parse --show-toplevel)" "$(dirname "$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir)")"; do
	if [ -f "$d/.local/mrlivi-build/artifacts/openp2000-app/livi-core" ]; then
		(cd "$d/.local/mrlivi-build/artifacts/openp2000-app" && pwd)
		exit 0
	fi
done
exit 0
