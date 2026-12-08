# OpenP2000

**An open source alternative operating system for P2000 MMI head units.**

P2000 units are aftermarket CarPlay and Android Auto boxes that plug into a
car's original screen and controls. They are built around the ARK1668 SoC.
OpenP2000 replaces the unit's Linux system with a Linux 6.12 kernel, a small
Debian-based root file system and a new user interface with wireless CarPlay.
It contains no vendor software. It is experimental, and so far it has run on
one unit in one car: a right-hand-drive BMW with CIC.

| Home | Settings | Reverse view |
| --- | --- | --- |
| <img src="kernel-boot/k612/research/screens-openp2000/4-no-maker-marks/home.png" width="270" alt="OpenP2000 home screen with CarPlay, Media and Settings tiles"> | <img src="kernel-boot/k612/research/screens-openp2000/4-no-maker-marks/settings.png" width="270" alt="OpenP2000 settings menu"> | <img src="kernel-boot/k612/research/screens-openp2000/4-no-maker-marks/reverse-straight.png" width="270" alt="Reverse view with guide lines and parking sensor display"> |

The screenshots are from the UI simulator, not from a car.

> [!WARNING]
> **UNOFFICIAL EXPERIMENTAL SOFTWARE. INSTALL AND USE AT YOUR OWN RISK.**
>
> Installing OpenP2000 rewrites the kernel and root file system partitions of
> the unit's flash. It can erase settings and pairings, interrupt the unit's
> functions or leave the unit unusable. The software is provided as is,
> without warranty of any kind, to the fullest extent permitted by applicable
> law. See [LICENSE](LICENSE) for the full terms.

## Independent project

OpenP2000 has no affiliation with, sponsorship from or endorsement by BMW,
Apple, the maker or seller of the unit, or the LIVI project. Third-party names
identify products and compatibility only. "P2000" in the name identifies the
hardware the system runs on. Apple CarPlay is a trademark of Apple Inc.
OpenP2000 works with CarPlay; it is not certified by Apple, and no
certification is implied.

## Contents

