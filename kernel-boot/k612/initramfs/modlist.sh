#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# modlist.sh MODULES_DIR WORK_DIR - print the gen_init_cpio lines that put the
# module groups p2000-autostart loads into the initramfs, under
# /lib/modules/p2000/<group>/: every .ko of the group's load-order.txt, the
# load order itself and a SHA256SUMS of the modules (written to WORK_DIR).
# Used by inner.sh and perf/inner.sh for the second pass of the kernel build:
# the modules embedded in an image are always the ones built with that image
# (verify.sh compares them byte for byte). Runs in the build container.
set -eu
M=$1 W=$2
GROUPS="bt i2c audio media"
mkdir -p "$W"
echo "dir /lib/modules 0755 0 0"
echo "dir /lib/modules/p2000 0755 0 0"
for g in $GROUPS; do
	[ -s "$M/$g/load-order.txt" ] || { echo "modlist.sh: no $M/$g/load-order.txt" >&2; exit 1; }
	echo "dir /lib/modules/p2000/$g 0755 0 0"
	echo "file /lib/modules/p2000/$g/load-order.txt $M/$g/load-order.txt 0644 0 0"
	(cd "$M/$g" && sha256sum $(cat load-order.txt)) > "$W/$g.sha256"
	echo "file /lib/modules/p2000/$g/SHA256SUMS $W/$g.sha256 0644 0 0"
	for m in $(cat "$M/$g/load-order.txt"); do
		[ -f "$M/$g/$m" ] || { echo "modlist.sh: $M/$g/$m missing" >&2; exit 1; }
		echo "file /lib/modules/p2000/$g/$m $M/$g/$m 0644 0 0"
	done
done
