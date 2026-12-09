#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# rebin.sh - put rebuilt OpenP2000 binaries into an EXISTING stick root without re-running the
# Debian package install (build.sh would pull whatever the archive has today). Offline only.
#
# Input:  SRC_SQSH   the stick root to start from (default kernel-boot/build/k612/rootfs/p2000-root.sqsh),
#                    pinned by SRC_SHA256 (default: the 2026-11-24 build d6c4ed38...)
#         the binaries: find-bins.sh ($OPENP2000_BINS wins) for livi-core, livi-helperd, livi-gst-host,
#                    openp2000-keys; OPENP2000_UI_BIN (default $BINS/../openp2000-ui-armv7) for /opt/openp2000/openp2000-ui.
#                    Every binary listed in the source image's /opt/openp2000/MANIFEST.sha256 must be
#                    supplied; nothing is added or left out.
#         The rename OpenMMI -> OpenP2000 (2026-12-08): the next image is made from the existing
#                    stick root build/k612/rootfs/p2000-root.sqsh (the pinned 2026-11-24 build), which
#                    predates it and holds /opt/openmmi/mrlivi-ui, /opt/openmmi/openmmi-keys, /etc/openmmi
#                    and /usr/local/sbin/openmmi-{call-aec,carplay,services}. Before anything else every
#                    entry whose name holds "openmmi" (-> "openp2000") or is "mrlivi-ui" (-> "openp2000-ui")
#                    is renamed in the unpacked tree, deepest first, keeping its own and its parent's
#                    times; the list must equal RENAMES (default: those 7 entries of the pinned source;
#                    RENAMES=any accepts what is found, e.g. none in an image built after the rename).
#                    A symbolic link whose target names an old path refuses. rename-list.txt records
#                    the pairs; the overlay below then replaces the renamed scripts' contents.
#         OPENP2000_WEBUI_BIN (default kernel-boot/k612/webui/build/armv7/openp2000-webui, made by
#                    sh webui/build-armv7.sh) is installed as /usr/lib/openp2000/openp2000-webui, 0755
#                    root:root, whatever OVERLAY is; the script fails if it is missing.
#         OPENP2000_TESTSIGNAL_BIN (default beside it, same build): the web page's test-signal tool,
#                    /usr/lib/openp2000/openp2000-testsignal, installed and required the same way.
#         OVERLAY (default 1; 0 = binaries only, which fails on a source with old names: the
#                    renamed scripts would keep their old contents): the root-side files of
#                    rootfs/files/ and the call echo canceller's helper and template
#                    (audio/aec3-spa/call-aec/openp2000-call-aec -> usr/local/sbin/, call-aec.conf ->
#                    etc/openp2000/, as build.sh installs them) that differ from the source image (or are not in it) are installed as rootfs/build.sh does
#                    (`cp -r files/. /`, root:root, the source file's mode, scripts in usr/local/{sbin,bin}
#                    0755, missing parent directories 0755). Only regular files of files/ are considered;
#                    a destination that is a symlink or directory refuses. The list (path, mode, SHA-256,
#                    add or replace) is printed and written to overlay-list.txt; the read-back check then
#                    allows exactly those paths (and the directories they create) besides /opt/openp2000.
#                    rootfs/outer/ is NOT in the root: those scripts are in the kernel's initramfs.
# Output: OUT (default kernel-boot/build/k612/rootfs-rebin/; never the build.sh directory):
#   p2000-root.sqsh (+ .sha256)  the source tree with only /opt/openp2000/<binaries> and its
#                                MANIFEST.sha256 replaced, packed with build.sh's mksquashfs options
#                                (SQSH_COMP/SQSH_BLOCK as there; -noappend -no-progress -all-root)
#   openp2000-binaries.sha256      the new MANIFEST.sha256 (as build.sh writes it)
#   packages.txt                 copied from the source image's directory (no package changed)
#   manifest-old.txt, manifest-new.txt, manifest-diff.txt
#                                file-level manifests (type, mode, owner, size, mtime, SHA-256 or link
#                                target, xattrs) of the source image and of the NEW IMAGE read back;
#                                the source's under the renamed paths (rename-list.txt), so a renamed
#                                entry must be the same in everything but its name; the script fails
#                                if any path outside /opt/openp2000/<binaries>, MANIFEST.sha256 and the
#                                overlay list differs, or if any text file under /etc, /usr/local, /opt
#                                still names openmmi or mrlivi-ui
#   rename-list.txt              OLD NEW per renamed path (every path below a renamed directory too)
#   mksquashfs.log, rebin-info.txt
# The directory /opt/openp2000 keeps its old mtime and the image keeps the source's creation time
# (rootfs-nand/build.sh stamps every file of the NAND root with it), so the only differences are
# the files themselves. The image is not byte-identical to a build.sh image of the same tree:
# build.sh packs a `docker export` tar (-tar), this a directory, so the data layout differs.
# Run check-image.sh on the result (OPENP2000_BINS set to the same binaries) before using it.
# Nothing here touches the unit; the docker volume is private to this run and removed at the end.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
K=$(cd "$HERE/.." && pwd)
SRC_SQSH=${SRC_SQSH:-$K/../build/k612/rootfs/p2000-root.sqsh}
SRC_SHA256=${SRC_SHA256:-d6c4ed38726943ad0cf26fa0d84ef30c4ca0151a97f9d6d2f87be2fe001cb0ea}
OUT=${OUT:-$K/../build/k612/rootfs-rebin}
# the same defaults as build.sh
SQSH_COMP=${SQSH_COMP:--comp lz4 -Xhc}
SQSH_BLOCK=${SQSH_BLOCK:-65536}
TOOLS=p2000-k419:0.3	# mksquashfs/unsquashfs 4.5.1, python3 (the tools build.sh packs with)
TAG=p2000-rootfs-rebin-$$
VOL=$TAG-work

