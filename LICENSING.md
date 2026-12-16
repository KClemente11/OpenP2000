# Licensing

Copyright (C) 2026 Yoni Gozman and the OpenP2000 contributors.

OpenP2000 is free software. My own work is under the **GNU General Public
License, version 3 or (at your option) any later version**
(`GPL-3.0-or-later`), except the Linux kernel work, which is under the
kernel's licence, **GPL-2.0**, and a few user-space programs (the web
interface and some small tools) that I published under GPL-2.0 and keep
there (see the table). The full text of GPL-3.0 is in
[LICENSE](LICENSE); the text of GPL-2.0 is `COPYING` in any Linux source tree
and `/usr/share/common-licenses/GPL-2` in a built image. The software comes
with no warranty; see sections 15 and 16 of the licence.

Every source file says which licence it is under in an
`SPDX-License-Identifier` line. That line decides. The table below is the
rule the lines follow and covers files that cannot carry one.

## What is under which licence

| Part | Paths | Licence |
| --- | --- | --- |
| Kernel drivers, platform code and kernel build files | `kernel-boot/k612/src/`, `kernel-boot/k612/modules/`, `kernel-boot/k612/nand/*.c`, `nand/Kbuild`, `kernel-boot/src/` | `GPL-2.0-only`, or `GPL-2.0-or-later` where the file says so (see below) |
| Device trees | `kernel-boot/**/*.dts`, `*.dtsi` | `GPL-2.0-only` |
| Kernel patches | `kernel-boot/k612/patches/`, `kernel-boot/k419/patches/` | The licence of the file each hunk changes (Linux: `GPL-2.0-only` unless that file says otherwise) |
| Kernel configuration fragments, module lists | `kernel-boot/k612/install/*.fragment`, `extra-modules.txt` | `GPL-2.0-only` |
| Web interface | `kernel-boot/k612/webui/` | `GPL-2.0-only` |
| Small tools whose header says so | most of `kernel-boot/k612/tools/*.c`, `tools/openp2000-dsp-test.py`, `kernel-boot/k419/tools/*.c`, `kernel-boot/tools/fbinfo.c` | `GPL-2.0-only` |
| OTA verifier, SSH key tool, NAND state tools | `kernel-boot/k612/ota/p2000-ota.c`, `ota/nolibc-shim/`, `install/p2000-sshkey.c`, `nand/mtd_rawdump.c`, `nand/p2000-statefs.c`, `nand/wguard-test.c` | `GPL-2.0-or-later` |
| Everything else the project wrote: build scripts, the initramfs and root scripts, the installer, the echo-canceller plugin, the SSH build, analysis scripts, tests | `kernel-boot/**/*.sh`, `*.py`, `kernel-boot/k612/initramfs/`, `install/`, `rootfs/`, `rootfs-nand/`, `ota/`, `perf/`, `branding/*.py`, `audio/`, `ssh/`, `scripts/`, `ghidra_scripts/`, `tests/`, `docker_build/` | `GPL-3.0-or-later` |
| Configuration files, installed into an image or read by a build; most carry no licence line | `kernel-boot/k612/rootfs/files/`, `rootfs-nand/ap/`, `rootfs-nand/trim-nand.list`, `*.conf`, `*.example`, `kernel-boot/k419/hostapd/hostapd.config`, `audio/aec3-spa/arm.ini`, `exports.map` | `GPL-3.0-or-later` |
| Documentation and research notes | `README.md`, `docs/`, `kernel-boot/**/*.md`, `kernel-boot/k612/research/`, `audio/**/*.md`, `ssh/**/*.md` | `GPL-3.0-or-later` |
| Artwork: the boot pictures and their masters | `kernel-boot/k612/branding/src/`, `previews/`, `bootlogo.png`, `bootlogo.jpg`, `splash.oms` | `GPL-2.0-only OR GPL-3.0-or-later`, at your choice (see below); the glyph outlines are Roboto, OFL-1.1 ([notices](THIRD-PARTY-NOTICES.md#roboto)) |
| Patches for the user interface | `kernel-boot/k612/research/patches-proposed/` | The licence of the LIVI fork they apply to: `GPL-3.0-or-later` with LIVI's attribution term ([notices](THIRD-PARTY-NOTICES.md#livi)). The built UI programs link Slint, which is used under GPL-3.0 only, so the binaries as a whole are distributed under GPL-3.0 |

`GPL-2.0` in an existing SPDX line is the kernel's spelling of `GPL-2.0-only`.

Why three GPL variants: code that is built into the Linux kernel, or copied
from it, has to be under the kernel's licence, GPL-2.0. The ports of the chip
maker's drivers are under GPL-2.0 like their originals; where an original says
"version 2 or later", the port either keeps that (the Hantro files and the
NAND driver) or narrows it to version 2 only, as
[kernel-boot/PROVENANCE.md](kernel-boot/PROVENANCE.md) lists file by file. Programs that run on their own are GPL-3.0-or-later,
unless their source already carried a GPL-2.0 line when the project was
published; those lines were kept as they were. GPL-2.0-only programs and
GPL-3.0-or-later programs are separate programs in the image; none is linked
with one of the other kind.

The boot artwork is the one thing that has to fit both: the kernel build puts
`splash.oms` into the device tree of the GPL-2.0 kernel image, and the same
design belongs to the GPL-3.0-or-later user interface. I own the
design and license it under either licence, `GPL-2.0-only OR
GPL-3.0-or-later`; the SVG masters say so. The tools that draw it
(`branding/*.py`) are GPL-3.0-or-later and are not part of any image.

## Code that came from elsewhere

Several kernel files are ports of GPL drivers from ArkMicro's Linux 4.19 SDK
for the ARK1668, which contains code by ArkMicro, Hantro and Texas
Instruments. The SDK was published by Wh1terat
(<https://github.com/Wh1terat/linux-arkmicro>); my build reads its files from
the copy kept by yogihybo's P305 project (an independent open source project for the Limcet P305 unit, not affiliated with Limcet)
(<https://github.com/yogihybo/linux-arkmicro>, pinned commit), which also
carries that project's own changes. Neither repository has a top-level licence
file, but the code is kernel code: the kernel in both carries the Linux
`COPYING` (GPL-2.0 with the syscall note), and the driver files carry GPL
notices or GPL `MODULE_LICENSE` lines. The ports keep their original
copyright notices and stay under the GPL-2.0.
[kernel-boot/PROVENANCE.md](kernel-boot/PROVENANCE.md) lists every kernel
driver and patch with its origin, its original copyright holder and its
licence, and says which data was taken from the original system.

Third-party source stored in this repository, under its own licence:

| Path | Origin | Licence |
| --- | --- | --- |
| `kernel-boot/k612/ota/monocypher/` | Monocypher 4.0.2, unchanged | BSD-2-Clause or CC0-1.0 ([text](kernel-boot/k612/ota/monocypher/LICENCE.md)) |
| `DCO` | Developer Certificate of Origin 1.1, The Linux Foundation, unchanged | Verbatim copying permitted, changes not (its own header) |

Builds fetch other upstream sources that are not stored here.
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) names everything that ends
up in a built image with its licence, and [SOURCE.md](SOURCE.md) says where
the source of each part comes from.

## No additional permission

The earlier public branch carried an additional permission under GPL-3.0
section 7 to combine my work with the vendor's proprietary firmware. It was
needed because that work ran inside the vendor's programs. OpenP2000 replaces
the vendor's system and neither contains nor links with any vendor program,
so the permission is gone: the licences above apply without additions.

What "no vendor program" covers: the repository, and every image the build
makes from it, contain no code and no program of the head unit's vendor. The
values taken from the original system are listed in
[kernel-boot/PROVENANCE.md](kernel-boot/PROVENANCE.md). The system still runs
on the unit's original boot loaders, is installed through the original U-Boot
updater and talks to the original MCU firmware; none of those is in an image.
The recovery and stock-logo modes of `kernel-boot/k612/install/make-stick.sh`
copy vendor files that you supply from your own update package onto your own
stick; such a stick holds vendor software and is not to be passed on.

A NAND root built with `AP_PASSPHRASE_FILE` holds one unit's access point
passphrase. That is a secret, not a licence matter: such an image is for that
unit only and must not be shared, as the build says.

An image carries copies of this file, [SOURCE.md](SOURCE.md) and
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) in
`/usr/share/doc/openp2000/`. Their links to other files (for example
`LICENSE` and `kernel-boot/PROVENANCE.md`) refer to this repository.

## Contributions

Contributions are accepted under the licence of the part they change, as the
table above gives it. Only contribute work you have the right to license this
way, keep the notices of code you port, and add third-party code together
with its licence and an entry in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

Each commit carries a `Signed-off-by` line by its author, which certifies the
[Developer Certificate of Origin 1.1](DCO) (see
[CONTRIBUTING.md](CONTRIBUTING.md#sign-off-your-commits-dco)). There is no
contributor licence agreement: contributors keep their copyright and grant
no right to relicense. Commits made before 2026-12-16 carry no sign-off; they
are the copyright holder's own work.

## Names

"OpenP2000" is the name of this project. LIVI is the work of Lasse Heitgres;
OpenP2000's user interface and CarPlay stack are based on it, and LIVI's
licence asks that works containing it keep the line "Based on LIVI by Lasse
Heitgres" in their legal notices, such as an About screen, and in their
documentation ([notices](THIRD-PARTY-NOTICES.md#livi)). Names of vehicle makers, chip makers
and products are used only to say what the software works with.
