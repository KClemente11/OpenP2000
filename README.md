# OpenP2000

**An open source alternative operating system for P2000 MMI head units.**

P2000 units are aftermarket CarPlay and Android Auto boxes that plug into a
car's original screen and controls, built around the ARK1668 SoC. OpenP2000
replaces the unit's Linux system with a Linux 6.12 kernel, a small
Debian-based root file system and a new user interface with wireless CarPlay.
It contains none of the head unit vendor's software, though it still boots
through the unit's original boot loaders, installs through the original
updater, talks to the original MCU firmware, and some of its kernel drivers
are ports of the chip maker's GPL source ([details](docs/WHY.md#what-i-did)).

This is my project. It is experimental, and so far it has run on one unit in
one car: my right-hand-drive BMW with CIC.

Most of the kernel work is about the ARK1668 chip, not my car, and should be
reusable on other ARK1668 head units. [docs/PORTING.md](docs/PORTING.md) says
what carries over, what is specific to the P2000, and how to start safely.

| Home | CarPlay | Media |
| --- | --- | --- |
| <img src="kernel-boot/k612/research/screens-openp2000/8-amber/home.png" width="270" alt="Amber home screen: CarPlay, Media and Settings in a vertical menu, the phone's state and a mountain landscape on the right"> | <img src="kernel-boot/k612/research/screens-openp2000/8-amber/projection-disconnected.png" width="270" alt="CarPlay page waiting for an iPhone, with a glowing phone over the landscape"> | <img src="kernel-boot/k612/research/screens-openp2000/8-amber/artwork-media.png" width="270" alt="Media player with album art, title, artist and controls"> |

| Settings | Equalizer | Reverse view |
| --- | --- | --- |
| <img src="kernel-boot/k612/research/screens-openp2000/8-amber/settings.png" width="270" alt="Settings menu with a preview picture on the right"> | <img src="kernel-boot/k612/research/screens-openp2000/8-amber/dsp-eq-touch.png" width="270" alt="16-band graphic equalizer, 600 Hz band selected"> | <img src="kernel-boot/k612/research/screens-openp2000/8-amber/reverse-right-20-front-rear.png" width="270" alt="Reverse view turning right, with guide lines and front and rear parking sensors"> |

| Web interface: overview | Web interface: equalizer |
| --- | --- |
| <img src="docs/images/web-overview.png" width="250" alt="Web interface overview page on a phone: kernel, root, memory"> | <img src="docs/images/web-equalizer.png" width="250" alt="Web interface equalizer page on a phone, with the curve and band table"> |

The screen shots show the Amber interface of release 0.4.0-alpha. They come
from the UI simulator at the unit's 1280x480, and the web shots from the web
interface running against a mock unit on my Mac, not from the car. The album
art is a test image. More in [docs/SCREENSHOTS.md](docs/SCREENSHOTS.md).