[ -f "$SRC_SQSH" ] || { echo "no stick root $SRC_SQSH" >&2; exit 1; }
SRC_DIR=$(cd "$(dirname "$SRC_SQSH")" && pwd)
sum=$(shasum -a 256 "$SRC_SQSH" | cut -d' ' -f1)
[ "$sum" = "$SRC_SHA256" ] || { echo "$SRC_SQSH has SHA-256 $sum, pinned $SRC_SHA256 (SRC_SHA256=...)" >&2; exit 1; }
BINS=$(sh "$HERE/find-bins.sh")
[ -n "$BINS" ] || { echo "no OpenP2000 binaries found (set OPENP2000_BINS)" >&2; exit 1; }
UIBIN=${OPENP2000_UI_BIN:-$BINS/../openp2000-ui-armv7}
[ -f "$UIBIN" ] || { echo "no UI binary $UIBIN (OPENP2000_UI_BIN=...)" >&2; exit 1; }
UIDIR=$(cd "$(dirname "$UIBIN")" && pwd); UINAME=$(basename "$UIBIN")
# the web page server (kernel-boot/k612/webui, sh webui/build-armv7.sh): without it the UI hides the
# Settings > System > Web interface switch, so it is required, not optional
WEBUI_BIN=${OPENP2000_WEBUI_BIN:-$K/webui/build/armv7/openp2000-webui}
[ -f "$WEBUI_BIN" ] || { echo "no web page server $WEBUI_BIN (sh kernel-boot/k612/webui/build-armv7.sh, or OPENP2000_WEBUI_BIN=...)" >&2; exit 1; }
WEBDIR=$(cd "$(dirname "$WEBUI_BIN")" && pwd); WEBNAME=$(basename "$WEBUI_BIN")
TONE_BIN=${OPENP2000_TESTSIGNAL_BIN:-$K/webui/build/armv7/openp2000-testsignal}
[ -f "$TONE_BIN" ] || { echo "no test-signal tool $TONE_BIN (sh kernel-boot/k612/webui/build-armv7.sh, or OPENP2000_TESTSIGNAL_BIN=...)" >&2; exit 1; }
TONEDIR=$(cd "$(dirname "$TONE_BIN")" && pwd); TONENAME=$(basename "$TONE_BIN")
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
[ "$OUT" != "$SRC_DIR" ] || { echo "OUT is the source image's directory; choose a new one" >&2; exit 1; }
[ "$OUT" != "$(cd "$K/../build/k612" && pwd)/rootfs" ] || { echo "OUT is build.sh's output directory" >&2; exit 1; }
docker image inspect "$TOOLS" >/dev/null 2>&1 || { echo "build $TOOLS first (kernel-boot/k419/build.sh)" >&2; exit 1; }
cleanup() { docker rm -f "$TAG-a" >/dev/null 2>&1 || true; docker volume rm -f "$VOL" >/dev/null 2>&1 || true; }
trap cleanup EXIT
docker volume create "$VOL" >/dev/null
rm -f "$OUT/p2000-root.sqsh" "$OUT/p2000-root.sqsh.sha256" "$OUT/openp2000-binaries.sha256"
echo "source  $SRC_SQSH ($sum)"
echo "bins    $BINS"
echo "ui      $UIBIN"
echo "webui   $WEBUI_BIN"
echo "tone    $TONE_BIN"
OVERLAY=${OVERLAY:-1}
case "$OVERLAY" in 0|1) ;; *) echo "OVERLAY is 0 or 1" >&2; exit 1;; esac
FILES_DIR=$HERE/files
AEC_DIR=$K/../../audio/aec3-spa/call-aec
[ "$OVERLAY" = 0 ] || [ -d "$FILES_DIR" ] || { echo "no $FILES_DIR" >&2; exit 1; }
[ "$OVERLAY" = 0 ] || { [ -f "$AEC_DIR/openp2000-call-aec" ] && [ -f "$AEC_DIR/call-aec.conf" ]; } || { echo "no $AEC_DIR/{openp2000-call-aec,call-aec.conf}" >&2; exit 1; }
AEC_DIR=$(cd "$AEC_DIR" && pwd)
# the renames the pinned 2026-11-24 source needs (rename step above); RENAMES=any accepts any list
RENAMES=${RENAMES:-etc/openmmi opt/openmmi opt/openmmi/mrlivi-ui opt/openmmi/openmmi-keys usr/local/sbin/openmmi-call-aec usr/local/sbin/openmmi-carplay usr/local/sbin/openmmi-services}
docker run --rm -v "$VOL":/w -v "$SRC_DIR":/src:ro -v "$BINS":/bins:ro -v "$UIDIR":/ui:ro -v "$WEBDIR":/webui:ro -v "$TONEDIR":/tone:ro -v "$FILES_DIR":/files:ro -v "$AEC_DIR":/aec:ro \
	-e OVERLAY="$OVERLAY" -e SRC="$(basename "$SRC_SQSH")" -e UINAME="$UINAME" -e WEBNAME="$WEBNAME" -e TONENAME="$TONENAME" -e SQSH_COMP="$SQSH_COMP" -e SQSH_BLOCK="$SQSH_BLOCK" \
	-e RENAMES="$RENAMES" \
	"$TOOLS" sh -ec '
	cat > /w/manifest.py <<"EOF"
