# Third-party notices

An OpenP2000 image contains software from other authors. This file names each
part, its version and its licence, and carries the licence notices that must
travel with the copies the project builds itself. It goes with every image
that is given to someone else: the root build copies it into the image as
`/usr/share/doc/openp2000/THIRD-PARTY-NOTICES.md`.

The project's own licence is described in [LICENSING.md](LICENSING.md), where
each part's source comes from in [SOURCE.md](SOURCE.md), and the origin of the
kernel drivers in [kernel-boot/PROVENANCE.md](kernel-boot/PROVENANCE.md).

Versions below are the ones the build scripts pin. Where a script does not pin
a version the table says so and names the record that holds the version of a
given build.

## Kernel image (`zImage`, written to the kernel partition or started from the stick)

| Component | Version | Licence |
| --- | --- | --- |
| [Linux kernel](https://kernel.org/) | 6.12.118, with the patches in `kernel-boot/k612/patches/` and the drivers in `kernel-boot/k612/src/`, `modules/` and `nand/` | GPL-2.0-only with the Linux syscall note; parts under compatible licences, as each file says (`COPYING` and `LICENSES/` in the source) |
| ArkMicro ARK1668 drivers (timer, GPIO, MUSB glue, machine code, restart, I2S and codecs, NAND controller, Hantro decoder access, LCD controller), ported from ArkMicro's Linux 4.19.192 SDK. The SDK was published by Wh1terat (<https://github.com/Wh1terat/linux-arkmicro>); the build reads the copy kept by yogihybo's P305 project (<https://github.com/yogihybo/linux-arkmicro>), which has the same ArkMicro history plus that project's own changes | the P305 project copy at commit `fee2b89efd2a` | GPL-2.0, as the kernel's `COPYING` in both trees and each file's notice or `MODULE_LICENSE` say; some originals say "or later", and the ports narrow that to GPL-2.0-only. Copyright Arkmicro, Inc.; Texas Instruments; Hantro Products Oy; Jack Tang; author "Sim"; and, for changes made in the P305 project copy, their authors. The notices are in the files; the full list is in [PROVENANCE.md](kernel-boot/PROVENANCE.md) |
| [BusyBox](https://busybox.net/) (static, in the initramfs) | Debian bookworm `busybox-static`, armel; not pinned by the build (1.35.0-4+deb12u1+b1 in the build image used so far) | GPL-2.0-only |
| [hostapd](https://w1.fi/hostapd/) (static; in the initramfs or the module image) | Debian bookworm source package `wpa`; not pinned (2.10-12+deb12u3 so far), configuration `kernel-boot/k419/hostapd/hostapd.config` | BSD-3-Clause; [text below](#hostapd) |
| libnl (linked statically into hostapd) | Debian bookworm `libnl-3`, `libnl-genl-3` (3.7.0-0.2 so far) | LGPL-2.1-only |
| GNU C Library (linked statically into hostapd and into those of the project's small tools that are built with it, such as `p2000-mculisten`; Debian's prebuilt `busybox-static` binary carries its own static copy, of the glibc version Debian built it with) | Debian bookworm `libc6-dev:armhf` (2.36-9+deb12u14 so far) | LGPL-2.1-or-later; parts under other permissive licences (Debian's `copyright` file for `glibc`) |
| nolibc (compiled into `p2000-ota`) | `tools/include/nolibc` of Linux 6.12.118 | LGPL-2.1-or-later OR MIT |
| [Monocypher](https://monocypher.org/) (compiled into `p2000-ota`) | 4.0.2, in `kernel-boot/k612/ota/monocypher/` | BSD-2-Clause or CC0-1.0; [text below](#monocypher) |
| Boot picture | `kernel-boot/k612/branding/` | My design, Copyright (C) 2026 Yoni Gozman, `GPL-2.0-only OR GPL-3.0-or-later` ([LICENSING.md](LICENSING.md)); the letters are outlines of [Roboto](#roboto), OFL-1.1 |

The static programs that use LGPL libraries (BusyBox, hostapd and the small tools) can
be relinked: their source, the build scripts and the build image definition
(`kernel-boot/k419/Dockerfile`) are in this repository or named in
[SOURCE.md](SOURCE.md).

## Firmware and data files (in the module image and the root)

| Component | Version | Licence |
| --- | --- | --- |
| Realtek Wi-Fi firmware `rtw88/rtw8821c_fw.bin` | [linux-firmware](https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git) tag `20261019`, pinned by SHA-256 in `kernel-boot/k612/inner.sh` | Redistributable binary, no source, under `LICENCE.rtlwifi_firmware.txt` (Realtek): redistribution in binary form without modification, with the copyright notice and disclaimer reproduced in the documentation; no reverse engineering. [Text below](#realtek-firmware) |
| Realtek Bluetooth firmware `rtl_bt/rtl8761b_fw.bin`, `rtl8761b_config.bin` | the same tag, pinned by SHA-256 | The same licence, `LICENCE.rtlwifi_firmware.txt` ([below](#realtek-firmware)) |
| [wireless-regdb](https://wireless.wiki.kernel.org/en/developers/regulatory/wireless-regdb) `regulatory.db`, `regulatory.db.p7s` | 2026.09.03, pinned by SHA-256 | ISC (`LICENSE` in the archive) |

These are the only files in an image that come without source code.

### Realtek firmware

The build downloads the three Realtek files one by one from the linux-firmware
tag and checks their SHA-256. linux-firmware's `WHENCE` at tag `20261019`
names `LICENCE.rtlwifi_firmware.txt` (in the tree as
`LICENSES/LICENCE.rtlwifi_firmware.txt`) for `rtw88/rtw8821c_fw.bin`,
`rtl_bt/rtl8761b_fw.bin` and `rtl_bt/rtl8761b_config.bin`. The files are
used unmodified, and this file, which goes with every image as
`/usr/share/doc/openp2000/THIRD-PARTY-NOTICES.md`, reproduces the notice and
disclaimer as the licence asks. The firmware is also built into the kernel
image's initramfs; whoever passes on a kernel image on its own has to pass on
this file with it.

Text of `LICENCE.rtlwifi_firmware.txt` at tag `20261019`:

```text
Copyright (c) 2010, Realtek Semiconductor Corporation
All rights reserved.

Redistribution.  Redistribution and use in binary form, without
modification, are permitted provided that the following conditions are
met:

* Redistributions must reproduce the above copyright notice and the
  following disclaimer in the documentation and/or other materials
  provided with the distribution.
* Neither the name of Realtek Semiconductor Corporation nor the names of its
  suppliers may be used to endorse or promote products derived from this
  software without specific prior written permission.
* No reverse engineering, decompilation, or disassembly of this software
  is permitted.

Limited patent license. Realtek Semiconductor Corporation grants a world-wide,
royalty-free, non-exclusive license under patents it now or hereafter
owns or controls to make, have made, use, import, offer to sell and
sell ("Utilize") this software, but solely to the extent that any
such patent is necessary to Utilize the software alone, or in
combination with an operating system licensed under an approved Open
Source license as listed by the Open Source Initiative at
http://opensource.org/licenses.  The patent license shall not apply to
any other combinations which include this software.  No hardware per
se is licensed hereunder.

DISCLAIMER.  THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND
CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING,
BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND
FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT,
INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING,
BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS
OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR
TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE
USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH
DAMAGE.
```

## Root file system (Debian)

The root is Debian 13 "trixie" for armhf, installed from the Debian archive
when the image is built and then trimmed
(`kernel-boot/k612/rootfs/build.sh`, `trim.sh`, `rootfs-nand/trim-nand.list`).
The package versions are those of the archive on the build day; each image
records them in `/usr/share/doc/openp2000/debian-packages.txt` (binary
package, version, source package, source version), and the build keeps the
same list as `packages-source.txt`.

Every installed package's licence notice stays in the image as
`/usr/share/doc/<package>/copyright`, and the licence texts those files point
to are in `/usr/share/common-licenses/`. Images built before 2026-12-08 lack
these files and must not be passed on.

The packages the build asks for, and what they are in the system:

| Packages | Upstream | Licence (summary; the `copyright` files are authoritative) |
| --- | --- | --- |
| `gstreamer1.0-tools`, `-plugins-base`, `-plugins-good`, `-plugins-bad`, `-alsa`, `-pulseaudio`, `-pipewire`, `-plugins-base-apps`, `libgudev-1.0-0` | [GStreamer](https://gstreamer.freedesktop.org/) | LGPL-2.0-or-later and LGPL-2.1-or-later |
| the `faad` plugin of `gstreamer1.0-plugins-bad` and `libfaad2` (AAC decoding) | [FAAD2](https://github.com/knik0/faad2) | GPL-2.0-or-later |
| `pipewire`, `pipewire-pulse`, `wireplumber` | [PipeWire](https://pipewire.org/), WirePlumber | MIT; some PipeWire plugins LGPL-2.1-or-later |
| `bluez` | [BlueZ](http://www.bluez.org/) | GPL-2.0-or-later; libraries LGPL-2.1-or-later |
| `avahi-daemon`, `avahi-utils` | [Avahi](https://avahi.org/) | LGPL-2.1-or-later |
| `dbus`, `dbus-daemon` | D-Bus | AFL-2.1 or GPL-2.0-or-later |
| `alsa-utils`, `pulseaudio-utils`, `v4l-utils`, `i2c-tools`, `kmod`, `udev`, `iproute2`, `procps`, `strace`, `rfkill`, `ca-certificates`, `wireless-regdb` | their Debian packages | GPL-2.0-or-later, LGPL-2.1-or-later and others |
| everything these depend on, and the Debian base system (`libc6`, `systemd` libraries, `bash`, `coreutils`, ...) | Debian | as each `copyright` file says |

Not from Debian packages, added to the root by the build:

| Component | Version | Where it is in the image | Licence |
| --- | --- | --- | --- |
| OpenP2000 user interface and CarPlay stack, a fork of [LIVI](https://github.com/f-io/LIVI) | the fork commit the binaries were built from (`/opt/openp2000/MANIFEST.sha256` lists the files) | `/opt/openp2000/` | The LIVI and OpenP2000 source is GPL-3.0-or-later with [LIVI's additional term](#livi). The programs link Slint, which is used under GPL-3.0 (version 3 only), so the built programs as a whole are distributed under GPL-3.0 with that term. The Rust crates and other parts built into those programs (Slint, Smithay, nusb, GStreamer, Material Icons, Roboto and more) are listed with their licences in the fork's `CREDITS.md` and `native/Cargo.lock` |
| [FFmpeg](https://ffmpeg.org/) libraries, AAC decoders only (optional: `rootfs/ffmpeg-slim/build.sh`) | 7.1.1, pinned by SHA-256 | shared libraries under `/usr/lib/arm-linux-gnueabihf/` | LGPL-2.1-or-later (built without `--enable-gpl`, `--enable-nonfree` and `--enable-version3`) |
| [gst-libav](https://gstreamer.freedesktop.org/modules/gst-libav.html) (with the slim FFmpeg) | 1.26.2, pinned by SHA-256 | `libgstlibav.so` in the GStreamer plugin directory | LGPL-2.0-or-later |
| Call echo canceller `libspa-aec-p2000.so`: [webrtc-audio-processing](https://www.freedesktop.org/software/pulseaudio/webrtc-audio-processing/) and [Abseil](https://abseil.io/), with the project's `audio/aec3-spa/` code | webrtc-audio-processing 2.1 (WebRTC M131), Abseil 20240722.0, both pinned by SHA-256 in `audio/aec3-spa/source.json` | `/usr/lib/arm-linux-gnueabihf/spa-0.2/aec/` | BSD-3-Clause ([text below](#webrtc-audio-processing)) and Apache-2.0 (`/usr/share/common-licenses/Apache-2.0`); the four third-party parts of the archive that are linked into the plugin (PFFFT, the Ooura FFT, the RNNoise weights and `spl_sqrt_floor`) are under their own notices, [reproduced below](#parts-inside-webrtc-audio-processing); the project's code is GPL-3.0-or-later. It builds against PipeWire's SPA headers and follows the structure of PipeWire's `aec-webrtc` plugin (MIT, Wim Taymans and the PipeWire authors; notice in the `copyright` files of Debian's PipeWire packages in the image) |
| GCC runtime (the parts of `libgcc` and `libstdc++` that are linked into the plugin and the static programs) | as in the build images | in those files | GPL-3.0-or-later with the GCC Runtime Library Exception |
| [Dropbear SSH](https://matt.ucc.asn.au/dropbear/dropbear.html) (NAND root, `usr/share/p2000-stock/usr/sbin/dropbear`) | 2026.94 with [`ssh/owner/dropbear-owner.patch`](ssh/owner/dropbear-owner.patch) | static program | Dropbear: MIT-style, with bundled components under their own terms; [text below](#dropbear). My changes (`ssh/owner/dropbear-owner.patch`, `ssh/owner/credential.h`) are GPL-3.0-or-later, so the binary as a whole is distributed under GPL-3.0-or-later, with Dropbear's parts keeping their notices |
| [musl libc](https://musl.libc.org/) | 1.2.6 | linked statically into Dropbear and into `openp2000-webui` | MIT; [text below](#musl) |

## LIVI

LIVI is Copyright (C) 2025-2026 Lasse Heitgres and is licensed under
GPL-3.0-or-later with this additional term under section 7(b) of the licence
(from the fork's `NOTICE`): any work that contains LIVI or a part of it must
retain the attribution

> Based on LIVI by Lasse Heitgres (https://github.com/f-io/LIVI)

in its Appropriate Legal Notices, such as an About screen, and in its
documentation. OpenP2000's additions to LIVI are Copyright (C) 2026 Yoni
Gozman under the same licence. The patches in
`kernel-boot/k612/research/patches-proposed/` are changes to that fork and are
under these terms.

The fork builds LIVI's Android Auto crate `native/crates/livi-aa` into
`livi-helperd`. Its file `src/cert.rs` holds a head-unit certificate and the
matching private key as constants. The file is included unchanged from
upstream LIVI and carries upstream's header (Copyright 2025-2026 Lasse
Heitgres, GPL-3.0-or-later); OpenP2000 did not create or change the
certificate or the key.

## Roboto

The letters in the boot picture and the logo files
(`kernel-boot/k612/branding/`) are glyph outlines of Roboto (version
3.015; the font files say "Copyright 2011 The Roboto Project Authors
(https://github.com/googlefonts/roboto-classic)" and name
<https://openfontlicense.org> as their licence), licensed under the SIL Open
Font License, version 1.1 (<https://openfontlicense.org>). The outlines were
taken from the LIVI fork's `native/crates/livi-ui/ui/fonts/Roboto-300.ttf`,
`-400.ttf` and `-500.ttf`. No font file is in this repository or in the kernel
image; the user interface in `/opt/openp2000` carries the font files as part
of the LIVI fork, whose `CREDITS.md` states the same licence.

## Not in an image

Build tools run on the build machine only and are not redistributed: the
Debian build containers and their compilers, squashfs-tools, mtd-utils, QEMU,
perf. The Linux 3.4 headers that `kernel-boot/Dockerfile` downloads are used
to build `kboot`, the project's own GPL-2.0 loader module for the original
system.

## Licence texts

### hostapd

From `hostapd/README` in the Debian source package `wpa` 2.10-12+deb12u3.

```text
Copyright (c) 2002-2022, Jouni Malinen <j@w1.fi> and contributors
All Rights Reserved.

This program is licensed under the BSD license (the one with
advertisement clause removed).

If you are submitting changes to the project, please see CONTRIBUTIONS
file for more instructions.



License
-------

This software may be distributed, used, and modified under the terms of
BSD license:

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

3. Neither the name(s) of the above-listed copyright holder(s) nor the
   names of its contributors may be used to endorse or promote products
   derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```


### Dropbear

From `LICENSE` in the Dropbear 2026.94 source archive.

```text
Dropbear contains a number of components from different sources, hence there
are a few licenses and authors involved. All licenses are fairly 
non-restrictive.


The majority of code is written by Matt Johnston, under the license below.

Portions of the client-mode work are (c) 2004 Mihnea Stoenescu, under the
same license:

Copyright (c) 2002-2020 Matt Johnston
Portions copyright (c) 2004 Mihnea Stoenescu
All rights reserved.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=====

LibTomCrypt and LibTomMath are written by Tom St Denis and others, see
libtomcrypt/LICENSE and libtommath/LICENSE.

=====

sshpty.c is taken from OpenSSH 3.5p1, 
  Copyright (c) 1995 Tatu Ylonen <ylo@cs.hut.fi>, Espoo, Finland
                     All rights reserved
 "As far as I am concerned, the code I have written for this software
  can be used freely for any purpose.  Any derived versions of this
  software must be clearly marked as such, and if the derived work is
  incompatible with the protocol description in the RFC file, it must be
  called by a name other than "ssh" or "Secure Shell". "

=====

loginrec.c
loginrec.h
atomicio.h
atomicio.c
and strlcat() (included in util.c) are from OpenSSH 3.6.1p2, and are licensed
under the 2 point BSD license.

loginrec is written primarily by Andre Lucas, atomicio.c by Theo de Raadt.

strlcat() is (c) Todd C. Miller

=====

Import code in keyimport.c is modified from PuTTY's import.c, licensed as
follows:

PuTTY is copyright 1997-2003 Simon Tatham.

Portions copyright Robert de Bath, Joris van Rantwijk, Delian
Delchev, Andreas Schultz, Jeroen Massar, Wez Furlong, Nicolas Barry,
Justin Bradford, and CORE SDI S.A.

Permission is hereby granted, free of charge, to any person
obtaining a copy of this software and associated documentation files
(the "Software"), to deal in the Software without restriction,
including without limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of the Software,
and to permit persons to whom the Software is furnished to do so,
subject to the following conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT.  IN NO EVENT SHALL THE COPYRIGHT HOLDERS BE LIABLE
FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF
CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

=====

curve25519.c:

Modified TweetNaCl version 20140427, a self-contained public-domain C library.
https://tweetnacl.cr.yp.to/

Contributors (alphabetical order)
Daniel J. Bernstein, University of Illinois at Chicago and Technische
Universiteit Eindhoven
Bernard van Gastel, Radboud Universiteit Nijmegen
Wesley Janssen, Radboud Universiteit Nijmegen
Tanja Lange, Technische Universiteit Eindhoven
Peter Schwabe, Radboud Universiteit Nijmegen
Sjaak Smetsers, Radboud Universiteit Nijmegen

Acknowledgments
This work was supported by the U.S. National Science Foundation under grant
1018836. "Any opinions, findings, and conclusions or recommendations expressed
in this material are those of the author(s) and do not necessarily reflect the
views of the National Science Foundation."
This work was supported by the Netherlands Organisation for Scientific
Research (NWO) under grant 639.073.005 and Veni 2013 project 13114.
```


### musl

From `COPYRIGHT` in the musl 1.2.6 source archive.

```text
musl as a whole is licensed under the following standard MIT license:

----------------------------------------------------------------------
Copyright © 2005-2020 Rich Felker, et al.

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:

The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
----------------------------------------------------------------------

Authors/contributors include:

A. Wilcox
Ada Worcester
Alex Dowad
Alex Suykov
Alexander Monakov
Andre McCurdy
Andrew Kelley
Anthony G. Basile
Aric Belsito
Arvid Picciani
Bartosz Brachaczek
Benjamin Peterson
Bobby Bingham
Boris Brezillon
Brent Cook
Chris Spiegel
Clément Vasseur
Daniel Micay
Daniel Sabogal
Daurnimator
David Carlier
David Edelsohn
Denys Vlasenko
Dmitry Ivanov
Dmitry V. Levin
Drew DeVault
Emil Renner Berthing
Fangrui Song
Felix Fietkau
Felix Janda
Gianluca Anzolin
Hauke Mehrtens
He X
Hiltjo Posthuma
Isaac Dunham
Jaydeep Patil
Jens Gustedt
Jeremy Huntwork
Jo-Philipp Wich
Joakim Sindholt
John Spencer
Julien Ramseier
Justin Cormack
Kaarle Ritvanen
Khem Raj
Kylie McClain
Leah Neukirchen
Luca Barbato
Luka Perkov
Lynn Ochs
M Farkas-Dyck (Strake)
Mahesh Bodapati
Markus Wichmann
Masanori Ogino
Michael Clark
Michael Forney
Mikhail Kremnyov
Natanael Copa
Nicholas J. Kain
orc
Pascal Cuoq
Patrick Oppenlander
Petr Hosek
Petr Skocik
Pierre Carrier
Reini Urban
Rich Felker
Richard Pennington
Ryan Fairfax
Samuel Holland
Segev Finer
Shiz
sin
Solar Designer
Stefan Kristiansson
Stefan O'Rear
Szabolcs Nagy
Timo Teräs
Trutz Behn
Will Dietz
William Haddon
William Pitcock

Portions of this software are derived from third-party works licensed
under terms compatible with the above MIT license:

The TRE regular expression implementation (src/regex/reg* and
src/regex/tre*) is Copyright © 2001-2008 Ville Laurikari and licensed
under a 2-clause BSD license (license text in the source files). The
included version has been heavily modified by Rich Felker in 2012, in
the interests of size, simplicity, and namespace cleanliness.

Much of the math library code (src/math/* and src/complex/*) is
Copyright © 1993,2004 Sun Microsystems or
Copyright © 2003-2011 David Schultz or
Copyright © 2003-2009 Steven G. Kargl or
Copyright © 2003-2009 Bruce D. Evans or
Copyright © 2008 Stephen L. Moshier or
Copyright © 2017-2018 Arm Limited
and labelled as such in comments in the individual source files. All
have been licensed under extremely permissive terms.

The ARM memcpy code (src/string/arm/memcpy.S) is Copyright © 2008
The Android Open Source Project and is licensed under a two-clause BSD
license. It was taken from Bionic libc, used on Android.

The AArch64 memcpy and memset code (src/string/aarch64/*) are
Copyright © 1999-2019, Arm Limited.

The implementation of DES for crypt (src/crypt/crypt_des.c) is
Copyright © 1994 David Burren. It is licensed under a BSD license.

The implementation of blowfish crypt (src/crypt/crypt_blowfish.c) was
originally written by Solar Designer and placed into the public
domain. The code also comes with a fallback permissive license for use
in jurisdictions that may not recognize the public domain.

The smoothsort implementation (src/stdlib/qsort.c) is Copyright © 2011
Lynn Ochs and is licensed under an MIT-style license.

The x86_64 port was written by Nicholas J. Kain and is licensed under
the standard MIT terms.

The mips and microblaze ports were originally written by Richard
Pennington for use in the ellcc project. The original code was adapted
by Rich Felker for build system and code conventions during upstream
integration. It is licensed under the standard MIT terms.

The mips64 port was contributed by Imagination Technologies and is
licensed under the standard MIT terms.

The powerpc port was also originally written by Richard Pennington,
and later supplemented and integrated by John Spencer. It is licensed
under the standard MIT terms.

All other files which have no copyright comments are original works
produced specifically for use as part of this library, written either
by Rich Felker, the main author of the library, or by one or more
contibutors listed above. Details on authorship of individual files
can be found in the git version control history of the project. The
omission of copyright and license comments in each file is in the
interest of source tree size.

In addition, permission is hereby granted for all public header files
(include/* and arch/*/bits/*) and crt files intended to be linked into
applications (crt/*, ldso/dlstart.c, and arch/*/crt_arch.h) to omit
the copyright notice and permission notice otherwise required by the
license, and to use these files without any requirement of
attribution. These files include substantial contributions from:

Bobby Bingham
John Spencer
Nicholas J. Kain
Rich Felker
Richard Pennington
Stefan Kristiansson
Szabolcs Nagy

all of whom have explicitly granted such permission.

This file previously contained text expressing a belief that most of
the files covered by the above exception were sufficiently trivial not
to be subject to copyright, resulting in confusion over whether it
negated the permissions granted in the license. In the spirit of
permissive licensing, and of not having licensing issues being an
obstacle to adoption, that text has been removed.
```


### webrtc-audio-processing

From `COPYING` in the webrtc-audio-processing 2.1 source archive. The archive's
`webrtc/LICENSE` is the same text with the first line "Copyright (c) 2011, The
WebRTC project authors. All rights reserved."

```text
Copyright (c) 2011, Google Inc. All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

  * Redistributions of source code must retain the above copyright
    notice, this list of conditions and the following disclaimer.

  * Redistributions in binary form must reproduce the above copyright
    notice, this list of conditions and the following disclaimer in
    the documentation and/or other materials provided with the
    distribution.

  * Neither the name of Google nor the names of its contributors may
    be used to endorse or promote products derived from this software
    without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

#### Patent grant

From `webrtc/PATENTS` in the same archive.

```text
Additional IP Rights Grant (Patents)

"This implementation" means the copyrightable works distributed by
Google as part of the WebRTC code package.

Google hereby grants to you a perpetual, worldwide, non-exclusive,
no-charge, irrevocable (except as stated in this section) patent
license to make, have made, use, offer to sell, sell, import,
transfer, and otherwise run, modify and propagate the contents of this
implementation of the WebRTC code package, where such license applies
only to those patent claims, both currently owned by Google and
acquired in the future, licensable by Google that are necessarily
infringed by this implementation of the WebRTC code package. This
grant does not include claims that would be infringed only as a
consequence of further modification of this implementation. If you or
your agent or exclusive licensee institute or order or agree to the
institution of patent litigation against any entity (including a
cross-claim or counterclaim in a lawsuit) alleging that this
implementation of the WebRTC code package or any code incorporated
within this implementation of the WebRTC code package constitutes
direct or contributory patent infringement, or inducement of patent
infringement, then any patent rights granted to you under this License
for this implementation of the WebRTC code package shall terminate as
of the date such litigation is filed.
```

#### Abseil

Abseil 20240722.0 is Copyright The Abseil Authors and licensed under the
Apache License, version 2.0 (`LICENSE` in its archive; the text is
`/usr/share/common-licenses/Apache-2.0` in the image and
<https://www.apache.org/licenses/LICENSE-2.0>). The archive has no `NOTICE`
file. Abseil is linked statically into the plugin, unchanged except for the
Meson build files of the wrap patch.

#### Parts inside webrtc-audio-processing

The plugin's link map (`libspa-aec-p2000.map`, written by
`audio/aec3-spa/build-inside.sh`) shows which objects of the library the
linker kept. Four of them are not WebRTC's own work. Other third-party code in
the archive (`webrtc/modules/third_party/fft`, the MIPS and assembler variants
of `spl_sqrt_floor`) is not in the plugin.

PFFFT (`webrtc/third_party/pffft/src/pffft.c`), from
`webrtc/third_party/pffft/LICENSE`:

```text
Copyright (c) 2013  Julien Pommier ( pommier@modartt.com )

Based on original fortran 77 code from FFTPACKv4 from NETLIB,
authored by Dr Paul Swarztrauber of NCAR, in 1985.

As confirmed by the NCAR fftpack software curators, the following
FFTPACKv5 license applies to FFTPACKv4 sources. My changes are
released under the same terms.

FFTPACK license:

http://www.cisl.ucar.edu/css/software/fftpack5/ftpk.html

Copyright (c) 2004 the University Corporation for Atmospheric
Research ("UCAR"). All rights reserved. Developed by NCAR's
Computational and Information Systems Laboratory, UCAR,
www.cisl.ucar.edu.

Redistribution and use of the Software in source and binary forms,
with or without modification, is permitted provided that the
following conditions are met:

- Neither the names of NCAR's Computational and Information Systems
Laboratory, the University Corporation for Atmospheric Research,
nor the names of its sponsors or contributors may be used to
endorse or promote products derived from this Software without
specific prior written permission.

- Redistributions of source code must retain the above copyright
notices, this list of conditions, and the disclaimer below.

- Redistributions in binary form must reproduce the above copyright
notice, this list of conditions, and the disclaimer below in the
documentation and/or other materials provided with the
distribution.

THIS SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING, BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE CONTRIBUTORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, INDIRECT, INCIDENTAL, SPECIAL,
EXEMPLARY, OR CONSEQUENTIAL DAMAGES OR OTHER LIABILITY, WHETHER IN AN
ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS WITH THE
SOFTWARE.
```

Ooura FFT (`webrtc/common_audio/third_party/ooura/fft_size_128/ooura_fft.cc`
and `fft_size_256/fft4g.cc`, changed by the WebRTC authors), from
`webrtc/common_audio/third_party/ooura/LICENSE`:

```text
/*
 * http://www.kurims.kyoto-u.ac.jp/~ooura/fft.html
 * Copyright Takuya OOURA, 1996-2001
 *
 * You may use, copy, modify and distribute this code for any purpose (include
 * commercial use) and without fee. Please refer to this package when you modify
 * this code.
 */
```

RNNoise network weights (`webrtc/third_party/rnnoise/src/rnn_vad_weights.cc`),
from `webrtc/third_party/rnnoise/COPYING`:

```text
Copyright (c) 2017, Mozilla
Copyright (c) 2007-2017, Jean-Marc Valin
Copyright (c) 2005-2017, Xiph.Org Foundation
Copyright (c) 2003-2004, Mark Borgerding

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

- Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.

- Redistributions in binary form must reproduce the above copyright
notice, this list of conditions and the following disclaimer in the
documentation and/or other materials provided with the distribution.

- Neither the name of the Xiph.Org Foundation nor the names of its
contributors may be used to endorse or promote products derived from
this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL THE FOUNDATION
OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

`spl_sqrt_floor` (`webrtc/common_audio/third_party/spl_sqrt_floor/spl_sqrt_floor.c`),
from the `LICENSE` beside it:

```text
/*
 * Written by Wilco Dijkstra, 1996. The following email exchange establishes the
 * license.
 *
 * From: Wilco Dijkstra <Wilco.Dijkstra@ntlworld.com>
 * Date: Fri, Jun 24, 2011 at 3:20 AM
 * Subject: Re: sqrt routine
 * To: Kevin Ma <kma@google.com>
 * Hi Kevin,
 * Thanks for asking. Those routines are public domain (originally posted to
 * comp.sys.arm a long time ago), so you can use them freely for any purpose.
 * Cheers,
 * Wilco
 *
 * ----- Original Message -----
 * From: "Kevin Ma" <kma@google.com>
 * To: <Wilco.Dijkstra@ntlworld.com>
 * Sent: Thursday, June 23, 2011 11:44 PM
 * Subject: Fwd: sqrt routine
 * Hi Wilco,
 * I saw your sqrt routine from several web sites, including
 * http://www.finesse.demon.co.uk/steven/sqrt.html.
 * Just wonder if there's any copyright information with your Successive
 * approximation routines, or if I can freely use it for any purpose.
 * Thanks.
 * Kevin
 */
```


### Monocypher

From [`kernel-boot/k612/ota/monocypher/LICENCE.md`](kernel-boot/k612/ota/monocypher/LICENCE.md).

```text
Monocypher as a whole is dual-licensed.  Choose whichever licence you
want from the two licences listed below.

The first licence is a regular 2-clause BSD licence.  The second licence
is the CC-0 from Creative Commons. It is intended to release Monocypher
to the public domain.  The BSD licence serves as a fallback option.

See the individual files for specific information about who contributed
to what file during which years.  See below for special notes.

Licence 1 (2-clause BSD)
------------------------

Copyright (c) 2017-2023, Loup Vaillant
Copyright (c) 2017-2019, Michael Savage
Copyright (c) 2017-2023, Fabio Scotoni
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the
   distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.


Licence 2 (CC-0)
----------------

> CREATIVE COMMONS CORPORATION IS NOT A LAW FIRM AND DOES NOT PROVIDE
> LEGAL SERVICES. DISTRIBUTION OF THIS DOCUMENT DOES NOT CREATE AN
> ATTORNEY-CLIENT RELATIONSHIP. CREATIVE COMMONS PROVIDES THIS
> INFORMATION ON AN "AS-IS" BASIS. CREATIVE COMMONS MAKES NO WARRANTIES
> REGARDING THE USE OF THIS DOCUMENT OR THE INFORMATION OR WORKS
> PROVIDED HEREUNDER, AND DISCLAIMS LIABILITY FOR DAMAGES RESULTING FROM
> THE USE OF THIS DOCUMENT OR THE INFORMATION OR WORKS PROVIDED
> HEREUNDER.

### Statement of Purpose

The laws of most jurisdictions throughout the world automatically confer
exclusive Copyright and Related Rights (defined below) upon the creator
and subsequent owner(s) (each and all, an "owner") of an original work
of authorship and/or a database (each, a "Work").

Certain owners wish to permanently relinquish those rights to a Work for
the purpose of contributing to a commons of creative, cultural and
scientific works ("Commons") that the public can reliably and without
fear of later claims of infringement build upon, modify, incorporate in
other works, reuse and redistribute as freely as possible in any form
whatsoever and for any purposes, including without limitation commercial
purposes. These owners may contribute to the Commons to promote the
ideal of a free culture and the further production of creative, cultural
and scientific works, or to gain reputation or greater distribution for
their Work in part through the use and efforts of others.

For these and/or other purposes and motivations, and without any
expectation of additional consideration or compensation, the person
associating CC0 with a Work (the "Affirmer"), to the extent that he or
she is an owner of Copyright and Related Rights in the Work, voluntarily
elects to apply CC0 to the Work and publicly distribute the Work under
its terms, with knowledge of his or her Copyright and Related Rights in
the Work and the meaning and intended legal effect of CC0 on those
rights.

1. **Copyright and Related Rights.** A Work made available under CC0 may
   be protected by copyright and related or neighboring rights
   ("Copyright and Related Rights"). Copyright and Related Rights
   include, but are not limited to, the following:

   - the right to reproduce, adapt, distribute, perform, display,
     communicate, and translate a Work;
   - moral rights retained by the original author(s) and/or
     performer(s); publicity and privacy rights pertaining to a person's
     image or likeness depicted in a Work;
   - rights protecting against unfair competition in regards to a Work,
     subject to the limitations in paragraph 4(a), below;
   - rights protecting the extraction, dissemination, use and reuse of
     data in a Work;
   - database rights (such as those arising under Directive 96/9/EC of
     the European Parliament and of the Council of 11 March 1996 on the
     legal protection of databases, and under any national
     implementation thereof, including any amended or successor version
     of such directive); and
   - other similar, equivalent or corresponding rights throughout the
     world based on applicable law or treaty, and any national
     implementations thereof.

2. **Waiver.** To the greatest extent permitted by, but not in
   contravention of, applicable law, Affirmer hereby overtly, fully,
   permanently, irrevocably and unconditionally waives, abandons, and
   surrenders all of Affirmer's Copyright and Related Rights and
   associated claims and causes of action, whether now known or unknown
   (including existing as well as future claims and causes of action),
   in the Work (i) in all territories worldwide, (ii) for the maximum
   duration provided by applicable law or treaty (including future time
   extensions), (iii) in any current or future medium and for any number
   of copies, and (iv) for any purpose whatsoever, including without
   limitation commercial, advertising or promotional purposes (the
   "Waiver"). Affirmer makes the Waiver for the benefit of each member
   of the public at large and to the detriment of Affirmer's heirs and
   successors, fully intending that such Waiver shall not be subject to
   revocation, rescission, cancellation, termination, or any other legal
   or equitable action to disrupt the quiet enjoyment of the Work by the
   public as contemplated by Affirmer's express Statement of Purpose.

3. **Public License Fallback.** Should any part of the Waiver for any
   reason be judged legally invalid or ineffective under applicable law,
   then the Waiver shall be preserved to the maximum extent permitted
   taking into account Affirmer's express Statement of Purpose. In
   addition, to the extent the Waiver is so judged Affirmer hereby
   grants to each affected person a royalty-free, non transferable, non
   sublicensable, non exclusive, irrevocable and unconditional license
   to exercise Affirmer's Copyright and Related Rights in the Work (i)
   in all territories worldwide, (ii) for the maximum duration provided
   by applicable law or treaty (including future time extensions), (iii)
   in any current or future medium and for any number of copies, and
   (iv) for any purpose whatsoever, including without limitation
   commercial, advertising or promotional purposes (the "License"). The
   License shall be deemed effective as of the date CC0 was applied by
   Affirmer to the Work. Should any part of the License for any reason
   be judged legally invalid or ineffective under applicable law, such
   partial invalidity or ineffectiveness shall not invalidate the
   remainder of the License, and in such case Affirmer hereby affirms
   that he or she will not (i) exercise any of his or her remaining
   Copyright and Related Rights in the Work or (ii) assert any
   associated claims and causes of action with respect to the Work, in
   either case contrary to Affirmer's express Statement of Purpose.

4. **Limitations and Disclaimers.**

   - No trademark or patent rights held by Affirmer are waived,
     abandoned, surrendered, licensed or otherwise affected by this
     document.
   - Affirmer offers the Work as-is and makes no representations or
     warranties of any kind concerning the Work, express, implied,
     statutory or otherwise, including without limitation warranties of
     title, merchantability, fitness for a particular purpose, non
     infringement, or the absence of latent or other defects, accuracy,
     or the present or absence of errors, whether or not discoverable,
     all to the greatest extent permissible under applicable law.
   - Affirmer disclaims responsibility for clearing rights of other
     persons that may apply to the Work or any use thereof, including
     without limitation any person's Copyright and Related Rights in the
     Work. Further, Affirmer disclaims responsibility for obtaining any
     necessary consents, permissions or other rights required for any
     use of the Work.
   - Affirmer understands and acknowledges that Creative Commons is not
     a party to this document and has no duty or obligation with respect
     to this CC0 or use of the Work.
```

## Research references

These public repositories informed the work. Thank you to their authors.

- <https://github.com/Wh1terat/linux-arkmicro>: ArkMicro's SDK for the ARK1668
  (Linux 4.19.192, U-Boot, Buildroot), as published by Wh1terat. It is where
  the chip maker's GPL kernel code that OpenP2000 ports comes from, and I read
  it as a reference for the NAND driver and the U-Boot updater.
- <https://github.com/yogihybo/linux-arkmicro>: yogihybo's P305 project's copy
  of the same SDK, with the same ArkMicro history and that project's own
  changes. The 4.19 stage builds from it and the 6.12 ports read their
  originals from it, at a pinned commit. See
  [kernel-boot/PROVENANCE.md](kernel-boot/PROVENANCE.md).
- <https://github.com/yogihybo/Limcet-P305-Box-Android-Auto-Carplay>: research
  notes from the same project (an independent open source project for the Limcet P305 unit, not affiliated with Limcet) on a P305 unit with the same SoC and boot chain. Read for
  understanding; no code is taken from it.