> [!WARNING]
> **UNOFFICIAL EXPERIMENTAL SOFTWARE. INSTALL AND USE AT YOUR OWN RISK.**
>
> - Installing OpenP2000 rewrites the kernel and root file system partitions
>   of the unit's flash. It can erase settings and pairings, stop functions
>   the unit had, or leave the unit unable to start. Going back needs the
>   vendor's own update package, which I cannot give you. Mr12Volt publishes
>   P2000 packages per car brand on its
>   [iPhone 17 CarPlay fix page](https://www.mr12volt.com/pages/iphone-17-series-carplay-disconnection-fix)
>   (P2000 only, never a P3000; not tried as a way back from OpenP2000).
> - It has run on one unit in one car. Nobody has tested it on yours.
> - It comes as is, with no warranty and no promise of support. As far as the
>   law allows, I accept no liability for damage or loss from installing or
>   using it. The full terms are in [LICENSE](LICENSE), sections 15 to 17.
>   Rights the law gives you that cannot be excluded are not affected.
> - In the car, you are responsible: for driving safely, and for the road,
>   radio and other rules where you live.
>
> Read [docs/SAFETY.md](docs/SAFETY.md) before you install. The notices are
> collected in [docs/LEGAL.md](docs/LEGAL.md).

## Install

Releases are on the [Releases page](https://github.com/gozmanyoni/OpenP2000/releases).
All of them are alpha. Follow [docs/INSTALL.md](docs/INSTALL.md): BMW CIC
only, and keep the original vendor update package before you start.

> [!CAUTION]
> **P2000 only. Never install OpenP2000 on a P3000 (green case).** It is
> different hardware and would very likely be left unable to start. Tested on
> the grey P2000 only; the older blue P2000 is untested. See
> [Which unit you have](docs/COMPATIBILITY.md#which-unit-you-have).

## Independent project

OpenP2000 is my own project. It is not affiliated with, sponsored by or
endorsed by BMW, Apple, Google, the maker or any seller of the unit,
ArkMicro, or the LIVI project. None of them supports it, so do not ask them
for help with a unit that runs it. I use their names only to say what the
software runs on and works with. "P2000" is the vendor's model name for the
hardware; "OpenP2000" means an open system for that hardware, not a product
of its maker.

BMW and iDrive are trademarks of BMW AG. Apple, CarPlay, iPhone and Siri are
trademarks of Apple Inc., registered in the U.S. and other countries and
regions. Android Auto is a trademark of Google LLC. Other names belong to
their owners. OpenP2000 works with CarPlay; it is not certified by Apple, and
no certification is implied.

The project is free and non-commercial. More in
[docs/LEGAL.md](docs/LEGAL.md).

## Why

The hardware is capable, but the original software is old and closed: a
Linux 3.4 kernel that gets no security fixes, a closed Qt 4.7 interface,
CarPlay video at 30 fps, call audio I found poor, a 2.4 GHz access point
(on 5 GHz the vendor driver kept dropping my phone), and no way to log in,
read logs or fix anything. I wanted a current kernel, an open system I can
read, build and change, and better features.
[docs/WHY.md](docs/WHY.md) has the full comparison with the original
firmware and what I did to get here.

## What works

Status labels: **confirmed on the car** means it ran on my unit in my car;
**built** means it is in the current build ("r4") and passes its offline
tests but I have not yet seen it work on the unit; **offline** means it has
never run on a unit.

| | Status |
| --- | --- |
| Linux 6.12 and the OpenP2000 root installed in NAND, booting without a stick | Confirmed on the car |
| Wireless CarPlay with hardware H.264 decoding, music, Siri, calls | Confirmed on the car |
| Wired CarPlay (iPhone in the USB port), music and Siri | Confirmed on the car |
| iDrive knob, keys and steering wheel buttons | Confirmed on the car |
| Call echo cancellation (WebRTC, 2024) | Confirmed on the car |
| Reverse view with steering guide lines and parking sensors | Confirmed on the car (live camera picture not confirmed) |
| 16-band graphic equalizer, on the screen and in the web interface | Confirmed on the car |
| Settings and phone pairing kept across power-offs | Confirmed on the car |
| SSH, off by default, switched on from the screen | Confirmed on the car |
| Web interface at `http://openp2000.local` (plain http) | Confirmed on the car |
| 5 GHz Wi-Fi access point on the mainline `rtw88` driver | Confirmed on the car (20 MHz; 80 MHz not yet) |
| UI and CarPlay on upstream LIVI 10.7.0 | Confirmed on the car |
| Per-unit Wi-Fi passphrase | Built |
| U-Boot boot logo, signed over-the-air updates | Offline |
| Android Auto, touch input | Not working |

Start-up is about the same as the original firmware: 29.7 s to the first
CarPlay picture in one measurement, against about 30 s for the original. Every feature, with notes, is in
[docs/STATUS.md](docs/STATUS.md), together with the known gaps and risks.

**Compatibility: BMW CIC only.** The vendor sells the same unit for BMW
CCC/NBT, Audi MMI, Mercedes-Benz NTG, Porsche PCM, Jaguar and Land Rover;
none of those has been tried. See [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).

## Documentation

| Page | What it covers |
| --- | --- |
| [docs/WHY.md](docs/WHY.md) | Why I started, the comparison with the original firmware, what I did. |
| [docs/STATUS.md](docs/STATUS.md) | Every feature and its status, known gaps and risks. |
| [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) | Car platforms and what is known about each. |
| [docs/SAFETY.md](docs/SAFETY.md) | What is written to the unit and what never is, flashing, driving, radio, security and privacy. Read before installing. |
| [docs/LEGAL.md](docs/LEGAL.md) | The notices in one place: no warranty, your responsibility, names and trademarks, how the original system was studied. |
| [docs/INSTALL.md](docs/INSTALL.md) | Installing a release from a USB stick, first start, updating. |
| [docs/BUILDING.md](docs/BUILDING.md) | Building, installing, tests, repository layout. |
| [docs/RECOVERY.md](docs/RECOVERY.md) | What to do when the unit does not start; going back to the original system. |
| [docs/HARDWARE.md](docs/HARDWARE.md) | What is inside the unit. |
| [docs/PORTING.md](docs/PORTING.md) | Reusing the kernel work on other ARK1668 units. |
| [docs/ROADMAP.md](docs/ROADMAP.md) | What comes next. |
| [docs/TESTERS.md](docs/TESTERS.md) | Testing on your own unit and writing a useful report. |
| [docs/SCREENSHOTS.md](docs/SCREENSHOTS.md) | All screens of the UI and the web interface. |
| [docs/README.md](docs/README.md) | Index of everything else: kernel port history, SSH, research on the original firmware. |

## Testers and contributions

OpenP2000 is one unit's worth of evidence. I am looking for testers,
especially owners of units for other car platforms or with touchscreens, and
anyone with a spare unit for the bench. Read [docs/TESTERS.md](docs/TESTERS.md)
first: testing means flashing experimental software onto your own unit.
Issues, patches and reports are welcome; [CONTRIBUTING.md](CONTRIBUTING.md)
has the few rules that matter.

## Licence

OpenP2000 is free software under the GPL: GPL-3.0-or-later for my own
programs and documentation, GPL-2.0 for everything that is part of the Linux
kernel. The ArkMicro kernel drivers I ported keep their original GPL notices.
Details in [LICENSING.md](LICENSING.md), the parts of an image and their
licences in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md), where to get the
corresponding source in [SOURCE.md](SOURCE.md), and the origin of every kernel
file in [kernel-boot/PROVENANCE.md](kernel-boot/PROVENANCE.md).

## Credits

- **Based on LIVI by Lasse Heitgres (https://github.com/f-io/LIVI).** The
  OpenP2000 user interface, with LIVI's CarPlay and Android Auto stacks, is
  a fork of LIVI, used under GPL-3.0-or-later with LIVI's attribution term. The About screen on the unit carries the same
  line and LIVI's copyright notice.
- **ArkMicro's Linux 4.19 SDK for the ARK1668**, as published by Wh1terat in
  [`Wh1terat/linux-arkmicro`](https://github.com/Wh1terat/linux-arkmicro).
  It is the source of the chip maker's GPL drivers (display, NAND, USB,
  sound, timer, GPIO, Hantro decoder access) that I ported to Linux 6.12.
- **yogihybo's P305 project** (an independent open source project for the Limcet P305 unit, not affiliated with Limcet, like mine for the P2000): the copy of that SDK at
  [`yogihybo/linux-arkmicro`](https://github.com/yogihybo/linux-arkmicro),
  which carries the same ArkMicro history plus that project's own
  changes and is the tree my build reads at a pinned commit, and the
  [P305 research notes](https://github.com/yogihybo/Limcet-P305-Box-Android-Auto-Carplay)
  on a sister unit with the same SoC and boot chain, which helped me
  understand the boot loaders, the NAND layout and the video decoder.
- The Linux kernel and its mainline drivers (`hantro`, `rtw88`, `musb`,
  `btrtl` and others), Debian, BusyBox, PipeWire, GStreamer, BlueZ, WebRTC
  audio processing, Dropbear and [Monocypher](kernel-boot/k612/ota/monocypher/README.md).