- [Why](#why)
- [What we did](#what-we-did)
- [Benefits](#benefits)
- [Features and status](#features-and-status)
- [Compatibility](#compatibility)
- [Known gaps and risks](#known-gaps-and-risks)
- [Safety](#safety)
- [Roadmap](#roadmap)
- [Testers and contributions](#testers-and-contributions)
- [Hardware](#hardware)
- [Building and installing](#building-and-installing)
- [Repository layout](#repository-layout)
- [Documentation](#documentation)
- [Licence](#licence) and [credits](#credits)

## Why

The unit's hardware is capable. Its original software is old, closed and was
not impressive in daily use:

- **Old kernel.** The original system reports Linux 3.4.0, a kernel line
  that kernel.org no longer maintains. It gets no security fixes.
- **Old application stack.** The user interface is a closed-source
  application on Qt 4.7.4 for embedded Linux.
- **Old firmware.** The system update we examined is dated 2022-11-21. The
  vendor's later-dated packages for other vehicle groups that we compared
  differ from it in one configuration file only.
- **Dated call audio.** Calls go through a legacy WebRTC echo canceller with
  the older noise suppression and gain control. The owner of the tested car
  found the call quality and noise cancellation poor.
- **CarPlay at 30 frames per second.** The original image configures CarPlay
  video at 30 fps.
- **2.4 GHz Wi-Fi.** The original system ran its access point on 2.4 GHz.
  When the owner of the tested car moved it to 5 GHz, the vendor's driver was
  unstable: the phone kept dropping and reconnecting.
- **No remote access.** There is no supported way to log in to the unit, look
  at logs or update a single component.
- **No source.** An owner cannot fix a bug, add a feature or check what the
  software does.

OpenP2000 is an attempt to modernise these units: a current kernel that can
take security updates, proper features, and a system that owners can read,
build and change.

### Compared with the original firmware

| Area | Original firmware | OpenP2000 today | Why it matters |
| --- | --- | --- | --- |
| Kernel | Linux 3.4.0, unmaintained | Linux 6.12, a maintained long-term kernel | Security fixes and current drivers. |
| Security updates | None the owner can apply | Kernel and Debian packages can be rebuilt and updated | Known holes can be closed. |
| Source | Closed | Open, GPL | Bugs can be fixed and features added by anyone. |
| User interface | Closed Qt 4.7.4 application | Open UI based on LIVI | The interface can be changed and improved. |
| Call audio | Legacy WebRTC echo canceller and noise suppression | WebRTC audio processing from 2024 (M131), with selectable profiles | Better echo and noise handling. One profile is confirmed on a test call; the settings page is not yet confirmed. |
| CarPlay video | Configured for 30 fps | Asks the phone for up to 60 fps, hardware decoded | Smoother picture. The owner reported smoother video; the phone decides the actual rate. |
| Equalizer | Has an equalizer | 16-band graphic equalizer through the same DSP | The feature is kept, in open code that can be extended. |
| Remote access | None | SSH, off by default and switched on from the screen; a web interface (not yet confirmed on the car) | The owner can inspect, maintain and update the unit. Nothing listens unless the owner turns it on. |
| Wi-Fi | 2.4 GHz by default. On 5 GHz with the vendor driver, the owner's phone kept dropping and reconnecting | 5 GHz on the mainline `rtw88` driver, 802.11n at 20 MHz; the owner has not seen the drops | A stable 5 GHz link for wireless CarPlay. An 80 MHz 802.11ac channel is on the roadmap. |
| Start-up to CarPlay picture | About 21 s | 29.7 s in one measurement | Slower today. Faster start-up is on the roadmap. |

## What we did

- Studied the boot chain, the NAND layout and the serial protocol of the
  vehicle MCU, for interoperability. The findings are written up as
  descriptions in [docs/vendor-system/](docs/vendor-system/README.md).
- Brought up Linux 4.19 on the unit from the chip maker's public GPL tree,
  as a first stage ([docs/KERNEL_419.md](docs/KERNEL_419.md)).
- Moved to Linux 6.12 from kernel.org, with our own and ported drivers:
  display, NAND, USB, sound, the hardware video decoder, Wi-Fi and Bluetooth
  ([docs/KERNEL_612.md](docs/KERNEL_612.md),
  [kernel-boot/PROVENANCE.md](kernel-boot/PROVENANCE.md)).
- Built a small Debian-based root file system that lives in the unit's NAND,
  with a small guarded state partition for settings and the phone pairing.
- Built the user interface and the CarPlay stack as a fork of
  [LIVI](https://github.com/f-io/LIVI), adapted to the unit's screen, knob
  and single CPU core.
- Made an installer that goes through the unit's own U-Boot updater, from a
  USB stick. The boot loaders are never written.
- Removed all vendor software from the image and from this repository.

**What that means exactly.** OpenP2000 contains no vendor software. It runs
on the unit's original boot loaders (Nboot, Stepldr, U-Boot), installs through
the unit's own U-Boot updater, and talks to the original MCU firmware. It uses
the unit's own Apple authentication chip for CarPlay. Some of the kernel
drivers for the SoC are ports of the chip maker's GPL kernel source (Arkmicro
and Hantro, through the public Limcet 4.19 tree).

## Benefits

What an owner gets, with the honest status of each. The table in the next
section has the details.

- **A current kernel.** Linux 6.12 with mainline drivers for Wi-Fi, USB,
  Bluetooth and the video decoder, instead of Linux 3.4.
- **Open source and fixable.** Everything in the image can be read, rebuilt
  and changed. See [LICENSING.md](LICENSING.md) and [SOURCE.md](SOURCE.md).
- **Wireless CarPlay** with hardware H.264 decoding, music, Siri and calls,
  driven by the car's own knob and steering wheel buttons. Confirmed on the
  car.
- **5 GHz Wi-Fi access point.** The unit's Realtek RTL8821CU runs with the
  mainline `rtw88` driver as an access point on 5 GHz, channel 36, WPA2.
  OpenP2000 runs it as 802.11n at 20 MHz today. An 80 MHz 802.11ac channel
  was measured on this unit with our earlier, discontinued builds of the
  vendor's system; bringing it to OpenP2000 is on the [roadmap](#roadmap).
- **Call echo cancellation** that the far end confirmed on a test call.
- **Settings and pairing kept** across power-offs. CarPlay reconnects after
  a cold start without pairing again.
- **Reverse view** with guide lines that follow the steering wheel, and
  parking sensors.
- **A graphic equalizer** with 16 bands, for units with the DSP option.
  Built, not yet confirmed on the car.
- **SSH for owners,** off by default, switched on and off on the unit's
  screen, with a password made on the unit. Built, not yet confirmed on the
  car.
- **A web interface** on the unit's own Wi-Fi, at `http://openp2000.local`
  (plain http, not https). Built; in the first test on the car the server
  did not start. The cause is fixed in the source, not yet on the car.
- **A per-unit Wi-Fi passphrase.** The images carry none. Built, not yet
  confirmed on the car.

Start-up time is not a benefit yet: OpenP2000 is slower to the first CarPlay
picture than the original firmware. See
[Known gaps and risks](#known-gaps-and-risks).

## Features and status

Everything here was developed and tested on **one unit**:

- a Box-P2000 (sold under the Mr12volt brand as Box-P260/P2000),
- in a right-hand-drive BMW with the CIC head unit and an iDrive knob (no
  touchscreen),
- with the unit's original MCU firmware, which reports a BMW CIC version.

Nothing here claims that it works on another unit, hardware revision, head
unit or car. There are no ready-made images to download; you build the system
yourself.

The status labels:

| Label | Meaning |
| --- | --- |
| **Confirmed on the car** | Ran on the tested unit in the car, and the owner or the unit's log reported the result. |
| **Built, not yet confirmed on the car** | Part of a build, passes its offline tests, but not yet seen working on the unit. The latest build ("r2") has booted on the car; these parts are in it. |
| **Offline/simulator only** | Never on the unit. |
| **Not working** | Does not work, or is switched off and was never tried. |

| Feature | Status | Notes |
| --- | --- | --- |
| Linux 6.12 kernel and OpenP2000 root installed in the unit's NAND | Confirmed on the car | Boots without a USB stick since 2026-12-06. The original boot loaders, U-Boot environment and user data partition are not written. |
| Wireless CarPlay | Confirmed on the car | H.264 video decoded by the SoC's hardware decoder (mainline `hantro` driver with an ARK1668 variant) and shown on the 1280x480 panel without a copy. |
| Cold start to the first CarPlay picture | Confirmed on the car | 29.7 s, measured once on 2026-12-08 as kernel time; U-Boot's own time is not included. The original firmware took about 21 s on the same scale. |
| iDrive knob and keys | Confirmed on the car | Turn, tilt, push, Back and the steering wheel buttons drive the UI and CarPlay. The knob reaches CarPlay's on-screen buttons. |
| Music, Siri and phone calls | Confirmed on the car | Through the car's audio and microphone. Calls and Siri keep the single CPU core close to full load. |
| Call echo cancellation | Confirmed on the car | The `aecm` profile of [audio/aec3-spa](audio/aec3-spa/README.md): on a test call the far end heard no echo. |
| Reverse view | Confirmed on the car | Appears in reverse gear, guide lines follow the steering wheel, parking sensors are drawn. The car's camera gave no signal on the tested car (it may be broken), so the live camera picture is not confirmed. |
| Car settings kept across power-offs | Confirmed on the car | Saved in a small guarded state partition in NAND, together with the phone pairing: CarPlay reconnects after a cold start without pairing again. |
| Night mode | Confirmed on the car | The UI follows the car's headlights. |
| Kernel boot splash | Confirmed on the car | OpenP2000's own picture instead of kernel text. |
| Recovery of the original kernel from a USB stick | Confirmed on the car | Run once on the unit. |
| Graphic equalizer | Confirmed on the car | 16 bands, sent to the original MCU, which drives the unit's audio DSP. Depends on the DSP option being fitted. |
| SSH access page | Built, not yet confirmed on the car | Off by default. Switch on or off and generate a password on the unit's screen. See [docs/SSH.md](docs/SSH.md). |
| Web interface | Built, not yet confirmed on the car | A switch in Settings starts a small web server on the unit's own Wi-Fi, with a pairing code. **In the first test on the car the server did not start** (its start script called `nice`, which the unit's BusyBox does not have); fixed in the source with a test that runs the start under that BusyBox, not yet confirmed on the car. The address is `http://openp2000.local` or `http://192.168.43.1`: plain http only, `https://` does not connect. |
| Call quality settings page | Built, not yet confirmed on the car | Chooses the echo cancellation profile. |
| Per-unit Wi-Fi passphrase | Built, not yet confirmed on the car | Each unit makes its own access point passphrase at first start. The images carry none. |
| Boot logo shown by U-Boot | Offline/simulator only | The tool and the picture exist. The logo partition (mtd8) has not been flashed; the unit still shows the original logo first. |
| Over-the-air updates | Offline/simulator only | A signed add-on package format (Ed25519, Monocypher) with an update tool, tested in QEMU with simulated NAND including power cuts. No signing key is deployed and nothing has run on the unit. |
| Restoring the complete original system (kernel and root) from a stick | Offline/simulator only | The stick mode exists. It has never been run on the unit. |
| Android Auto | Not working | LIVI supports it, but it is switched off in the P2000 build and no session has been tried. |
| Wired CarPlay | Not working | Only wireless CarPlay works. |
| Touch input | Not working | Untested: the tested car has no touchscreen. Touch stays a configuration option. |

## Compatibility

**BMW CIC only at the moment.** The vendor sells the same P2000 family for
several car platforms. The table lists every platform for which the vendor
publishes an MCU firmware package, with what OpenP2000 knows about it.

| Platform | Vendor MCU package label | OpenP2000 status | Notes |
| --- | --- | --- | --- |
| BMW CIC | `LP2021_bmwCIC` | **Tested: one right-hand-drive BMW with CIC** | MCU firmware v3.8. iDrive knob, no touchscreen, 1280x480. The only platform OpenP2000 has run on. |
| BMW CCC | `LP2020_bmwCCC` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; key codes, CAN messages and screen timing not examined. |
| BMW NBT | `LP2022_bmwNBT` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; key codes, CAN messages and screen timing not examined. |
| Audi MMI 3G | `LP2012_MMI3G` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; not examined. |
| Audi MMI 2G High | `LP2010_MMI2G` | Untested — testers wanted | The vendor's configuration sets a different screen aspect ratio (`ScreenRatio=1`), so the picture geometry probably differs. Own MCU firmware; not examined. |
| Mercedes-Benz NTG 3.0 | `LP2030_NTG30` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; not examined. |
| Mercedes-Benz NTG 3.5 | `LP2031_NTG35` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; not examined. |
| Mercedes-Benz NTG 4.5 | `LP2032_NTG45` | Untested — testers wanted | Same vendor system configuration as CIC. Own MCU firmware; not examined. |
| Porsche PCM 3.0 and 3.1 | `LP2050_PCM3x` | Untested — testers wanted | The vendor's configuration switches on touch for Android Auto (`AndroidAutoUseTS=1`), which suggests touchscreen input. OpenP2000's touch input is untested. Own MCU firmware; not examined. |
| "XF" (vendor label). The vendor's system package for this group names Jaguar XF150 and XF250, Land Rover Discovery 4 and Range Rover. | `LP2060_XF` | Untested — testers wanted | Shares the vendor's configuration with the Porsche group, including the touch setting. The match between this MCU package and those cars is by file name only. Own MCU firmware; not examined. |

How to read this table:

- **The platform names are the vendor's.** They come from the vendor's
  package names. We have not checked which cars or model years each one
  covers.
- **What is shared, as far as we know.** The vendor ships one system image
  for all of these platforms. We compared its three vehicle-group packages:
  they differ in one configuration file only, and the boot loaders, kernel
  and root file system are identical. That suggests one SoC board for the
  whole family. It is evidence from the vendor's files, not from hardware:
  we have opened and run one unit.
- **What differs.** Each platform has its own MCU firmware, which speaks to
  that car's buses. OpenP2000 talks to the MCU over the serial protocol we
  mapped on the CIC firmware. Key codes, knob or touch input, reverse and
  parking sensor messages, screen timing and resolution may all differ on
  another platform. None of it has been examined.
- **Nothing but CIC is tested.** On any other platform, expect the first
  boot to need work, and read the risks below first.
- **Other variables on a CIC car.** Another MCU firmware version (the vendor
  has published CIC versions from v1.5 to v3.8), a unit without the DSP
  option, another hardware revision and a Wi-Fi country other than Australia
  are also untested.
- **Left-hand drive** is a CarPlay layout setting, not a different system,
  and is expected to work. Only right-hand drive has run on a car so far.

## Known gaps and risks

**Slower, heavier or unreliable today**

- **Start-up is slower than the original firmware.** The first CarPlay
  picture came 29.7 s after a cold start in one measurement, against about
  21 s for the original firmware on the same scale.
- The web interface did not start on the car in the first test (fixed in
  the source, not yet confirmed there). It speaks plain http only: type
  `http://openp2000.local` or `http://192.168.43.1`; `https://` does not
  connect.
- The Wi-Fi access point has sometimes failed to come up after a cold start.
- The access point runs at 20 MHz; the wider 80 MHz channel is not set up
  in OpenP2000 yet.
- The CPU is close to full load during calls and Siri, and the Bluetooth
  serial link can lose bytes under load.

**Not working or not done**

- Android Auto: switched off, no session ever tried.
- Wired CarPlay. Only wireless CarPlay works.
- Touch input: untested.
- The live reverse camera picture is not confirmed (no camera signal on the
  tested car).
- The U-Boot boot logo and over-the-air updates have never run on a unit.

**Not tested**

- Every platform other than BMW CIC (see [Compatibility](#compatibility)).
- Cars with touchscreens and other hardware revisions.
- The parts of the "r2" build marked "Built, not yet confirmed on the car".
- The full recovery of the original system (kernel and root). Only the
  kernel-only recovery was run on the unit.
- A power loss during a flash.
- More than one unit. All tests were on one.

**Risks of installing**

- A flash can leave the unit unusable. The unit has no accessible serial
  console. The only recovery known to this project is the original U-Boot
  updater, which needs the boot loaders intact. OpenP2000 never writes them.
- Going back to the original system needs the vendor's own update package,
  which this repository does not contain. Get it and keep it before you
  install anything.
- A stick that still holds an `update` file flashes again at every cold
  start. Remove the stick after installing.

## Safety

Read this before you install. The step-by-step guide for a unit that does not
start is [docs/RECOVERY.md](docs/RECOVERY.md).

**What OpenP2000 writes on the unit**

- The kernel partition (mtd5) and the root file system partition (mtd6).
  The unit's own U-Boot updater writes them from the USB stick.
- A small state partition at the end of the flash, for settings and the
  phone pairing. The running system writes it.
- The boot logo partition (mtd8), only if you run the separate logo stick.
  That has not been done on a unit.

**What OpenP2000 never writes**

- The boot loaders: Nboot and Stepldr (mtd0) and both copies of U-Boot
  (mtd1, mtd2).
- The U-Boot environment (mtd3). U-Boot's own updater saves a few size
  values there after each update; OpenP2000 does not write it.
- The user data partition of the original system (mtd7), and the other
  vendor partitions.
- The vehicle MCU's firmware. The MCU is a separate processor.

**Why recovery is expected to work.** U-Boot runs before the kernel at every
power-on, and it contains the vendor's USB updater. As long as the boot
loaders are intact, that updater can rewrite the kernel and root partitions
from a stick, whatever is in them. In the owner's experience on the tested
car, holding the iDrive knob for about 10 seconds restarts the unit, and a
restart with a fast USB stick in the port flashes it. **This is not a
guarantee.** It was tested on one unit, the kernel-only recovery was run
once, the full recovery of the original system has never been run on a unit,
and a power loss during a flash has not been tested.

**Flashing**

- Flash with a healthy car battery, with the ignition on and the gear not in
  reverse. Do not crank the engine or switch the car off while the upgrade
  screen is up.
- Keep the vendor's update package for your unit, and prepare and test a
  recovery stick, before the first install.
- Take the stick out when the unit is up. A stick with an `update` file
  flashes again at every cold start.

**Driving**

- The reverse view, its guide lines and the parking sensor display are aids.
  The live camera picture is not confirmed on the tested car. Do not rely on
  any of them: look for yourself.
- Do not operate the settings while driving.

**Security**

- SSH is off by default. The owner switches it on at the unit's screen.
- The web interface is off by default. It speaks plain http, without
  encryption, and only on the unit's own Wi-Fi.
- Each unit makes its own Wi-Fi passphrase; the images carry none. (Built,
  not yet confirmed on the car.)
- The unit's Wi-Fi is an access point for the phone. Nothing listens for
  remote access unless the owner turns it on.
- Updates come from a USB stick today. U-Boot does not check a signature:
  anyone with access to the USB port and a prepared stick can reflash the
  unit. That is also what makes recovery possible. A signed over-the-air
  update format exists, but no signing key is deployed and it has never run
  on a unit.

## Roadmap

No dates and no promises. Roughly in order:

**Next**

- Confirm the "r2" pages on the car: SSH access page, web interface, call
  quality page, per-unit Wi-Fi passphrase.
- Confirm the web interface's fixed start on the car, from the phone.
- Faster start-up, towards the original firmware's time to the first
  CarPlay picture.
- Make the Wi-Fi access point come up reliably after every cold start.

**After that**

- Boot logo: flash OpenP2000's own logo so the unit shows it from power-on.
- Over-the-air updates with signed packages, first run on a unit.
- A wider Wi-Fi channel (802.11ac, 80 MHz) and a Wi-Fi country setting that
  is not fixed at build time.
- Run the full recovery of the original system on a unit.
- A reproducible root build: Debian packages pinned to a snapshot, base
  images pinned by digest ([SOURCE.md](SOURCE.md) lists the gaps).
- Publish the UI fork as a source repository, next to the patch series kept
  here.

**Later**

- Other vehicle platforms, as testers come forward.
- Touch input.
- Wired CarPlay.
- Android Auto.
- Explore CarPlay Ultra. The phone offers it when it connects to the unit,
  but OpenP2000 runs standard CarPlay today. The useful part on a
  single-screen unit would be car information such as speed and fuel, if
  CarPlay can show it there; climate control is possible in principle but
  low value. Not started.
- Idea only: a Buildroot-based root file system in place of the Debian-based
  one.

## Testers and contributions

OpenP2000 is one unit's worth of evidence. It needs more, and you are
welcome here.

**Testers wanted**, in particular:

- owners of a P2000 unit for another platform: BMW CCC or NBT, Audi MMI,
  Mercedes-Benz NTG, Porsche PCM, Jaguar or Land Rover;
- owners of units in cars with a touchscreen;
- owners of a CIC unit with another MCU firmware version or hardware
  revision;
- anyone with a spare unit that can sit on a bench and be flashed often.

Testing means flashing experimental software onto your own unit. It can
leave the unit unusable, and nobody here can repair it for you. Read
[Known gaps and risks](#known-gaps-and-risks) and [Safety](#safety) first,
and get the vendor's update package for your unit before you start.
**Prepare and test the recovery stick first**, as
[docs/RECOVERY.md](docs/RECOVERY.md) describes, before you install anything.

**A useful test report** says:

- the car, the head unit platform, and left- or right-hand drive;
- the unit's model and the MCU version it reports;
- knob or touchscreen, and whether the DSP option is fitted, if you know;
- which commit you built and how you installed it;
- what worked, what failed, and what you saw on the screen, step by step;
- logs if you have them.

Failures count as much as successes. A report from a unit that is still on
the original firmware helps too: the versions it shows tell us what to
expect. Leave out serial numbers, MAC addresses, Wi-Fi names and
passphrases.

**Contributions are welcome**: issues, patches, test reports and
documentation. To get in touch, open an issue in this repository.
[CONTRIBUTING.md](CONTRIBUTING.md) has the few rules that matter: say what
was tested, send no vendor software, and send no secrets or unit
identifiers.

## Hardware

| Part | Finding on the tested unit |
| --- | --- |
| Unit | Box-P2000 (Box-P260/P2000) |
| SoC | ARK1668 family, one ARM Cortex-A5 core, about 176 MiB of RAM visible to Linux |
| Flash | 128 MiB SLC NAND |
| Display output | 1280x480 |
| Video decoder | Hantro G1 (H.264) |
| GPU | Vivante GC300, 2D only |
| Wi-Fi | Realtek RTL8821CU on USB |
| Bluetooth | Realtek RTL8761B on a serial port |
| Vehicle interface | A separate GD32F105 MCU with its original firmware, linked over a serial port |
| Audio | I2S DAC and ADC; an optional ADAU1701 DSP controlled by the MCU |
| CarPlay authentication | The unit's own Apple authentication chip on I2C |
| Camera input | RN6752 video decoder |

Details and the evidence behind each line are in
[docs/KERNEL_612.md](docs/KERNEL_612.md) and
[docs/vendor-system/SYSTEM.md](docs/vendor-system/SYSTEM.md).

## Building and installing

Read the whole of
[kernel-boot/k612/install/README-stick.md](kernel-boot/k612/install/README-stick.md)
before you touch a unit.

In short:

1. **Build.** The kernel, the initramfs, the root images and the tools are
   built in Docker from [kernel-boot/](kernel-boot/README.md). The kernel is
   Linux 6.12 from kernel.org plus the patches and drivers in
   `kernel-boot/k612/`. The UI and the CarPlay stack are built from LIVI plus
   the patch series in `kernel-boot/k612/research/patches-proposed/`.
   See [kernel-boot/k612/README.md](kernel-boot/k612/README.md).
2. **Make the installer stick.** `kernel-boot/k612/install/make-stick.sh`
   writes the kernel, the root image and an `update` file to a FAT32 USB
   stick.
3. **Install.** At a cold start the unit's own U-Boot reads `update` and
   writes the kernel partition (mtd5) and, if asked, the root partition
   (mtd6). The boot loaders, the U-Boot environment and the user data
   partition are never written.
4. **Go back.** A recovery stick made from the vendor's update package puts
   the original kernel, or kernel and root, back. You supply that package.
   See [docs/RECOVERY.md](docs/RECOVERY.md).

The history of the port, with dated results from the unit, is in
[docs/KERNEL_612.md](docs/KERNEL_612.md). The earlier Linux 4.19 stage is in
[docs/KERNEL_419.md](docs/KERNEL_419.md).

### Tests

```sh
python3 -m unittest discover -s tests -q
```

The operating system parts have their own shell test suites under
`kernel-boot/k612/` (for example `install/nand-test.sh` and
`install/autostart-test.sh`); most of them run in the project's Docker
images. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Repository layout

| Path | Contents |
| --- | --- |
| [`kernel-boot/`](kernel-boot/README.md) | The operating system: Linux 6.12 kernel patches and drivers, BusyBox initramfs, root images, installer stick, OTA tool, web interface, branding, and the dated research notes. |
| `kernel-boot/k612/research/patches-proposed/` | The OpenP2000 fork of LIVI, kept as a patch series. |
| [`docs/`](docs/README.md) | Status and history of the port, SSH, and research on the original system. |
| [`audio/aec3-spa/`](audio/aec3-spa/README.md) | Call echo cancellation as a PipeWire module. |
| [`ssh/`](ssh/README.md) | Dropbear build and operator key setup. |
| `scripts/`, `ghidra_scripts/` | Analysis tools: MCU package decoders, kernel image inspection, Ghidra export scripts. They work on files you supply. |
| `docker_build/` | Container definitions for the root file system tools and emulation. |
| `tests/` | Python tests for the scripts. |

Build output, credentials and vendor firmware are ignored by Git and are
never committed.

## Documentation

| Document | Scope |
| --- | --- |
| [docs/README.md](docs/README.md) | Index of the documentation. |
| [docs/KERNEL_612.md](docs/KERNEL_612.md) | Linux 6.12 and the OpenP2000 system: what runs, dated results from the unit, open points. |
| [docs/KERNEL_419.md](docs/KERNEL_419.md) | The earlier Linux 4.19 stage. |
| [docs/RECOVERY.md](docs/RECOVERY.md) | Recovery guide: what to do when the unit does not start, and how to go back to the original system. |
| [docs/SSH.md](docs/SSH.md) | SSH access: design, operator keys, host key pinning. |
| [kernel-boot/PROVENANCE.md](kernel-boot/PROVENANCE.md) | Where each driver and patch in the kernel comes from. |
| [SOURCE.md](SOURCE.md) | The source that corresponds to an image, and what is not pinned yet. |
| [docs/vendor-system/](docs/vendor-system/README.md) | Research on the original firmware: system, MCU protocol, settings, screens, applications, vehicle configuration, update format. Kept for reference; it does not describe OpenP2000. |
| `kernel-boot/k612/research/` | Dated research notes, one per topic (CarPlay start-up, NAND driver, reverse camera, equalizer, OTA and others). |
| [CHANGELOG.md](CHANGELOG.md) | What changed. |

## Licence

See [LICENSING.md](LICENSING.md), [LICENSE](LICENSE) and
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). To take part, read
[CONTRIBUTING.md](CONTRIBUTING.md).

## Credits

- **Based on LIVI by Lasse Heitgres** (<https://github.com/f-io/LIVI>,
  GPL-3.0). The OpenP2000 UI and CarPlay stack are a fork of LIVI.
- **yogihybo's `linux-arkmicro`** (<https://github.com/yogihybo/linux-arkmicro>):
  the Linux 4.19 tree for the ARK1668, published for a Limcet P305 unit with
  the same chip. It carries the chip maker's GPL source. Our 4.19 stage builds
  from it, and the 6.12 display, NAND, USB, sound and video decoder drivers
  are ports of its files, with their original notices kept.
- **yogihybo's Limcet P305 research**
  (<https://github.com/yogihybo/Limcet-P305-Box-Android-Auto-Carplay>): notes
  on a sister unit with the same SoC and boot chain. They helped us understand
  the boot loaders, the NAND layout, the video decoder and the 4.19 port.
- **Wh1terat's `linux-arkmicro`** (<https://github.com/Wh1terat/linux-arkmicro>):
  the ArkMicro SDK (Linux 4.19, U-Boot, Buildroot). We read it as a reference
  for the NAND driver and the U-Boot updater.
- The Linux kernel and its mainline drivers (`hantro`, `rtw88`, `musb`,
  `btrtl` and others).
- [Monocypher](kernel-boot/k612/ota/monocypher/README.md) verifies update
  signatures.
- Call echo cancellation builds on WebRTC audio processing.
- Dropbear provides the SSH server.
- Debian, BusyBox, PipeWire, GStreamer and BlueZ make up the rest of the
  system.
