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
`ssh/owner/build.sh`, `audio/aec3-spa/build.sh`, and the build image
definitions `kernel-boot/k419/Dockerfile`, `audio/aec3-spa/Dockerfile`,
`ssh/Dockerfile.toolchain` and `ssh/Dockerfile.dropbear`.

### Kernel image

| Part | Exact source | Pinned by |
| --- | --- | --- |
| Linux kernel | `https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.118.tar.xz`, then the patches in `kernel-boot/k612/patches/` in the order `inner.sh` applies them, the files in `kernel-boot/k612/src/`, `modules/`, `nand/`, the device tree in use, and the configuration `inner.sh` and `install/*.fragment` produce | SHA-256 in `kernel-boot/k612/build.sh` |
| LCD controller driver | `linux/drivers/video/fbdev/arkmicro/ark1668_lcdfb.c`, `ark1668_lcdc_funcs.c`, `ark1668_lcdc.h`, `ark_lcdc_common.h` and `linux/include/linux/soc/arkmicro/ark1668_lcdc_regs.h` of <https://github.com/yogihybo/linux-arkmicro> (the Limcet P305 project's copy of ArkMicro's SDK, which Wh1terat published at <https://github.com/Wh1terat/linux-arkmicro>; see [PROVENANCE.md](kernel-boot/PROVENANCE.md)) at commit `fee2b89efd2ad51269e32789dc004aad5cfc3eca`, then `kernel-boot/k419/patches/0002`-`0004` and `kernel-boot/k612/patches/0001`, `0010` | The commit, checked by `kernel-boot/k419/inner.sh` and `kernel-boot/k612/inner.sh` |
| Other ArkMicro drivers | In this repository; their originals are in the same tree at the same commit ([PROVENANCE.md](kernel-boot/PROVENANCE.md)) | |
| BusyBox | Debian bookworm source package `busybox`, the version of the `busybox-static` binary in the build image | **Not pinned.** `kernel-boot/k419/Dockerfile` downloads the current bookworm package when the build image is made. The image used so far holds `busybox-static_1.35.0-4+deb12u1+b1_armel.deb` under `/opt` |
| hostapd | Debian bookworm source package `wpa`, built with `kernel-boot/k419/hostapd/hostapd.config` | **Not pinned**, but the source package itself is kept in the build image under `/opt/wpa-src` (`wpa_2.10-12+deb12u3` so far) |
| libnl, GNU C Library (static parts) | Debian bookworm source packages `libnl3` and `glibc`, the versions of `libnl-3-dev:armhf` and `libc6-dev:armhf` in the build image | **Not pinned** (3.7.0-0.2 and 2.36-9+deb12u14 so far) |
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
| Debian packages | The Debian source package of every installed package, in the version listed in the image's `/usr/share/doc/openp2000/debian-packages.txt` (columns: binary package, version, source package, source version). Debian keeps every version it ever published at <https://snapshot.debian.org/> | **Not pinned.** `rootfs/build.sh` installs from the live Debian archive (`debian:trixie-slim`, `apt-get install`), so two builds on different days can differ. The list in the image is the record of what a given build contains |
| User interface and CarPlay stack (`/opt/openp2000/`) | The OpenP2000 fork of LIVI at the commit the binaries were built from, with its `native/Cargo.lock`, which pins every Rust crate. LIVI itself: <https://github.com/f-io/LIVI> | **The fork has no public address yet.** Its `NOTICE` names `https://github.com/gozmanyoni/OpenP2000` and says that address is a placeholder. The repository now exists but is empty (checked 2026-12-10), and the fork's source is not in it yet. Until the fork is published, an image that contains `/opt/openp2000` cannot be passed on with a working source link |
| FFmpeg (optional) | `https://ffmpeg.org/releases/ffmpeg-7.1.1.tar.xz`, configured as in `kernel-boot/k612/rootfs/ffmpeg-slim/build.sh` | SHA-256 in that script |
| gst-libav (optional) | `https://gstreamer.freedesktop.org/src/gst-libav/gst-libav-1.26.2.tar.xz` | SHA-256 in that script |
| Echo canceller plugin | `webrtc-audio-processing-2.1.tar.xz` and `abseil-cpp-20240722.0.tar.gz` with the Meson wrap patch, prepared by `audio/aec3-spa/prepare.py`, plus `audio/aec3-spa/` | SHA-256 in `audio/aec3-spa/source.json` |
| Dropbear | `dropbear-2026.94.tar.bz2` with `ssh/owner/dropbear-owner.patch` and `ssh/owner/credential.h` | SHA-256 in `ssh/build-dropbear.sh` |
| musl | `musl-1.2.6.tar.gz` (Debian's `musl_1.2.6.orig.tar.gz`) | SHA-256 in `ssh/build-dropbear.sh` |
| Web interface | `kernel-boot/k612/webui/` | this repository |

The Dropbear and musl archives are pinned by hash, and so is the Dropbear
binary a NAND root accepts (`DROPBEAR_SHA256` in
`kernel-boot/k612/rootfs-nand/build.sh`). That binary hash was produced with
an earlier local toolchain image (Ubuntu 22.04 with the distribution's GCC
11.4.0 and binutils 2.38 for `arm-linux-gnueabihf`, and a static musl 1.2.6)
whose Dockerfile is not in this repository. `ssh/Dockerfile.toolchain` rebuilds
an equivalent toolchain from public parts; it is untested. A fresh toolchain
may produce a different, equally valid binary: build the root with
`DROPBEAR_SHA256=any` and keep the hash the build records, as
[ssh/README.md](ssh/README.md) describes. The web interface binary is built
with the same toolchain image.

## What to keep with every image

For an image that will be given to anyone else, keep these together with it,
and publish them with it:

1. The commit of this repository and, if the image contains `/opt/openp2000`,
   the commit of the LIVI fork.
2. `packages.txt` and `packages-source.txt` from the root build output
   (`kernel-boot/build/k612/rootfs/`), and a copy of the Debian source
   packages they name. `apt-get source --download-only` in a container with
   the same package lists fetches them on the build day; later they come from
   snapshot.debian.org.
3. The Debian source packages for BusyBox, hostapd (`wpa`), `libnl3` and
   `glibc` in the versions inside the build image `p2000-k419`. The `wpa`
   source is already in that image; the others are not.
4. The upstream archives the scripts download (kernel, wireless-regdb, FFmpeg,
   gst-libav, webrtc-audio-processing, Abseil, Dropbear, musl). They are
   pinned by hash, so their upstream addresses identify them, but a copy does
   not depend on those addresses staying up.

## Known gaps

- The Debian packages of the root and of the build image are not pinned to a
  snapshot. To make a build repeatable, point APT inside
  `rootfs/build.sh` and `kernel-boot/k419/Dockerfile` at
  `https://snapshot.debian.org/archive/debian/<timestamp>/` (with
  `Acquire::Check-Valid-Until "false"`), record the timestamp in the build
  output, and pin the base images (`debian:trixie-slim`, `debian:bookworm`) by
  digest. This has not been done.
- The build does not download or archive the Debian source packages; step 2
  above is manual.
- The LIVI fork is not published yet (see the table).
- The licence file for the Realtek firmware has not been read from the
  linux-firmware tag and its text is not in this repository
  ([THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md#realtek-firmware)).
- `ssh/Dockerfile.toolchain` has never been built (see Dropbear above).
