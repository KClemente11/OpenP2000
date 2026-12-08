#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# trim.sh - shrink the installed Debian tree to what the unit uses. Runs INSIDE
# the armhf build container (build.sh mounts this directory read-only at
# /p2000-rootfs) after apt has installed everything, and before the export.
#
#   GST_KEEP_PLUGINS="coreelements app ..."   gst plugin names to keep
#                                              (from build.sh, the allow-list)
#
# NOTE: this deletes FILES from installed packages; dpkg's database still lists
# them and is deliberately left alone, so `dpkg-query -W` (packages.txt) keeps
# reporting the installed versions. Do not run dpkg --verify / apt install on
# the result; it is a read-only appliance image.
#
# Phase 1  delete every GStreamer plugin file (libgst<name>.so) not in the
#          allow-list. Then delete DROP_PATHS (directories nothing remaining uses).
# Phase 2  delete the shared libraries in the multiarch library directory that
#          no remaining ELF file needs, directly or transitively. "Needs" means:
#            - the DT_NEEDED entries of every ELF file that is NOT a top-level
#              library (executables, and everything in subdirectories: GStreamer,
#              PipeWire, SPA, WirePlumber, ALSA, GIO, glibc gconv, pulse, ...
#              plugin directories are roots wholesale, nothing in them is pruned);
#            - the DT_NEEDED entries of the kept libraries (fixpoint);
#            - libraries named by a string literal in any root/kept ELF file
#              (this catches dlopen("libfoo.so.1"); iterated to a fixpoint);
#            - a fixed list of glibc runtime pieces loaded without a literal
#              (libnss_*, libgcc_s, libresolv, ...: see ALWAYS_KEEP).
#          Nothing is removed by guesswork: a library goes only when none of
#          the above reaches it.
set -eu

: "${GST_KEEP_PLUGINS:?GST_KEEP_PLUGINS not set}"
LIBDIR=$(echo /usr/lib/*-linux-gnu*)
GSTDIR=$LIBDIR/gstreamer-1.0
W=/tmp/trim.$$
mkdir -p "$W"

# glibc loads these by constructed names (NSS, iconv, pthread_cancel, thread debugging).
ALWAYS_KEEP='libc.so* libm.so* libdl.so* libpthread.so* librt.so* libutil.so* libresolv.so*
libnss_*.so* libgcc_s.so* libthread_db.so* libanl.so* libBrokenLocale.so* libstdc++.so*
libgstcontroller-1.0.so*'
# (libgstcontroller: no installed ELF file lists it, but LIVI's livi-gst-host links it for volume fades)

# ---- Phase 1: GStreamer plugins -------------------------------------------
kept=0 dropped=0
for f in "$GSTDIR"/libgst*.so; do
	n=${f##*/libgst}; n=${n%.so}
	case " $GST_KEEP_PLUGINS " in
	*" $n "*) kept=$((kept + 1)) ;;
	*) rm -f "$f"; dropped=$((dropped + 1)) ;;
	esac
done
for n in $GST_KEEP_PLUGINS; do
	[ -e "$GSTDIR/libgst$n.so" ] || { echo "trim: allow-listed plugin '$n' is not installed" >&2; exit 1; }
done
echo "trim: gstreamer plugins kept=$kept removed=$dropped"

# ---- Phase 1b: directories whose only users are gone ---------------------
# DROP_PATHS (from build.sh): GUI/GL leftovers of -bad's dependencies. Their
# loaders (Mesa/GBM/EGL, GTK, GdkPixbuf, libcaca, OpenNI2) are not reachable from
# anything that stays; removed before the analysis so the plugin files in them
# do not count as roots (they would otherwise keep Mesa, LLVM, z3, GTK, ... alive).
for d in ${DROP_PATHS:-}; do
	case $d in /*) ;; *) echo "trim: DROP_PATHS entry '$d' is not absolute" >&2; exit 1 ;; esac
	rm -rf $d
done

# ---- Phase 2: shared libraries --------------------------------------------
# readelf only for the duration of the analysis; binutils (and what only it
# needed) is purged again before anything is deleted, so it is not kept alive
# by its own dependency closure.
apt-get install -y -q --no-install-recommends binutils >/dev/null
find /usr /opt /etc -type f \( -perm /111 -o -name '*.so*' \) -print > "$W/all"
# /dev/null forces readelf to print a "File:" header even for a single-file batch.
xargs -a "$W/all" -n 200 sh -c 'readelf -d -W /dev/null "$@"' sh 2>/dev/null | awk '
	/^File: / { f = $2; next }
	/^Dynamic section/ { print f "\t-"; next }   # only real dynamic ELF files get here
	/\(NEEDED\)/ { s = $0; sub(/.*\[/, "", s); sub(/\].*/, "", s); print f "\t" s }' > "$W/edges"
