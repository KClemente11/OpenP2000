#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Offline cross-build of libspa-aec-p2000.so for the Debian trixie armhf stick root.
# No unit access, no change to any root image. Outputs go to the ignored audio/aec3-spa/build/.
#   sh audio/aec3-spa/build.sh            build
#   sh audio/aec3-spa/build.sh test       build + qemu smoke test (needs docker with armhf emulation)
# The three upstream archives are the ones pinned in audio/aec3-spa/source.json; their
# SHA-256 values are verified by audio/aec3-spa/prepare.py before anything is extracted.
# Put the archives in audio/aec3-spa/build/src/ (or point AEC3_ARCHIVES at a directory
# that already holds them, e.g. an earlier build directory).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
repo=$(git -C "$here" rev-parse --show-toplevel 2>/dev/null || (cd "$here/../.." && pwd))
build="$here/build"
archives=${AEC3_ARCHIVES:-"$build/src"}
mkdir -p "$build/src"
for f in webrtc-audio-processing-2.1.tar.xz abseil-cpp-20240722.0.tar.gz abseil-cpp_20240722.0-3_patch.zip; do
    [ -f "$archives/$f" ] || { echo "missing $archives/$f (see audio/aec3-spa/source.json)" >&2; exit 1; }
    [ "$archives/$f" -ef "$build/src/$f" ] || cp "$archives/$f" "$build/src/$f"
done
# Hash verification + extraction (existing, unmodified helper; takes the target directory).
python3 -I -c "
import sys; sys.path.insert(0, '$repo/audio/aec3-spa')
from pathlib import Path; import prepare
print(prepare.prepare(Path('$build/src')))"
# AEC3_SPA_IMAGE_READY=1: the image was just built from this Dockerfile (release/build-release.sh)
# The runs are as the calling user: with --cap-drop ALL, root in the container cannot write
# the output directory on a Linux host (Docker Desktop hides this).
[ -n "${AEC3_SPA_IMAGE_READY:-}" ] || docker build -q -t p2000-aec3-spa-builder:0.1 -f "$here/Dockerfile" "$here"
docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$repo:/repo:ro" -v "$build/src:/output" p2000-aec3-spa-builder:0.1 \
    sh /repo/audio/aec3-spa/build-inside.sh
cp "$build/src/libspa-aec-p2000.stripped.so" "$build/libspa-aec-p2000.so"
# Optional second library for an A/B on the unit: AEC3_SPA_FLAVOR=unsafe-math sh build.sh
if [ "${AEC3_SPA_FLAVOR:-}" = unsafe-math ]; then
    docker run --rm --network none --cap-drop ALL --security-opt no-new-privileges --user "$(id -u):$(id -g)" -e HOME=/tmp \
        -e AEC3_SPA_FLAVOR=unsafe-math -v "$repo:/repo:ro" -v "$build/src:/output" p2000-aec3-spa-builder:0.1 \
        sh /repo/audio/aec3-spa/build-inside.sh
    cp "$build/src/libspa-aec-p2000.unsafe-math.stripped.so" "$build/libspa-aec-p2000.unsafe-math.so"
fi
cp "$build/src/spa-aec-smoke" "$build/src/plugin.readelf.txt" "$build/src/plugin.exports.txt" \
   "$build/src/toolchain-packages.txt" "$build/src/compiler.txt" "$build/"
( cd "$build" && shasum -a 256 libspa-aec-p2000*.so spa-aec-smoke > SHA256SUMS && ls -l libspa-aec-p2000.so && cat SHA256SUMS plugin.readelf.txt | grep -E "NEEDED|SONAME|Tag_CPU_arch|Tag_FP_arch|Tag_Advanced_SIMD|libspa|spa-aec" )
[ "${1:-}" = test ] && exec sh "$here/smoke-test.sh"
exit 0
