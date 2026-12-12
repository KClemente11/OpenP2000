#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# The password-capable Dropbear of OpenP2000 (Settings > SSH access): upstream
# Dropbear 2026.94 + dropbear-owner.patch + credential.h, static ARM, musl.
# Needs the sources and localoptions.h that ssh/build-dropbear.sh leaves in
# ssh/build/. Output: ssh/owner/build/dropbear (or the directory given), which
# kernel-boot/k612/rootfs-nand/build.sh puts into the root image.
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
output=${1:-"$repo/ssh/owner/build"}
if [ "$#" -gt 1 ]; then
    echo 'Usage: sh ssh/owner/build.sh [NEW_OUTPUT_DIRECTORY]' >&2
    exit 2
fi
case "$output" in /*) ;; *) output="$repo/$output";; esac
if [ -e "$output" ] || [ -L "$output" ]; then
    echo 'Choose a new owner SSH output directory.' >&2
    exit 1
fi
image=p2000-dropbear-musl:1.2.6
image_id=$(docker image inspect "$image" --format '{{.Id}}')
# A tool image rebuilt from ssh/Dockerfile.toolchain has another ID. Name that
# ID, or "any", in DROPBEAR_TOOLCHAIN_ID to accept it. See ssh/README.md.
DROPBEAR_TOOLCHAIN_ID=${DROPBEAR_TOOLCHAIN_ID:-sha256:01eb21b356823a37047f1e9f7147409fc98a09def19ce711a45ff40a8855eb36}
if [ "$DROPBEAR_TOOLCHAIN_ID" != any ] && [ "$image_id" != "$DROPBEAR_TOOLCHAIN_ID" ]; then
    echo "Owner SSH tool image $image has ID $image_id, expected $DROPBEAR_TOOLCHAIN_ID (DROPBEAR_TOOLCHAIN_ID=any accepts a rebuilt one)." >&2
    exit 1
fi
python3 "$repo/ssh/verify_dropbear.py" --sources-only
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT HUP INT TERM
tar -xjf "$repo/ssh/build/sources/dropbear-2026.94.tar.bz2" -C "$scratch"
(cd "$scratch/dropbear-2026.94" && patch -F 0 -p1 < "$repo/ssh/owner/dropbear-owner.patch")
mkdir "$output"
# As the calling user: with --cap-drop ALL, root in the container cannot read the 0700 scratch
# directory or write the output on a Linux host (Docker Desktop hides this).
docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges --user "$(id -u):$(id -g)" \
    --tmpfs /tmp:rw,exec,size=384m -v "$repo/ssh:/ssh:ro" -v "$output:/output" -v "$scratch:/sources:ro" \
    --entrypoint /bin/sh "$image" -ec '
        cd /tmp
        echo "7ac2f37c4d200da71285400d73eed3381476dfb254261d6c32eb554decf5f09a  /ssh/build/localoptions.h" | sha256sum -c -
        cp -R /sources/dropbear-2026.94 .
        cd dropbear-2026.94
        cp /ssh/owner/credential.h src/p2000-ssh-credential.h
        sed "s/^#define DROPBEAR_SVR_PASSWORD_AUTH 0$/#define DROPBEAR_SVR_PASSWORD_AUTH 1/" /ssh/build/localoptions.h > localoptions.h
        printf "\n#define P2000_SSH_OWNER_AUTH 1\n" >> localoptions.h
        CC=/opt/p2000-musl/bin/musl-gcc AR=arm-linux-gnueabihf-ar \
          RANLIB=arm-linux-gnueabihf-ranlib STRIP=arm-linux-gnueabihf-strip \
          CFLAGS="-Os -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard -ffunction-sections -fdata-sections" \
          LDFLAGS="-static -Wl,--gc-sections -Wl,--build-id=sha1" \
          ./configure --host=arm-linux-musleabihf --enable-static --disable-zlib \
          --disable-pam --disable-lastlog --disable-utmp --disable-utmpx \
          --disable-wtmp --disable-wtmpx > /output/configure.log 2>&1
        grep -q "^#define HAVE_OPENPTY" config.h
        grep -q "^#define HAVE_CRYPT 1" config.h
        make -j4 PROGRAMS=dropbear > /output/compile.log 2>&1
        for name in dropbear; do
            arm-linux-gnueabihf-strip "$name"
            cp "$name" /output/
            arm-linux-gnueabihf-readelf -h -l -A -d -V "$name" > "/output/$name.readelf.txt"
        done
        cp config.h localoptions.h /output/
    '
(cd "$output" && shasum -a 256 dropbear > SHA256SUMS && cat SHA256SUMS)
