# Source code for an OpenP2000 image

An OpenP2000 image contains programs under the GPL and the LGPL. Whoever gives
an image to someone else has to give them the matching source as well, or a
way to get it. This file says, for each part of an image, where its exact
source is and what has to be kept with a build so that this stays true.

The licences are in [LICENSING.md](LICENSING.md) and
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). The root build copies this
file into the image as `/usr/share/doc/openp2000/SOURCE.md`.

## Written offer

An image is built from this repository; whoever builds one and passes it on is
its distributor. If you received an OpenP2000 image from someone, ask that
person for the source of that build. When the project itself publishes an
image, it publishes with it, in the same place, the records and source
archives named under
[What to keep with every image](#what-to-keep-with-every-image).

## Where each part's source is

### The project's own code

This repository, at the commit the image was built from. The build scripts are
part of the source: `kernel-boot/k612/build.sh`, `inner.sh`,
`install/build.sh`, `install/inner.sh`, `rootfs/build.sh`, `rootfs/trim.sh`,
`rootfs-nand/build.sh`, `webui/build-armv7.sh`, `ssh/build-dropbear.sh`,
`ssh/owner/build.sh`, `audio/aec3-spa/build.sh`, `release/build-release.sh`,
and the build image definitions `kernel-boot/k419/Dockerfile`,
`docker_build/Dockerfile.rootfs-tools`, `docker_build/Dockerfile.livi-base`,
`audio/aec3-spa/Dockerfile` and `ssh/Dockerfile.toolchain` (and the fork's
`platform/p2000/Dockerfile`). A release carries all of it as
`openp2000-<version>-src.tar.gz`.

### Kernel image

| Part | Exact source | Pinned by |
| --- | --- | --- |
| Linux kernel | `https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.118.tar.xz`, then the patches in `kernel-boot/k612/patches/` in the order `inner.sh` applies them, the files in `kernel-boot/k612/src/`, `modules/`, `nand/`, the device tree in use, and the configuration `inner.sh` and `install/*.fragment` produce | SHA-256 in `kernel-boot/k612/build.sh` |
| LCD controller driver | `linux/drivers/video/fbdev/arkmicro/ark1668_lcdfb.c`, `ark1668_lcdc_funcs.c`, `ark1668_lcdc.h`, `ark_lcdc_common.h` and `linux/include/linux/soc/arkmicro/ark1668_lcdc_regs.h` of <https://github.com/yogihybo/linux-arkmicro> (yogihybo's P305 project's copy of ArkMicro's SDK, which Wh1terat published at <https://github.com/Wh1terat/linux-arkmicro>; see [PROVENANCE.md](kernel-boot/PROVENANCE.md)) at commit `fee2b89efd2ad51269e32789dc004aad5cfc3eca`, then `kernel-boot/k419/patches/0002`-`0004` and `kernel-boot/k612/patches/0001`, `0010` | The commit, checked by `kernel-boot/k419/inner.sh` and `kernel-boot/k612/inner.sh` |
| Other ArkMicro drivers | In this repository; their originals are in the same tree at the same commit ([PROVENANCE.md](kernel-boot/PROVENANCE.md)) | |
| BusyBox | Debian bookworm source package `busybox`, the version of the `busybox-static` binary in the build image | The snapshot.debian.org time `DEBIAN_SNAPSHOT` in `kernel-boot/k419/Dockerfile` (20261119T094900Z): `busybox-static_1.35.0-4+deb12u1+b1_armel.deb`, kept under `/opt` in the image |
| hostapd | Debian bookworm source package `wpa`, built with `kernel-boot/k419/hostapd/hostapd.config` | The same snapshot time; the source package is kept in the build image under `/opt/wpa-src` (`wpa_2.10-12+deb12u3`) |
| libnl, GNU C Library (static parts) | Debian bookworm source packages `libnl3` and `glibc`, the versions of `libnl-3-dev:armhf` and `libc6-dev:armhf` in the build image | The same snapshot time (3.7.0-0.2 and 2.36-9+deb12u14) |
| Monocypher | `kernel-boot/k612/ota/monocypher/` (4.0.2, unchanged) | SHA-256 in its `README.md` |
| nolibc | `tools/include/nolibc/` of the Linux 6.12.118 archive | with the kernel |

### Firmware and data files

| Part | Where it comes from | Pinned by |
| --- | --- | --- |
| `rtw8821c_fw.bin`, `rtl8761b_fw.bin`, `rtl8761b_config.bin` | linux-firmware, tag `20261019` (`kernel-boot/k612/build.sh`). Binary only: Realtek publishes no source | SHA-256 in `kernel-boot/k612/inner.sh` |
| `regulatory.db`, `regulatory.db.p7s` | `wireless-regdb-2026.09.03.tar.xz` from kernel.org; the archive holds the database's source text `db.txt` | SHA-256 in `kernel-boot/k612/inner.sh` |

### Root file system

| Part | Exact source | Pinned by |
| --- | --- | --- |
| Debian packages | The Debian source package of every installed package, in the version listed in the image's `/usr/share/doc/openp2000/debian-packages.txt` (columns: binary package, version, source package, source version). Debian keeps every version it ever published at <https://snapshot.debian.org/> | The base image by digest and the snapshot.debian.org time `DEBIAN_SNAPSHOT` in `rootfs/build.sh` (20261124T220000Z), recorded in the image as `/usr/share/doc/openp2000/debian-snapshot.txt` and in a release's `BUILDINFO`. Every source package version is at `https://snapshot.debian.org/archive/debian/<time>/` |
| User interface and CarPlay stack (`/opt/openp2000/`) | The OpenP2000 fork of LIVI at the commit the binaries were built from, with its `native/Cargo.lock`, which pins every Rust crate. LIVI itself: <https://github.com/f-io/LIVI> | The fork is LIVI at the upstream commit named in `kernel-boot/k612/research/patches-proposed/README.md` plus the `openp2000-*.patch` series in this repository, applied with `git am`. Every release carries the patched tree as `openp2000-livi-<version>-src.tar.gz`, and its `BUILDINFO` names the upstream commit, the patches' hashes and the Rust toolchain |
| FFmpeg (optional) | `https://ffmpeg.org/releases/ffmpeg-7.1.1.tar.xz`, configured as in `kernel-boot/k612/rootfs/ffmpeg-slim/build.sh` | SHA-256 in that script |
| gst-libav (optional) | `https://gstreamer.freedesktop.org/src/gst-libav/gst-libav-1.26.2.tar.xz` | SHA-256 in that script |
| Echo canceller plugin | `webrtc-audio-processing-2.1.tar.xz` and `abseil-cpp-20240722.0.tar.gz` with the Meson wrap patch, prepared by `audio/aec3-spa/prepare.py`, plus `audio/aec3-spa/` | SHA-256 in `audio/aec3-spa/source.json` |
| Dropbear | `dropbear-2026.94.tar.bz2` with `ssh/owner/dropbear-owner.patch` and `ssh/owner/credential.h` | SHA-256 in `ssh/build-dropbear.sh` |
| musl | `musl-1.2.6.tar.gz` (Debian's `musl_1.2.6.orig.tar.gz`) | SHA-256 in `ssh/build-dropbear.sh` |
| Web interface | `kernel-boot/k612/webui/` | this repository |

The Dropbear and musl archives are pinned by hash, and so is the Dropbear
binary a NAND root accepts (`DROPBEAR_SHA256` in
`kernel-boot/k612/rootfs-nand/build.sh`). Since 2026-12-12 it is built with
`ssh/Dockerfile.toolchain` (Debian bookworm's ARM cross compiler from a
snapshot, and a static musl 1.2.6); two builds gave the same binary. The binary
the car ran before was built with an earlier local toolchain image whose
Dockerfile is not here; see [ssh/README.md](ssh/README.md). The web interface
binary is built with the same toolchain image.

## What each release carries

`release/build-release.sh` (see [docs/BUILDING.md](docs/BUILDING.md)) writes,
and CI publishes with every release, beside the images:

1. `openp2000-<version>-src.tar.gz`: this repository at the built commit.
2. `openp2000-livi-<version>-src.tar.gz`: the patched LIVI tree the binaries in
   `/opt/openp2000` were built from.
3. `packages.txt` and `packages-source.txt`: every Debian package of the root
   with its source package and version. With the snapshot time in `BUILDINFO`,
   `https://snapshot.debian.org/` serves those exact source packages.
4. `BUILDINFO`: the commits, the snapshot times and base image digests of the
   root and of every build image, the hash of every downloaded archive (kernel,
   firmware, wireless-regdb, FFmpeg, gst-libav, webrtc-audio-processing,
   Abseil, Dropbear, musl), and the hashes of the outputs.

Whoever passes on a release image passes these on with it. An image built
some other way needs the same set: the commits, `packages.txt` and
`packages-source.txt` from the root build output
(`kernel-boot/build/k612/rootfs/`), and the archives named above.

## Known gaps

- Two builds of one commit give the same kernel, package set, source archives and programs,
  but not yet the same root image bytes (see
  [kernel-boot/k612/install/ARTIFACTS.md](kernel-boot/k612/install/ARTIFACTS.md)).
- The build does not download or archive the Debian source packages
  themselves; a release points at them through `packages-source.txt` and the
  snapshot time. snapshot.debian.org keeps them.
- The apt-installed packages of the build images (compilers, tools) are pinned
  by snapshot time, but the build images themselves are not bit-for-bit
  reproducible (Docker records build times); the snapshot fixes their package versions.
- The licence file for the Realtek firmware has not been read from the
  linux-firmware tag and its text is not in this repository
  ([THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md#realtek-firmware)).