import hashlib, os, stat, sys
root = sys.argv[1]
# --renamed: list the tree under the names the rename step gives it (the source image)
renamed = sys.argv[2:] == ["--renamed"]
def newname(rel):
    return "/".join("openp2000-ui" if c == "mrlivi-ui" else c.replace("openmmi", "openp2000") for c in rel.split("/"))
def xattrs(p):
    try:
        names = sorted(os.listxattr(p, follow_symlinks=False))
    except OSError:
        return "-"
    return ",".join("%s=%s" % (n, os.getxattr(p, n, follow_symlinks=False).hex()) for n in names) or "-"
rows = []
for d, dirs, files in os.walk(root):
    dirs.sort()
    for n in [""] + sorted(dirs + files) if d == root else sorted(dirs + files):
        p = os.path.join(d, n) if n else d
        st = os.lstat(p)
        rel = os.path.relpath(p, root)
        m = st.st_mode
        if stat.S_ISREG(m):
            h = hashlib.sha256()
            with open(p, "rb") as f:
                for b in iter(lambda: f.read(1 << 20), b""):
                    h.update(b)
            kind, what = "f", h.hexdigest()
        elif stat.S_ISLNK(m):
            kind, what = "l", os.readlink(p)
        elif stat.S_ISDIR(m):
            kind, what = "d", "-"
        else:
            kind, what = "o", "%x" % st.st_rdev
        if renamed:
            rel = newname(rel)
        rows.append((rel, "%s %s %o %d:%d %d %d %s %s %d" % (rel, kind, stat.S_IMODE(m), st.st_uid, st.st_gid,
                    st.st_size if kind != "d" else 0, int(st.st_mtime), what, xattrs(p), st.st_nlink if kind == "f" else 0)))
