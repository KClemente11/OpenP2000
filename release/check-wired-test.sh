#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# release/check-wired-test.sh [ROOT.sqsh] - tests release/check-wired.sh on small squashfs images
# made here (and, if given, on a real NAND root, which must pass). Offline; needs Docker and the
# p2000-k419:0.3 image (mksquashfs, unsquashfs), as release/build-release.sh builds it.
set -eu
R=$(cd "$(dirname "$0")" && pwd)
real=${1:-}
set -- -v "$R":/r:ro
[ -z "$real" ] || set -- "$@" -v "$(cd "$(dirname "$real")" && pwd)/$(basename "$real")":/real.sqsh:ro
docker run --rm --network none "$@" -e REAL="${real:+1}" p2000-k419:0.3 sh -eu -c '
fails=0
mk() {	# mk NAME LAUNCHER_CODE [carplay.env]: an image with that launcher and /etc/p2000-root-nand
	d=/tmp/$1; mkdir -p "$d/usr/local/sbin" "$d/etc/openp2000"
	printf "#!/bin/sh\n# LIVI_CP_WIRED=0 in carplay.env turns it off (comment)\n%s\n" "$2" > "$d/usr/local/sbin/openp2000-carplay"
	echo "version=test" > "$d/etc/p2000-root-nand"
	: > "$d/etc/openp2000/carplay.env.example"
	[ -z "${3:-}" ] || echo "LIVI_CP_WIRED=0" > "$d/etc/openp2000/carplay.env"
	mksquashfs "$d" "/tmp/$1.sqsh" -quiet -noappend -comp gzip >/dev/null
}
expect() {	# expect pass|fail NAME
	if sh /r/check-wired.sh "/tmp/$2.sqsh" >/tmp/out 2>/tmp/err; then got=pass; else got=fail; fi
	if [ "$got" = "$1" ]; then echo "ok    $2: $got $(head -n 1 /tmp/err)"; else echo "FAIL  $2: expected $1, got $got $(cat /tmp/err)"; fails=$((fails + 1)); fi
}
mk on "exec env LIVI_CP_WIRED=1 LIVI_AA_USB=0 livi-core"
mk off "exec env LIVI_CP_WIRED=0 LIVI_AA_USB=0 livi-core"
mk comment-only "# LIVI_CP_WIRED=1 (only a comment)
exec env LIVI_AA_USB=0 livi-core"
mk both "LIVI_CP_WIRED=1
exec env LIVI_CP_WIRED=0 livi-core"
mk env-file "exec env LIVI_CP_WIRED=1 livi-core" env
mkdir -p /tmp/none/etc && echo version=test > /tmp/none/etc/p2000-root-nand && mksquashfs /tmp/none /tmp/no-launcher.sqsh -quiet -noappend >/dev/null
expect pass on
grep -qx version=test /tmp/out || { echo "FAIL  on: /etc/p2000-root-nand not printed"; fails=$((fails + 1)); }
expect fail off
expect fail comment-only
expect fail both
expect fail env-file
expect fail no-launcher
if [ -n "$REAL" ]; then
	if sh /r/check-wired.sh /real.sqsh > /tmp/out; then echo "ok    real image: pass, $(grep ^version= /tmp/out)"; else echo "FAIL  real image"; fails=$((fails + 1)); fi
fi
echo "check-wired-test: $fails failure(s)"
[ "$fails" = 0 ]'
