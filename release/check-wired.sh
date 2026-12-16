#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# release/check-wired.sh ROOT.sqsh - the release gate on wired CarPlay in a NAND root image.
#
# Release images ship wired CarPlay on (confirmed on the car 2026-12-16, main since PR #1):
#   - the code of usr/local/sbin/openp2000-carplay (comment lines left out) starts LIVI with
#     LIVI_CP_WIRED=1 and nowhere sets LIVI_CP_WIRED=0;
#   - the image has no etc/openp2000/carplay.env (the owner's file, which could turn it off;
#     only carplay.env.example ships).
# Prints /etc/p2000-root-nand on success; any failure is a message on stderr and exit 1.
# Runs where unsquashfs is (release/build-release.sh: in p2000-k419:0.3). Every condition fails
# explicitly: a "! cmd" does not stop "sh -e", which is how the earlier check (that wired was
# off) passed on images where it was on.
set -eu
img=$1
fail() { echo "check-wired: $*" >&2; exit 1; }
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
unsquashfs -q -n -cat "$img" usr/local/sbin/openp2000-carplay > "$t/cp" 2>/dev/null ||
	fail "no usr/local/sbin/openp2000-carplay in $img"
grep -v '^[[:space:]]*#' "$t/cp" > "$t/code" || true
grep -q 'LIVI_CP_WIRED=1' "$t/code" || fail "openp2000-carplay does not start LIVI with LIVI_CP_WIRED=1"
if grep -q 'LIVI_CP_WIRED=0' "$t/code"; then fail "openp2000-carplay sets LIVI_CP_WIRED=0"; fi
unsquashfs -q -n -lls "$img" etc/openp2000 > "$t/ls" 2>/dev/null || true
if grep -q 'etc/openp2000/carplay\.env$' "$t/ls"; then
	fail "the image ships etc/openp2000/carplay.env (it could switch wired CarPlay off)"
fi
unsquashfs -q -n -cat "$img" etc/p2000-root-nand 2>/dev/null || fail "no etc/p2000-root-nand in $img"
