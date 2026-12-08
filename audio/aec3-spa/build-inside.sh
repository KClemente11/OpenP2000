#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Runs inside the p2000-aec3-spa-builder container (network off). /repo is the
# read-only checkout, /output the generated build directory with the prepared
# (hash-verified, extracted) sources in /output/webrtc-audio-processing-2.1.
set -eu
src=/output/webrtc-audio-processing-2.1
out=/output/obj
mkdir -p "$out"
cc=arm-linux-gnueabihf-gcc
cxx=arm-linux-gnueabihf-g++
# Same code-generation flags as the retired audio/aec3 build (Cortex-A5, NEON/VFPv4,
# hard float, no fast-math); the plugin is a normal glibc-dynamic DSO instead.
common='-O3 -fPIC -mcpu=cortex-a5 -mfpu=neon-vfpv4 -mfloat-abi=hard -ffunction-sections -fdata-sections -fvisibility=hidden -fno-fast-math -ffp-contract=off'
webrtc_defs='-DWEBRTC_POSIX -DWEBRTC_LINUX -DWEBRTC_HAS_NEON -DWEBRTC_ARCH_ARM -DWEBRTC_ARCH_ARM_V7 -DWEBRTC_APM_DEBUG_DUMP=0 -DNDEBUG'

# AEC3_SPA_FLAVOR=unsafe-math builds a second library with -funsafe-math-optimizations
# (fewer instructions, floating-point results differ slightly; README.md section 5.4).
flavor=${AEC3_SPA_FLAVOR:-default}
suffix=""; cross=/repo/audio/aec3-spa/arm.ini
if [ "$flavor" = unsafe-math ]; then
    suffix=".unsafe-math"
    common=$(echo "$common" | sed 's/-fno-fast-math -ffp-contract=off/-funsafe-math-optimizations/')
    cross=/output/arm.unsafe-math.ini
    sed "s/'-fvisibility=hidden'/'-fvisibility=hidden', '-funsafe-math-optimizations'/" /repo/audio/aec3-spa/arm.ini > "$cross"
elif [ "$flavor" != default ]; then
    echo "unknown AEC3_SPA_FLAVOR $flavor" >&2; exit 2
fi
meson=/output/meson$suffix
# b_ndebug=true: without it Meson adds -D_GLIBCXX_ASSERTIONS=1 (bounds checks in every
# std::vector/std::array access of the DSP loops; 3-4 % of the executed instructions).
meson setup --wipe "$meson" "$src" --cross-file "$cross" \
    --wrap-mode=nodownload -Dneon=enabled -Db_ndebug=true > /output/configure.log 2>&1
if ! ninja -C "$meson" -j"$(nproc)" \
        webrtc/modules/audio_processing/libwebrtc-audio-processing-2.a > /output/compile.log 2>&1; then
    tail -80 /output/compile.log
    exit 1
fi

inc="-isystem $src/webrtc -isystem $src/subprojects/abseil-cpp-20240722.0"
# engine.cc holds the configuration of the retired audio/aec3 adapter.cc (the proven profile) plus
# the fast profiles; smoke-test.sh checks the proven profiles against the outputs of
# the first plugin version, which compiled adapter.cc itself.
"$cxx" -std=c++17 $common -fvisibility-inlines-hidden $webrtc_defs -Wall -Wextra -Werror $inc \
    -I /repo/audio/aec3-spa -c /repo/audio/aec3-spa/engine.cc -o "$out/engine.o"
"$cxx" -std=c++17 $common -fvisibility-inlines-hidden $webrtc_defs -Wall -Wextra -Werror \
    -isystem /usr/include/spa-0.2 \
    -c /repo/audio/aec3-spa/aec-p2000.cc -o "$out/aec-p2000.o"
"$cc" -std=c11 $common -Wall -Wextra -Werror -I /repo/audio/aec3-spa \
    -c /repo/audio/aec3-spa/settings-lite.c -o "$out/settings-lite.o"

archives=$(find "$meson" -name '*.a' -type f | sort)
"$cxx" -shared -Wl,-z,defs -Wl,-z,relro -Wl,-z,now -Wl,--as-needed -Wl,--gc-sections \
    -Wl,--exclude-libs,ALL -Wl,-soname,libspa-aec-p2000.so \
    -Wl,--version-script=/repo/audio/aec3-spa/exports.map \
    -Wl,-Map,"/output/libspa-aec-p2000$suffix.map" \
    -o "/output/libspa-aec-p2000$suffix.so" \
    "$out/aec-p2000.o" "$out/engine.o" "$out/settings-lite.o" \
    -Wl,--start-group $archives -Wl,--end-group -lm
arm-linux-gnueabihf-strip --strip-unneeded -o "/output/libspa-aec-p2000$suffix.stripped.so" "/output/libspa-aec-p2000$suffix.so"

# Smoke-test driver (plain C, loads the plugin through the SPA factory ABI).
"$cc" -std=gnu11 -O2 -Wall -Wextra -Werror -isystem /usr/include/spa-0.2 \
    -c /repo/audio/aec3-spa/smoke.c -o "$out/smoke.o"
"$cc" -o /output/spa-aec-smoke "$out/smoke.o" -ldl -lm

arm-linux-gnueabihf-readelf -h -A -d -V "/output/libspa-aec-p2000$suffix.stripped.so" > "/output/plugin$suffix.readelf.txt"
arm-linux-gnueabihf-nm -D --defined-only "/output/libspa-aec-p2000$suffix.stripped.so" > "/output/plugin$suffix.exports.txt"
echo "_GLIBCXX_ASSERTIONS in compile commands: $(grep -c -- -D_GLIBCXX_ASSERTIONS "$meson/compile_commands.json")"
"$cc" --version | head -1 > /output/compiler.txt
meson --version > /output/meson-version.txt
dpkg-query -W g++-arm-linux-gnueabihf gcc-arm-linux-gnueabihf libspa-0.2-dev libc6-dev-armhf-cross libstdc++-14-dev-armhf-cross > /output/toolchain-packages.txt
ls -l "/output/libspa-aec-p2000$suffix.so" "/output/libspa-aec-p2000$suffix.stripped.so"