print("\n".join(r for _, r in sorted(rows)))
EOF
	unsquashfs -no-progress -d /w/root /src/$SRC >/dev/null
	unsquashfs -no-progress -d /w/old /src/$SRC >/dev/null
	# The rename OpenMMI -> OpenP2000: every entry named *openmmi* or mrlivi-ui, deepest first
	# (each path is still valid when it is moved), the times of each and of its parent directory kept.
	(cd /w/root && find . -depth \( -name "*openmmi*" -o -name mrlivi-ui \) | sed "s#^\./##") > /w/rename-src.txt
	found=$(LC_ALL=C sort /w/rename-src.txt | tr "\n" " " | sed "s/ $//")
	want=$(echo $RENAMES | tr " " "\n" | LC_ALL=C sort | tr "\n" " " | sed "s/ $//")
	[ "$RENAMES" = any ] || [ "$found" = "$want" ] ||
		{ echo "rename: the source holds [$found], expected [$want] (RENAMES=...)" >&2; exit 1; }
	bl=$(find /w/root -type l | while IFS= read -r l; do case $(readlink "$l") in *openmmi* | *mrlivi-ui*) echo "${l#/w/root/}";; esac; done)
	[ -z "$bl" ] || { echo "rename: symbolic links point to old names: $bl" >&2; exit 1; }
	while IFS= read -r p; do
		b=${p##*/}; d=$(dirname "$p")
		if [ "$b" = mrlivi-ui ]; then nb=openp2000-ui; else nb=$(echo "$b" | sed "s/openmmi/openp2000/g"); fi
		[ ! -e "/w/root/$d/$nb" ] && [ ! -L "/w/root/$d/$nb" ] || { echo "rename: $d/$nb already exists" >&2; exit 1; }
		mv "/w/root/$p" "/w/root/$d/$nb"
		echo "renamed: $p -> $d/$nb"
	done < /w/rename-src.txt
	# times: every renamed entry and every parent directory of one, from the source
	(cd /w/old && find . \( -name "*openmmi*" -o -name mrlivi-ui \) | sed "s#^\./##") | while IFS= read -r p; do
		n=$(echo "$p" | sed -e "s#\(^\|/\)mrlivi-ui\(/\|\$\)#\1openp2000-ui\2#g" -e "s/openmmi/openp2000/g")
		touch -h -r "/w/old/$p" "/w/root/$n"
		pd=$(dirname "$p"); nd=$(dirname "$n"); touch -h -r "/w/old/$pd" "/w/root/$nd"
	done
	# every path whose name changed (below a renamed directory too), OLD NEW
	(cd /w/old && find . | sed "s#^\./##" | grep -e openmmi -e mrlivi-ui || true) | while IFS= read -r p; do
		echo "$p $(echo "$p" | sed -e "s#\(^\|/\)mrlivi-ui\(/\|\$\)#\1openp2000-ui\2#g" -e "s/openmmi/openp2000/g")"; done > /w/rename-list.txt
	echo "rename: $(wc -l < /w/rename-src.txt) entries renamed, $(wc -l < /w/rename-list.txt) paths under new names"
	O=/w/root/opt/openp2000
	[ -f $O/MANIFEST.sha256 ] || { echo "the source image has no /opt/openp2000/MANIFEST.sha256" >&2; exit 1; }
	names=$(cut -c67- $O/MANIFEST.sha256 | sed -e "s/^mrlivi-ui\$/openp2000-ui/" -e "s/openmmi/openp2000/g")
	# /opt/openp2000 holds exactly the manifest entries and the manifest
	[ "$(ls $O | LC_ALL=C sort)" = "$( (echo MANIFEST.sha256; echo "$names") | LC_ALL=C sort)" ] ||
		{ echo "/opt/openp2000 holds files the manifest does not list" >&2; ls -l $O >&2; exit 1; }
	for b in $names; do
		if [ "$b" = openp2000-ui ]; then s=/ui/$UINAME; else s=/bins/$b; fi
		[ -f "$s" ] || { echo "no new binary for /opt/openp2000/$b ($s)" >&2; exit 1; }
		# a byte-identical binary stays as it is (with its time); others go in as install-bins.sh does
		if cmp -s "$s" $O/$b; then echo "unchanged: $b"; continue; fi
		echo "replaced:  $b"
		install -m 0755 -o root -g root "$s" $O/$b
	done
	# the source path of a path under its new name (itself when it was not renamed)
	oldof() { while read -r a b; do [ "$b" = "$1" ] && { echo "$a"; return 0; }; done < /w/rename-list.txt; echo "$1"; }
	# root-side files of rootfs/files/ (what build.sh installs with cp -r files/. /) and the call echo
	# canceller helper and template (as build.sh installs them), only those that differ
	: > /w/overlay-list.txt; : > /w/overlay-newpaths.txt; : > /w/overlay-paths.txt
	if [ "$OVERLAY" = 1 ]; then
		mkdir -p /w/ovl/usr/local/sbin /w/ovl/etc/openp2000
		cp -R /files/. /w/ovl/
		[ ! -e /w/ovl/usr/local/sbin/openp2000-call-aec ] && [ ! -e /w/ovl/etc/openp2000/call-aec.conf ] ||
			{ echo "overlay: rootfs/files/ has its own call-aec files" >&2; exit 1; }
		install -m 0755 /aec/openp2000-call-aec /w/ovl/usr/local/sbin/openp2000-call-aec
		install -m 0644 /aec/call-aec.conf /w/ovl/etc/openp2000/call-aec.conf
		(cd /w/ovl && find . -type f | sed "s#^\./##" | LC_ALL=C sort) > /w/files-list.txt
		while IFS= read -r f; do
			case "$f" in /*|*..*) echo "overlay: refusing path $f" >&2; exit 1;; esac
			d=/w/root/$f
			if [ -L "$d" ] || [ -d "$d" ]; then echo "overlay: $f is a symlink or directory in the image" >&2; exit 1; fi
			if [ -f "$d" ] && cmp -s /w/ovl/$f "$d"; then continue; fi
			mode=$(stat -c %a /w/ovl/$f)
			case "$f" in usr/local/sbin/*|usr/local/bin/*) mode=755;; esac
			if [ -f "$d" ]; then what=replace; else what=add; echo "$f" >> /w/overlay-newpaths.txt; fi
			# missing parent directories (root:root 0755); an existing parent keeps its mtime
			dir=$(dirname "$f"); acc=""
			for c in $(echo "$dir" | tr / " "); do
				acc=$acc/$c
				[ -d "/w/root$acc" ] || { install -d -m 0755 -o root -g root "/w/root$acc"; echo "${acc#/}" >> /w/overlay-newpaths.txt; }
			done
			install -m $mode -o root -g root /w/ovl/$f "$d"
			echo "$f" >> /w/overlay-paths.txt
			echo "$what $mode $(sha256sum /w/ovl/$f | cut -c1-64) $f" >> /w/overlay-list.txt
		done < /w/files-list.txt
		while IFS= read -r f; do
			dir=$(dirname "$f"); od=$(oldof "$dir"); [ -d "/w/old/$od" ] && touch -r "/w/old/$od" "/w/root/$dir"
		done < /w/overlay-paths.txt
	fi
	# the web page server and its test-signal tool, /usr/lib/openp2000/ (0755 root:root; the UI needs
	# the server at this exact path next to /usr/local/sbin/openp2000-services). Both are static and
	# self-contained, and run from outside the root by path.
	[ -f /w/root/usr/local/sbin/openp2000-services ] || { echo "webui: the image has no usr/local/sbin/openp2000-services" >&2; exit 1; }
	webput() {	# SOURCE PATH
		W=$2
		[ ! -L "/w/root/$W" ] && [ ! -d "/w/root/$W" ] || { echo "webui: $W is a symlink or directory in the image" >&2; exit 1; }
		if [ -f "/w/root/$W" ] && cmp -s "$1" "/w/root/$W"; then echo "webui unchanged: $W"; return 0; fi
		if [ -f "/w/root/$W" ]; then what=replace; else
			what=add; echo "$W" >> /w/overlay-newpaths.txt
			acc=""; for c in usr lib openp2000; do
				acc=$acc/$c
				[ -d "/w/root$acc" ] || { install -d -m 0755 -o root -g root "/w/root$acc"; echo "${acc#/}" >> /w/overlay-newpaths.txt; }
			done
		fi
		install -m 0755 -o root -g root "$1" "/w/root/$W"
		echo "$W" >> /w/overlay-paths.txt
		echo "$what 755 $(sha256sum "$1" | cut -c1-64) $W" >> /w/overlay-list.txt
		[ ! -d "/w/old/usr/lib/openp2000" ] || touch -r /w/old/usr/lib/openp2000 /w/root/usr/lib/openp2000
		touch -r /w/old/usr/lib /w/root/usr/lib
	}
	webput /webui/$WEBNAME usr/lib/openp2000/openp2000-webui
	webput /tone/$TONENAME usr/lib/openp2000/openp2000-testsignal
	echo "root-side overlay ($(wc -l < /w/overlay-list.txt) files):"; sed "s/^/  /" /w/overlay-list.txt
	(cd $O && sha256sum $(ls | grep -v "^MANIFEST") > MANIFEST.sha256 && chmod 0644 MANIFEST.sha256 && chown root:root MANIFEST.sha256)
	touch -r "/w/old/$(oldof opt/openp2000)" $O
	# nothing in the text files of the root may still name the old paths or tools
	left=$(grep -r -I -l -e openmmi -e mrlivi-ui /w/root/etc /w/root/usr/local /w/root/opt 2>/dev/null | sed "s#^/w/root/##" || true)
	[ -z "$left" ] || { echo "rename: text files still name openmmi or mrlivi-ui:" >&2; echo "$left" >&2; exit 1; }
	echo "new /opt/openp2000/MANIFEST.sha256:"; cat $O/MANIFEST.sha256
	cp $O/MANIFEST.sha256 /w/openp2000-binaries.sha256
	# the creation time of the source image: rootfs-nand/build.sh stamps every file of the NAND root with it
	t=$(python3 -I -c "import struct,sys; print(struct.unpack(\"<I\", open(sys.argv[1],\"rb\").read()[8:12])[0])" /src/$SRC)
	mksquashfs /w/root /w/p2000-root.sqsh $SQSH_COMP -b $SQSH_BLOCK -noappend -no-progress -all-root -mkfs-time $t > /w/mksquashfs.log 2>&1 ||
		{ tail -n 20 /w/mksquashfs.log >&2; exit 1; }
	# read the new image back and compare it with the source, file by file
	unsquashfs -no-progress -d /w/new /w/p2000-root.sqsh >/dev/null
	python3 -I /w/manifest.py /w/old --renamed > /w/manifest-old.txt
	python3 -I /w/manifest.py /w/new > /w/manifest-new.txt
	diff /w/manifest-old.txt /w/manifest-new.txt > /w/manifest-diff.txt || true
	allowed=$( (echo MANIFEST.sha256; echo "$names") | sed "s#^#opt/openp2000/#"; cat /w/overlay-paths.txt /w/overlay-newpaths.txt)
	sed -n "s/^[<>] \([^ ]*\) .*/\1/p" /w/manifest-diff.txt | LC_ALL=C sort -u > /w/changed-paths.txt
	bad=$(grep -v -x -F "$allowed" /w/changed-paths.txt || true)
	[ -z "$bad" ] || { echo "paths outside /opt/openp2000 binaries differ:" >&2; echo "$bad" >&2; exit 1; }
	newn=$(sort -u /w/overlay-newpaths.txt | wc -l)
	[ "$(( $(wc -l < /w/manifest-old.txt) + newn ))" = "$(wc -l < /w/manifest-new.txt)" ] || { echo "entry count differs (new paths expected: $newn)" >&2; exit 1; }
	echo "file-level diff: $(wc -l < /w/changed-paths.txt) paths differ, all in /opt/openp2000 or the overlay list (new paths: $newn):"; sed "s/^/  /" /w/changed-paths.txt
	stats() { unsquashfs -s "$1" | grep -E "Compression|Block size|Number of (inodes|files|directories|symbolic links|hard-links|device nodes|ids)|xattr" || true; }
	stats /src/$SRC > /w/stats-old.txt
	stats /w/p2000-root.sqsh > /w/stats-new.txt
	if [ "$newn" != 0 ]; then
		# new paths change the inode, file and directory counts; everything else must stay
		grep -v -E "Number of (inodes|files|directories)" /w/stats-old.txt > /w/stats-old2.txt
		grep -v -E "Number of (inodes|files|directories)" /w/stats-new.txt > /w/stats-new2.txt
	else cp /w/stats-old.txt /w/stats-old2.txt; cp /w/stats-new.txt /w/stats-new2.txt; fi
	diff /w/stats-old2.txt /w/stats-new2.txt > /w/stats-diff.txt && echo "superblock options and the other counts: equal" ||
		{ echo "superblock counts or options differ:" >&2; cat /w/stats-diff.txt >&2; exit 1; }
	t2=$(python3 -I -c "import struct,sys; print(struct.unpack(\"<I\", open(sys.argv[1],\"rb\").read()[8:12])[0])" /w/p2000-root.sqsh)
	[ "$t" = "$t2" ] || { echo "creation time not kept ($t2, source $t)" >&2; exit 1; }
	echo "creation time kept: $t"
	cat /w/stats-new.txt'
docker create --name "$TAG-a" -v "$VOL":/w "$TOOLS" true >/dev/null
for f in p2000-root.sqsh openp2000-binaries.sha256 mksquashfs.log manifest-old.txt manifest-new.txt manifest-diff.txt overlay-list.txt rename-list.txt; do docker cp -q "$TAG-a:/w/$f" "$OUT/"; done
docker rm "$TAG-a" >/dev/null
[ ! -f "$SRC_DIR/packages.txt" ] || cp "$SRC_DIR/packages.txt" "$OUT/packages.txt"
(cd "$OUT" && shasum -a 256 p2000-root.sqsh > p2000-root.sqsh.sha256 && cat p2000-root.sqsh.sha256 && ls -l p2000-root.sqsh)
{
	echo "built $(date -u +%Y-%m-%dT%H:%M:%SZ) by kernel-boot/k612/rootfs/rebin.sh"
	echo "source    $SRC_SQSH sha256 $SRC_SHA256"
	echo "bins      $BINS"
	echo "ui        $UIBIN"
	echo "webui     $WEBUI_BIN sha256 $(shasum -a 256 "$WEBUI_BIN" | cut -d" " -f1) (-> /usr/lib/openp2000/openp2000-webui)"
	echo "tone      $TONE_BIN sha256 $(shasum -a 256 "$TONE_BIN" | cut -d" " -f1) (-> /usr/lib/openp2000/openp2000-testsignal)"
	echo "squashfs  $(wc -c < "$OUT/p2000-root.sqsh" | tr -d ' ') bytes, $SQSH_COMP -b $SQSH_BLOCK -noappend -all-root"
	echo "sha256    $(cut -d' ' -f1 "$OUT/p2000-root.sqsh.sha256")"
	echo "binaries (new MANIFEST.sha256):"; sed 's/^/  /' "$OUT/openp2000-binaries.sha256"
	echo "renamed (OpenMMI -> OpenP2000): $(wc -l < "$OUT/rename-list.txt" | tr -d " ") paths, rename-list.txt"
} > "$OUT/rebin-info.txt"
