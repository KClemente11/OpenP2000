# Install guide

This guide installs an OpenP2000 release on a P2000 MMI head unit from a USB
stick. Read it to the end before you start, together with
[SAFETY.md](SAFETY.md) and [RECOVERY.md](RECOVERY.md).

**All releases are alpha.** OpenP2000 has been tested on one unit, in one
right-hand-drive BMW with CIC. Release images are built automatically from
this repository; unless a release's notes say otherwise, that exact image
has not been run on a car. What is confirmed on the car, and what is not, is
in [STATUS.md](STATUS.md).

**You install at your own risk.** The install can leave the unit unable to
start, and I cannot repair it for you. OpenP2000 comes with no warranty and
no promise of support ([LEGAL.md](LEGAL.md)). If you are not ready to lose
the unit, do not install.

## Contents

- [Does it fit your car](#does-it-fit-your-car)
- [What the install changes](#what-the-install-changes)
- [What you need](#what-you-need)
- [Before you install: checklist](#before-you-install-checklist)
- [1. Download and check the release](#1-download-and-check-the-release)
- [2. Prepare the stick](#2-prepare-the-stick)
- [3. Flash](#3-flash)
- [4. First start](#4-first-start)
- [Updating to a newer release](#updating-to-a-newer-release)
- [If something goes wrong](#if-something-goes-wrong)

## Does it fit your car

- **P2000 only. Never install on a P3000 (green case)**: it is different
  hardware, and the install would very likely leave it unable to start.
  OpenP2000 is tested on the grey P2000 (the revision with the OEM
  microphone input); the older blue P2000 is untested. Check the table in
  [COMPATIBILITY.md](COMPATIBILITY.md#which-unit-you-have) first, and do not
  install if you are unsure which unit you have.
- **BMW CIC only at the moment.** Other platforms of the P2000 family are
  untested and may not work at all; see [COMPATIBILITY.md](COMPATIBILITY.md).
- The unit must start the original system normally today: the install relies
  on the unit's own boot loader and its USB updater.
- Release images talk to the vehicle MCU: they send the original firmware's
  ready command at each start, the car settings from the Car page, and the
  equalizer frames for the audio DSP. The equalizer only has an effect with
  the DSP option fitted. See
  [SAFETY.md](SAFETY.md#what-openp2000-sends-to-the-mcu).
- Without a Wi-Fi country chosen, the access point uses 2.4 GHz channel 6,
  which is allowed in a car in every market checked. Set your country in the
  setup the screen shows at the first start, or in the web interface (see [4. First start](#4-first-start));
  choosing the right one is your responsibility as the person operating the
  unit. See [SAFETY.md](SAFETY.md#radio). (Release 0.3.0 was fixed to
  Australia, 5 GHz channel 36.)
- The seller and the vendor of the unit do not support OpenP2000. Expect no
  help from them with a unit that runs it.
- CarPlay works wirelessly and, since 2026-12-16, over the cable (the
  iPhone in the unit's USB port). Android Auto does not.

## What the install changes

The unit's own U-Boot updater writes two partitions from the stick, in one
power-on:

- the **kernel** partition (mtd5), with the OpenP2000 Linux 6.12 kernel;
- the **root file system** partition (mtd6), with the OpenP2000 root. The
  original system in that partition is erased.

The boot loaders, the U-Boot environment, the original user data partition
and the MCU firmware are never written. After the install OpenP2000 keeps its
settings and the phone pairing in a small state partition at the end of the
flash; see [SAFETY.md](SAFETY.md).

To go back you need the **original vendor update package** for your unit.
OpenP2000 does not contain or distribute it. Mr12Volt, one seller of the
P2000, publishes P2000 packages per car brand on its page
[iPhone 17 series CarPlay disconnection fix](https://www.mr12volt.com/pages/iphone-17-series-carplay-disconnection-fix);
see [RECOVERY.md](RECOVERY.md#what-you-need) for what was and was not
checked about it.

## What you need

- **The original vendor update package** for your unit, stored safely,
  **before** you install. Without it you cannot go back to the original
  system ([RECOVERY.md, section C](RECOVERY.md#c-go-back-to-the-original-system)).
- **A fast, ordinary USB stick**, FAT32 with an MBR partition table and one
  partition, with more than 128 MB free. U-Boot waits only about one second
  for the stick after power-on; a slow stick is not seen and nothing is
  flashed. A new SanDisk Ultra USB 3.2 32 GB with its factory FAT32 worked on
  the tested car. Keep nothing else on the stick.
- **A computer** (macOS, Linux or Windows) to download the release and copy
  three files to the stick.
- **The car**, with a healthy battery, parked, the gear **not in reverse**.

## Before you install: checklist

1. Store two copies of the vendor update package for your unit.
2. Write down the original system's version and the **MCU version**.
3. Prepare a recovery stick as described in
   [RECOVERY.md](RECOVERY.md#before-you-install-checklist), and test it while
   the original system is still installed.
4. Read [the known gaps and risks](STATUS.md#known-gaps-and-risks).

## 1. Download and check the release

Open the repository's **Releases** page on GitHub and pick a versioned
release, for example `v0.4.0-alpha`. The release marked "latest build of
main" is an untested build of the newest commit; install it only to test.

Download these files from the release:

| File | What it is |
| --- | --- |
| `zImage` | The OpenP2000 kernel for the unit's NAND, at most 4,063,232 bytes |
| `rootfs.img` | The OpenP2000 root file system (a UBI image) |
| `update` | 20 bytes: `kernel` and `filesystem`, each ending in CR LF. It tells U-Boot what to write |
| `SHA256SUMS` | The checksums of the files above |

The release also carries the source the images were built from; you do not
need it to install.

Check the downloads in the folder you saved them to:

- macOS and Linux:

  ```sh
  shasum -a 256 -c SHA256SUMS --ignore-missing
  ```

  Every line must end in `OK`.
- Windows (PowerShell): run `Get-FileHash zImage, rootfs.img, update` and
  compare each hash with its line in `SHA256SUMS`.

Do not flash a file whose checksum does not match. Do not open `update` in an
editor and save it: an editor can change its line endings, and U-Boot then
writes nothing or the wrong thing.

## 2. Prepare the stick

1. Check that the stick is **FAT32** with an **MBR** partition table and one
   partition. exFAT and NTFS are not read. If you have to format it, choose
   "MS-DOS (FAT)" with "Master Boot Record" on macOS, FAT32 on Windows.
   Formatting erases the stick.
2. Copy `zImage`, `rootfs.img` and `update` into the **top directory** of the
   stick, not into a folder. Keep the names exactly as they are.
3. Eject the stick properly before you pull it out, so every file is
   completely written.

On a Mac with this repository you can use the stick tool instead. It checks
that the kernel and root belong together, that the root is a sound UBI image
within 688 erase blocks, and that the stick is FAT32 on MBR:

```sh
sh kernel-boot/k612/install/make-stick.sh --dry-run --allow-rootfs install-root /Volumes/STICK zImage rootfs.img
sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK zImage rootfs.img
```

## 3. Flash

1. In the car: ignition on, gear **not in reverse**.
2. Switch the unit **completely off** (the car off long enough that the unit
   is really off). Insert the stick into the unit's external USB port. Switch
   on. In my car, holding the iDrive knob for about 10 seconds also restarts
   the unit in a way that flashes.
3. The **vendor's upgrade screen** appears and stays up for a while: about
   80 MB is read and the whole root partition is erased and written.
4. **Do not cut power while the upgrade screen is up.** Do not crank the
   engine or switch the car off.
5. When the update is done, the unit starts OpenP2000 by itself.
6. **Take the stick out** once the OpenP2000 screen is up. While a stick with
   a file called `update` is in the port, every cold start flashes again.
   OpenP2000 renames `update` to `update.done` once it runs from what was
   just written; you can check that on the computer.
7. Switch off and start once more **without** a stick. That start is the
   proof.

If no upgrade screen appeared, nothing was written. Check the gear, the
stick format and that the files are in the top directory, then try another
stick.

## 4. First start

- The first start after an install takes longer than later ones.
- The screen then shows a short setup: a welcome, the country where the car
  is driven (it sets the Wi-Fi band), and a note on the clock. Use the knob
  or touch; do it while parked. **Later** shows it again at the next start,
  and **Settings > System > Setup** runs it again at any time. A unit updated
  from 0.3.0 shows it once too. Built, not yet confirmed on the car.
- The unit makes its own Wi-Fi access point password at the first start.
  The release images carry none. To see it, open **Settings > System > Web
  interface > Show Wi-Fi password**.
- Pair your iPhone from **Settings > Devices** on the unit; the unit appears
  on the phone as **OpenP2000**. Wireless CarPlay then starts by itself; after
  a cold start a paired phone reconnects without pairing again.
- The web interface, with the equalizer and its measurement, is switched on
  from **Settings > System > Web interface** and reached at
  `http://openp2000.local` or `http://192.168.43.1` over the unit's Wi-Fi.
  Plain http only.
- **Set your Wi-Fi country** in the setup, or later on the web interface's
  **Wi-Fi** page: choose the country where the car is driven and press Save.
  From the web page it takes effect at the next start (switch the car off,
  wait until the unit has shut down, start again); from the setup at once if
  no phone is on the Wi-Fi, otherwise at the next start. The network name
  and passphrase stay the same. Without a country
  the unit stays on 2.4 GHz channel 6, which works with CarPlay and is
  allowed in a car in every market checked. In Australia, New Zealand and
  the United States the unit then uses 5 GHz channel 36; everywhere else it
  stays on 2.4 GHz ([SAFETY.md](SAFETY.md#radio) says why). Built, not yet
  confirmed on the car.
- **Driving side:** Settings > CarPlay > steering wheel position (or the
  web interface's CarPlay page) puts CarPlay's dock on the driver's side.
  It is kept across power-offs; `CP_HAND` on the stick is only the default.
- SSH is off by default; see [SSH.md](SSH.md).
- Before you drive with it, read [Driving](SAFETY.md#driving). The reverse
  view and the parking sensor display are aids only, the live camera picture
  is not confirmed, and the screen can fail at any time. Pair the phone and
  change settings while parked.

## Updating to a newer release

Use the same steps with the newer release's three files. The install
rewrites the kernel and root partitions only; the settings and the phone
pairing in the state partition are kept. Keep the files of the release that
worked for you, so you can go back to it the same way.

## If something goes wrong

[RECOVERY.md](RECOVERY.md) lists what to do for each symptom: re-flash a
release that worked (section B), or go back to the original system with the
vendor update package (section C). Report problems with the release
version, your car and MCU version, and what the screen showed.
