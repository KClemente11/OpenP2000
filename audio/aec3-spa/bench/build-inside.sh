#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Inside p2000-aec3-bench: build the static bench binary for one compiler variant.
#   build-inside.sh VARIANT        (base | noassert | vfpv4 | noassert-vfpv4 | unsafe | lto)
# /repo = checkout (read-only), /output = audio/aec3-spa/build/src (prepared sources).
# "base" is the flag set of the first plugin build (measured on the unit); the plugin is
# now built like "noassert".
set -eu
variant=$1
src=/output/webrtc-audio-processing-2.1
dir=/output/bench/$variant
mkdir -p "$dir"
extra=""; meson_opts=""; lto=""
case "$variant" in
    base) ;;
    noassert) meson_opts="-Db_ndebug=true" ;;                 # drops meson's -D_GLIBCXX_ASSERTIONS=1
    vfpv4) extra="-mfpu=neon-vfpv4" ;;                        # undo the build's trailing -mfpu=neon
    noassert-vfpv4) meson_opts="-Db_ndebug=true"; extra="-mfpu=neon-vfpv4" ;;
    unsafe) meson_opts="-Db_ndebug=true"; extra="-mfpu=neon-vfpv4 -funsafe-math-optimizations" ;;
    lto) meson_opts="-Db_ndebug=true -Db_lto=true"; extra="-mfpu=neon-vfpv4"; lto="-flto=auto" ;;
    *) echo "unknown variant $variant" >&2; exit 2 ;;
esac
common='-O3 -mcpu=cortex-a5 -mfpu=neon-vfpv4 -mfloat-abi=hard -ffunction-sections -fdata-sections -fno-fast-math -ffp-contract=off'
webrtc_defs='-DWEBRTC_POSIX -DWEBRTC_LINUX -DWEBRTC_HAS_NEON -DWEBRTC_ARCH_ARM -DWEBRTC_ARCH_ARM_V7 -DWEBRTC_APM_DEBUG_DUMP=0 -DNDEBUG'
meson=$dir/meson
if [ ! -f "$meson/webrtc/modules/audio_processing/libwebrtc-audio-processing-2.a" ]; then
    # Compiler wrappers append the variant's flags after everything meson adds.
    for tool in gcc g++; do
        printf '#!/bin/sh\nexec arm-linux-gnueabihf-%s "$@" %s\n' "$tool" "$extra" > "$dir/$tool"
        chmod +x "$dir/$tool"
    done
    sed -e "s|^c = .*|c = '$dir/gcc'|" -e "s|^cpp = .*|cpp = '$dir/g++'|" \
        -e "s|^ar = .*|ar = 'arm-linux-gnueabihf-gcc-ar'|" /repo/audio/aec3-spa/arm.ini > "$dir/cross.ini"
    meson setup --wipe "$meson" "$src" --cross-file "$dir/cross.ini" --wrap-mode=nodownload \
        -Dneon=enabled $meson_opts > "$dir/configure.log" 2>&1
    ninja -C "$meson" -j"$(nproc)" webrtc/modules/audio_processing/libwebrtc-audio-processing-2.a \
        > "$dir/compile.log" 2>&1 || { tail -40 "$dir/compile.log"; exit 1; }
fi
inc="-isystem $src/webrtc -isystem $src/subprojects/abseil-cpp-20240722.0"
arm-linux-gnueabihf-g++ -std=c++17 $common $extra $lto $webrtc_defs -Wall -Wextra -Werror $inc -I /repo/audio/aec3-spa \
    -c /repo/audio/aec3-spa/engine.cc -o "$dir/engine.o"
arm-linux-gnueabihf-gcc -std=c11 $common -I /repo/audio/aec3-spa -c /repo/audio/aec3-spa/settings-lite.c -o "$dir/settings-lite.o"
arm-linux-gnueabihf-gcc -std=gnu11 -O2 -Wall -Wextra -Werror -c /repo/audio/aec3-spa/bench/bench.c -o "$dir/bench.o"
archives=$(find "$meson" -name '*.a' -type f | sort)
arm-linux-gnueabihf-g++ -static -O3 $lto -mcpu=cortex-a5 -mfpu=neon-vfpv4 -mfloat-abi=hard -Wl,--gc-sections \
    -o "$dir/aec-bench" "$dir/bench.o" "$dir/engine.o" "$dir/settings-lite.o" \
    -Wl,--start-group $archives -Wl,--end-group -lm -lpthread
arm-linux-gnueabihf-nm -n -S -C --defined-only "$dir/aec-bench" > "$dir/aec-bench.nm"
gcc -shared -fPIC -O2 -I /opt/qemu $(pkg-config --cflags glib-2.0) \
    -o /output/bench/insn-profile.so.tmp /repo/audio/aec3-spa/bench/insn-profile.c
mv /output/bench/insn-profile.so.tmp /output/bench/insn-profile.so
grep -c -- '-D_GLIBCXX_ASSERTIONS' "$meson/compile_commands.json" | sed "s|^|$variant: compile commands with _GLIBCXX_ASSERTIONS: |"
ls -l "$dir/aec-bench"
