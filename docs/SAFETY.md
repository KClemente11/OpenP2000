# Safety

Read this before you install. The step-by-step guide for a unit that does not
start is [RECOVERY.md](RECOVERY.md); the known risks are listed in
[STATUS.md](STATUS.md#known-gaps-and-risks).

## The short version

- OpenP2000 is experimental and has run on one unit in one car. Installing
  it can leave your unit unable to start, and I cannot repair it for you.
- It comes with no warranty and no promise of support
  ([LEGAL.md](LEGAL.md)). You decide to install it, and the risk is yours.
- Get the vendor's update package and test a recovery stick **before** you
  install. Without them there is no way back.
- In the car, you are the driver. The screen, the reverse view and the
  parking sensor display are aids, and they can be wrong, late or missing.
- The road, radio and insurance rules that apply are those of the place
  where you drive. I do not know them for you.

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

I mapped these messages on my unit, with MCU firmware v3.8 for BMW CIC. The
MCU is the part that is connected to the car's data buses. What the same
messages do on another MCU firmware version or another car platform is not
known.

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

- You are responsible for driving safely and for the traffic rules where you
  drive. Rules about screens the driver can see and about using a phone
  while driving differ between countries and states. Know yours.
- Pair the phone and change settings while parked, not while driving.
- The reverse view, its guide lines and the parking sensor display are aids
  only. The live camera picture is not confirmed in my car. The guide lines
  and the sensor display have not been measured against real distances. Any
  of them can be wrong, late, frozen or missing. Do not rely on them: look
  for yourself, and use your mirrors.
- This is alpha software. The screen can freeze, restart or stay dark at any
  time, also while you drive. Do not depend on it for anything you need in
  order to drive.

## Your car, the unit's warranty and your insurance

- Installing OpenP2000 replaces the vendor's software. Expect that the
  seller and the vendor will not support a unit that runs it, and that a
  warranty on the unit may no longer help you.
- In some places a change to a car's electronics matters for insurance or
  for a roadworthiness inspection. I cannot tell you whether that applies to
  you. If you are unsure, ask your insurer or the authority that inspects
  your car.

## Radio

- The unit is a Wi-Fi access point and a Bluetooth device. The release
  images set the Wi-Fi country to **Australia** and run the access point on
  5 GHz, channel 36, 20 MHz wide. The country is fixed when the image is
  built; there is no setting for it on the unit yet.
- Radio rules differ between countries, also for 5 GHz Wi-Fi inside a car.
  What I found (not legal advice; check your own country's rules):
  - **Canada:** this band (5150–5250 MHz) is indoor only, and the one
    vehicle exception is for equipment the car maker installs. An
    aftermarket unit running these images in a car does not meet that.
  - **European Union**, and probably the UK and Japan: allowed inside road
    vehicles, but at a much lower power (40 mW) than the general limit.
    The images do not lower the power for this, and the unit's output has
    not been measured.
  - **United States, Australia, New Zealand:** allowed inside a car.
  - **2.4 GHz** (channels 1, 6 or 11, at most 100 mW) is allowed in a car
    in all of these, but the images do not use it today.

  Outside Australia the fixed setting may not match your local rules, and
  you, as the person operating the unit, are responsible for that.
- If you build your own image ([BUILDING.md](BUILDING.md)) you can set your
  country: it is `cfg80211.ieee80211_regdom` in the kernel command line in
  `kernel-boot/k612/install/nand.fragment`. No country other than Australia
  has been tried.
- I have not had the unit's radio output measured under OpenP2000 in any
  country. The original system ran its access point on 2.4 GHz.

## Security and privacy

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
- OpenP2000 has no account, no server and nothing that reports to me. I get
  no data from your unit.
- The unit keeps the phone pairing (Bluetooth and CarPlay keys and the
  phone's name) in its state partition, so the phone can reconnect. While
  CarPlay runs, what the phone shows and plays, including calls, passes
  through the unit. Re-installing OpenP2000 does not erase the pairing.
  Think of that before you sell or give away the unit.
- Anyone on the unit's Wi-Fi who has the pairing code can use the web
  interface while it is on. It is plain http. Switch it off when you do not
  need it.
- Logs can hold names and addresses of your devices. Leave out serial
  numbers, MAC addresses, Wi-Fi names and passphrases when you post a log or
  a report.
