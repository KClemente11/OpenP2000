# Safety

Read this before you install. The step-by-step guide for a unit that does not
start is [RECOVERY.md](RECOVERY.md); the known risks are listed in
[STATUS.md](STATUS.md#known-gaps-and-risks).

## What OpenP2000 writes on the unit

- The kernel partition (mtd5) and the root file system partition (mtd6).
  The unit's own U-Boot updater writes them from the USB stick.
- A small state partition at the end of the flash, for settings and the
  phone pairing. The running system writes it.
- The boot logo partition (mtd8), only if you run the separate logo stick.
  That has not been done on a unit.

## What OpenP2000 sends to the MCU

Release images send the vehicle MCU three kinds of messages, all confirmed
on the car: the original firmware's ready command at each start, the car
settings from the Car page, and the equalizer frames for the audio DSP (only
useful with the DSP option fitted). They never send the MCU firmware or an
MCU update. An empty file `p2000-mcu-ready.off` on a USB stick present at
start stops the ready command for that start.

## What OpenP2000 never writes

- The boot loaders: Nboot and Stepldr (mtd0) and both copies of U-Boot
  (mtd1, mtd2).
- The U-Boot environment (mtd3). U-Boot's own updater saves a few size
  values there after each update; OpenP2000 does not write it.
- The user data partition of the original system (mtd7), and the other
  vendor partitions.
- The vehicle MCU's firmware. The MCU is a separate processor.

## Why recovery is expected to work

U-Boot runs before the kernel at every power-on, and it contains the vendor's
USB updater. As long as the boot loaders are intact, that updater can rewrite
the kernel and root partitions from a stick, whatever is in them. In my car,
holding the iDrive knob for about 10 seconds restarts the unit, and a restart
with a fast USB stick in the port flashes it. **This is not a guarantee.** It
was tested on one unit, the kernel-only recovery was run once, the full
recovery of the original system has never been run on a unit, and a power
loss during a flash has not been tested.

## Flashing

- Flash with a healthy car battery, with the ignition on and the gear not in
  reverse. Do not crank the engine or switch the car off while the upgrade
  screen is up.
- Keep the vendor's update package for your unit, and prepare and test a
  recovery stick, before the first install.
- Take the stick out when the unit is up. A stick with an `update` file
  flashes again at every cold start.

## Driving

- The reverse view, its guide lines and the parking sensor display are aids.
  The live camera picture is not confirmed in my car. Do not rely on any of
  them: look for yourself.
- Do not operate the settings while driving.

## Security

- SSH is off by default. You switch it on at the unit's screen
  ([SSH.md](SSH.md)).
- The web interface is off by default. It speaks plain http, without
  encryption, and only on the unit's own Wi-Fi.
- Each unit makes its own Wi-Fi passphrase; the images carry none. (Built,
  not yet confirmed on the car.)
- The unit's Wi-Fi is an access point for the phone. Nothing listens for
  remote access unless you turn it on.
- Updates come from a USB stick today. U-Boot does not check a signature:
  anyone with access to the USB port and a prepared stick can reflash the
  unit. That is also what makes recovery possible. A signed over-the-air
  update format exists, but no signing key is deployed and it has never run
  on a unit.
