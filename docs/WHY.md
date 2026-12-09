# Why OpenP2000, and what I did

## Why

The unit's hardware is capable. Its original software is old, closed and was
not impressive in daily use:

- **Old kernel.** The original system reports Linux 3.4.0, a kernel line
  that kernel.org no longer maintains. It gets no security fixes.
- **Old application stack.** The user interface is a closed-source
  application on Qt 4.7.4 for embedded Linux.
- **Old firmware.** The system update I examined is dated 2022-11-21. The
  vendor's later-dated packages for other vehicle groups that I compared
  differ from it in one configuration file only.
- **Dated call audio.** Calls go through a legacy WebRTC echo canceller with
  the older noise suppression and gain control. In my car I found the call
  quality and noise cancellation poor.
- **CarPlay at 30 frames per second.** The original image configures CarPlay
  video at 30 fps.
- **2.4 GHz Wi-Fi.** The original system ran its access point on 2.4 GHz.
  When I moved it to 5 GHz, the vendor's driver was unstable: my phone kept
  dropping and reconnecting.
- **No remote access.** There is no supported way to log in to the unit, look
  at logs or update a single component.
- **No source.** An owner cannot fix a bug, add a feature or check what the
  software does.

OpenP2000 is my attempt to modernise these units: a current kernel that can
take security updates, proper features, and a system that owners can read,
build and change.

## Compared with the original firmware

| Area | Original firmware | OpenP2000 today | Why it matters |
| --- | --- | --- | --- |
| Kernel | Linux 3.4.0, unmaintained | Linux 6.12, a maintained long-term kernel | Security fixes and current drivers. |
| Security updates | None an owner can apply | Kernel and Debian packages can be rebuilt and updated | Known holes can be closed. |
| Source | Closed | Open, GPL | Bugs can be fixed and features added by anyone. |
| User interface | Closed Qt 4.7.4 application | Open UI based on LIVI | The interface can be changed and improved. |
| Call audio | Legacy WebRTC echo canceller and noise suppression | WebRTC audio processing from 2024 (M131), with selectable profiles | Better echo and noise handling. One profile is confirmed on a test call; the settings page is not yet confirmed. |
| CarPlay video | Configured for 30 fps | Asks the phone for up to 60 fps, hardware decoded | Smoother picture. The video looked smoother to me; the phone decides the actual rate. |
| Equalizer | Has an equalizer | 16-band graphic equalizer through the same DSP, on the screen and in the web interface | The feature is kept, in open code that can be extended. |
| Remote access | None | SSH, off by default and switched on from the screen; a web interface | An owner can inspect, maintain and update the unit. Nothing listens unless the owner turns it on. |
| Wi-Fi | 2.4 GHz by default. On 5 GHz with the vendor driver, my phone kept dropping and reconnecting | 5 GHz on the mainline `rtw88` driver, 802.11n at 20 MHz; I have not seen the drops | A stable 5 GHz link for wireless CarPlay. An 80 MHz 802.11ac channel is on the roadmap. |
| Start-up to CarPlay picture | About 30 s | 29.7 s in one measurement | About the same today. Faster start-up is on the roadmap. |

## What I did

- Studied the boot chain, the NAND layout and the serial protocol of the
  vehicle MCU, for interoperability. The findings are written up as
  descriptions in [vendor-system/](vendor-system/README.md).
- Brought up Linux 4.19 on the unit as a first stage, from the kernel in
  ArkMicro's SDK as published on GitHub by Wh1terat (built from yogihybo's
  P305 project's copy, which carries their changes). The SDK has no licence file
  of its own; its Linux kernel carries the kernel's GPL-2.0 `COPYING` file
  ([KERNEL_419.md](KERNEL_419.md), [PROVENANCE](../kernel-boot/PROVENANCE.md)).
- Moved to Linux 6.12 from kernel.org, with my own and ported drivers:
  display, NAND, USB, sound, the hardware video decoder, Wi-Fi and Bluetooth
  ([KERNEL_612.md](KERNEL_612.md),
  [kernel-boot/PROVENANCE.md](../kernel-boot/PROVENANCE.md)).
- Built a small Debian-based root file system that lives in the unit's NAND,
  with a small guarded state partition for settings and the phone pairing.
- Built the user interface and the CarPlay stack as a fork of
  [LIVI](https://github.com/f-io/LIVI), adapted to the unit's screen, knob
  and single CPU core.
- Made an installer that goes through the unit's own U-Boot updater, from a
  USB stick. The boot loaders are never written.
- Removed all vendor software from the image and from this repository.

**What "no vendor software" means exactly.** OpenP2000 contains no software
of the head unit's vendor. It runs on the unit's original boot loaders
(Nboot, Stepldr, U-Boot), installs through the unit's own U-Boot updater,
and talks to the original MCU firmware. It uses the unit's own Apple
authentication chip for CarPlay. Some of the kernel drivers for the SoC are
ports of the chip maker's GPL kernel source (ArkMicro, with code by Hantro
and Texas Instruments), from ArkMicro's Linux 4.19 SDK as published by
Wh1terat; my build reads the copy of that SDK kept by yogihybo's P305 project
(see [kernel-boot/PROVENANCE.md](../kernel-boot/PROVENANCE.md)). The image
also carries the Realtek Wi-Fi and Bluetooth firmware files from
linux-firmware, which are binary only.
