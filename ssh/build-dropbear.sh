#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
set -eu

# Source archives are immutable inputs. No secrets or device host keys are built.
dropbear_repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
dropbear_build="$dropbear_repo/ssh/build"
dropbear_source="$dropbear_build/sources"
dropbear_version=2026.94
dropbear_sha=e098034a843699200c8c977a991fff73159735bf795d5f72ef672c41a6b1ae81
musl_sha=d585fd3b613c66151fc3249e8ed44f77020cb5e6c1e635a616d3f9f82460512a

fetch_source() {
    if [ ! -f "$2" ]; then
        curl -fL --retry 2 --connect-timeout 15 --max-time 180 "$1" -o "$2.tmp"
        mv "$2.tmp" "$2"
    fi
}

if [ "${1:-}" != --inside ]; then
    mkdir -p "$dropbear_source"
    fetch_source "https://matt.ucc.asn.au/dropbear/releases/dropbear-$dropbear_version.tar.bz2" \
        "$dropbear_source/dropbear-$dropbear_version.tar.bz2"
    # Debian mirrors the unmodified upstream archive and its upstream signature.
    fetch_source https://deb.debian.org/debian/pool/main/m/musl/musl_1.2.6.orig.tar.gz \
        "$dropbear_source/musl-1.2.6.tar.gz"
    python3 "$dropbear_repo/ssh/verify_dropbear.py" --sources-only
    if dropbear_base_id=$(docker image inspect --format '{{.Id}}' p2000-launcher-qt474:0.1 2>/dev/null); then
        # The earlier compiler image is here: the build the pinned hashes came from.
        if [ "$dropbear_base_id" != sha256:eb8b897cd6e91d95df324783d20067f68fc310f61729e53fb015eec84982bff0 ]; then
            echo 'Refusing an unreviewed ARM compiler image; update the provenance contract deliberately.' >&2
            exit 1
        fi
        docker build --network none -t p2000-dropbear-musl:1.2.6 \
            -f "$dropbear_repo/ssh/Dockerfile.dropbear" "$dropbear_repo/ssh"
        dropbear_images='p2000-launcher-qt474:0.1 p2000-dropbear-musl:1.2.6 p2000-emulation:0.1'
    else
        # A fresh checkout: build the toolchain from a public base instead. This
        # downloads the base image and compiler packages. See ssh/README.md.
        echo 'p2000-launcher-qt474:0.1 is absent; building the toolchain from ssh/Dockerfile.toolchain (untested recipe).' >&2
        echo 'The binaries may differ from the pinned hashes; ssh/README.md says what to record.' >&2
        docker build -t p2000-dropbear-musl:1.2.6 \
            -f "$dropbear_repo/ssh/Dockerfile.toolchain" "$dropbear_repo/ssh"
        dropbear_images='p2000-dropbear-musl:1.2.6 p2000-emulation:0.1'
    fi
    # shellcheck disable=SC2086
    docker image inspect $dropbear_images > "$dropbear_build/toolchain-images.json"
    docker run --rm --network none -v "$dropbear_repo:/work" -w /work \
        p2000-dropbear-musl:1.2.6 sh ssh/build-dropbear.sh --inside
    docker run --rm --network none -v "$dropbear_build:/ssh" \
        --entrypoint /bin/sh p2000-emulation:0.1 -c \
        'qemu-arm-static /ssh/openpty-probe > /ssh/openpty-runtime.txt 2>&1'
    exec python3 "$dropbear_repo/ssh/verify_dropbear.py"
fi

cd /work/ssh/build
echo "$dropbear_sha  sources/dropbear-$dropbear_version.tar.bz2" | sha256sum -c -
echo "$musl_sha  sources/musl-1.2.6.tar.gz" | sha256sum -c -
rm -rf "dropbear-$dropbear_version"
tar -xjf "sources/dropbear-$dropbear_version.tar.bz2"
cd "dropbear-$dropbear_version"
cat > localoptions.h <<'OPTIONS'
/* Public-key-only maintenance shell; retain upstream strict ownership checks. */
#define DROPBEAR_SVR_PASSWORD_AUTH 0
#define DROPBEAR_SVR_PAM_AUTH 0
#define DROPBEAR_SVR_PUBKEY_AUTH 1
#define DROPBEAR_ED25519 1
#define DROPBEAR_DSS 0
#define DROPBEAR_RSA_SHA1 0
#define DROPBEAR_SHA1_HMAC 0
#define DROPBEAR_SHA1_96_HMAC 0
#define DROPBEAR_DH_GROUP14_SHA1 0
#define DROPBEAR_X11FWD 0
/* A separate SFTP server is intentionally not included in this payload. */
#define DROPBEAR_SFTPSERVER 0
OPTIONS
cp localoptions.h ../localoptions.h
# Verify the real target libc/header/link path, rather than assuming that a
# cross-configure feature test describes Linux terminal support correctly.
cat > ../openpty-probe.c <<'PROBE'
#define _GNU_SOURCE
#include <pty.h>
#include <stdio.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>
int main(void) {
    int master, slave;
    char buffer[4] = {0};
    const char *name;
    struct termios settings;
    if (openpty(&master, &slave, NULL, NULL, NULL)) { perror("openpty"); return 1; }
    name = ttyname(slave);
    if (!name || !isatty(slave) || tcgetattr(slave, &settings)) { perror("tty"); return 1; }
    cfmakeraw(&settings);
    if (tcsetattr(slave, TCSANOW, &settings) || write(slave, "PTY", 3) != 3
        || read(master, buffer, 3) != 3 || memcmp(buffer, "PTY", 3)) {
        perror("terminal transfer"); return 1;
    }
    printf("PASS: openpty %s and terminal data transfer\n", name);
    close(master); close(slave);
    return 0;
}
PROBE
/opt/p2000-musl/bin/musl-gcc -static -Os -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard \
    -Wall -Wextra -Werror ../openpty-probe.c -o ../openpty-probe
arm-linux-gnueabihf-readelf -h -l -A -d ../openpty-probe > ../openpty-probe.readelf.txt
CC=/opt/p2000-musl/bin/musl-gcc AR=arm-linux-gnueabihf-ar \
    RANLIB=arm-linux-gnueabihf-ranlib STRIP=arm-linux-gnueabihf-strip \
    CFLAGS='-Os -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=hard -ffunction-sections -fdata-sections' \
    LDFLAGS='-static -Wl,--gc-sections -Wl,--build-id=sha1' \
    ./configure --host=arm-linux-musleabihf --enable-static --disable-zlib \
      --disable-pam --disable-lastlog --disable-utmp --disable-utmpx \
      --disable-wtmp --disable-wtmpx > ../configure.log 2>&1
# --enable-static only sets Makefile link flags. Configure itself also needs
# -static, otherwise musl/libgcc feature probes can fail with undefined raise
# and silently select obsolete BSD PTYs. Never ship that fallback on Linux.
grep -q '^#define HAVE_OPENPTY' config.h
make -j4 PROGRAMS='dropbear dropbearkey' > ../compile.log 2>&1
for binary in dropbear dropbearkey; do
    arm-linux-gnueabihf-strip "$binary"
    cp "$binary" "../$binary"
    arm-linux-gnueabihf-readelf -h -l -A -d "$binary" > "../$binary.readelf.txt"
done
cp config.h ../config.h
cp LICENSE ../LICENSE.dropbear
cp /opt/p2000-musl/COPYRIGHT ../LICENSE.musl
arm-linux-gnueabihf-gcc --version > ../compiler-version.txt
sha256sum ../dropbear ../dropbearkey