# (readelf prints "File:" even for non-ELF input such as /etc/ld.so.cache, which
# lists every library; only files with a dynamic section count as ELF.)
find "$LIBDIR" -maxdepth 1 -type l -name '*.so*' -printf '%f\t%l\n' > "$W/links"
find "$LIBDIR" -maxdepth 1 -name '*.so*' \( -type f -o -type l \) -printf '%f\n' | sort > "$W/candidates"
cut -f1 "$W/edges" | sort -u > "$W/elf"
apt-get purge -y -q binutils >/dev/null 2>&1 || true
apt-get autoremove -y -q --purge >/dev/null 2>&1 || true
# purge removed readelf and its private libraries; drop their entries
while read -r f; do [ -e "$f" ] && echo "$f"; done < "$W/elf" > "$W/elf.live"
awk -F'\t' 'NR==FNR { live[$1]; next } ($1 in live)' "$W/elf.live" "$W/edges" > "$W/edges.live"
find /var/lib/apt/lists /var/cache/apt -type f -delete 2>/dev/null || true

ALWAYS=$W/always
: > "$ALWAYS"
while read -r n; do
	for p in $ALWAYS_KEEP; do
		case $n in $p) echo "$n" ;; esac
	done
done < "$W/candidates" > "$ALWAYS"
cp "$ALWAYS" "$W/names"

closure() {
	# $1 = extra names file; prints kept basenames (libs and the symlinks to them)
	awk -F'\t' -v libdir="$LIBDIR" '
	function base(p,  n, a) { n = split(p, a, "/"); return a[n] }
	function dir(p) { sub(/\/[^\/]*$/, "", p); return p }
	function keep(n) {
		if (n in K) return
		K[n] = 1
		q[++qt] = n
		if (n in L) keep(L[n])
	}
	FILENAME == ARGV[1] { L[$1] = $2; next }
	FILENAME == ARGV[2] { keep($1); next }
	{
		f = $1; n = $2
		if (dir(f) == libdir) { E[base(f)] = E[base(f)] " " n; next }
		if (n != "-") keep(n)       # root file: all its needs
	}
	END {
		for (i = 1; i <= qt; i++) {
			m = split(E[q[i]], a, " ")
			for (j = 1; j <= m; j++) keep(a[j])
		}
		for (k in K) print k
	}' "$W/links" "$1" "$W/edges.live"
}

# libraries named in the strings of root files and of kept libraries (dlopen)
dlopen_names() {
	# $1 = kept-names file
	{
		grep -v "^$LIBDIR/[^/]*$" "$W/elf.live" || true
		while read -r n; do [ -f "$LIBDIR/$n" ] && echo "$LIBDIR/$n"; done < "$1"
	} | xargs grep -a -h -o -E 'lib[A-Za-z0-9_+.-]*\.so[.0-9]*' 2>/dev/null | sort -u
}

cp "$W/names" "$W/extra"
closure "$W/extra" | sort > "$W/keep.0"
cp "$W/keep.0" "$W/keep"
i=0
while :; do
	i=$((i + 1))
	dlopen_names "$W/keep" | grep -Fx -f "$W/candidates" > "$W/dl.$i" || true
	cat "$W/names" "$W/dl.$i" | sort -u > "$W/extra"
	closure "$W/extra" | sort > "$W/keep.new"
	cmp -s "$W/keep" "$W/keep.new" && break
	mv "$W/keep.new" "$W/keep"
	[ $i -lt 8 ] || break
done
comm -13 "$W/keep.0" "$W/keep" > "$W/kept-by-string"   # what the string scan added

nlibs=$(wc -l < "$W/candidates")
comm -23 "$W/candidates" "$W/keep" > "$W/remove"
while read -r n; do rm -f "$LIBDIR/$n"; done < "$W/remove"
echo "trim: libraries in $LIBDIR before=$nlibs removed=$(wc -l < "$W/remove") kept=$((nlibs - $(wc -l < "$W/remove")))"
echo "trim: kept only because their name appears as a string (dlopen candidates):"; sed 's/^/    /' "$W/kept-by-string"
echo "trim: removed libraries:"; sed 's/^/    /' "$W/remove"
[ -n "${TRIM_KEEP_WORK:-}" ] || rm -rf "$W"
