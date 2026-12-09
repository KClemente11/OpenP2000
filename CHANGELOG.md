# Changelog

## OpenP2000 (unreleased)

The project is now OpenP2000: its own operating system for P2000 MMI head
units, with no vendor software. Nothing is released yet; there are no images
to download. Tested on one unit in a right-hand-drive BMW with CIC.

Confirmed on the car:

- Linux 6.12 kernel and the OpenP2000 root installed in the unit's NAND
  through the unit's own U-Boot updater; boots without a USB stick.
- Wireless CarPlay with hardware H.264 decoding, music, Siri and calls.
- First CarPlay picture 29.7 s after a cold start (one measurement, kernel
  time).
- iDrive knob, keys and steering wheel buttons.
- Call echo cancellation.
- Reverse view with guide lines and parking sensors (live camera picture not
  confirmed: no camera signal on the tested car).
- Car settings and the phone pairing kept in a guarded state partition.
- Headlight night mode and the kernel boot splash.
- Recovery of the original kernel from a USB stick (run once).
- Graphic equalizer (16 bands) sending to the MCU's DSP.
- Web interface over plain http, switched on from Settings (its test signal and
  equaliser controls are built, not yet confirmed).

Built, booted on the car, not yet confirmed working there:

- SSH access page (on/off, password made on the unit).
- Call quality settings page.
- Per-unit Wi-Fi access point passphrase.

Built, not yet run on the car:

- Web interface equaliser controls: `openp2000-dsp` has the `--json` mode the
  page needs. Apply, Undo and Reset to flat change the same equaliser as the
  unit's screen and are kept; the "Keep for start-up" button is gone.

Offline only:

- U-Boot boot logo replacement (not flashed).
- Over-the-air update tool and signed package format (no signing key
  deployed, not run on a unit).
- Restoring the complete original system (kernel and root) from a stick
  (never run on the unit).
- Simpler settings pages (Devices, CarPlay, Car, Audio, System) and the
  CarPlay settings (auto connect, phone appearance, volumes, camera on
  reverse gear) kept across power-offs: a proposed UI patch and the boot-side
  merge, tested on the host, not installed
  (`kernel-boot/k612/research/settings-simplify-and-persist.md`).

Not working: Android Auto (switched off, never tried), wired CarPlay.

## Earlier releases (discontinued)

The earlier "P2000 Research" releases (Box-P260 Custom, up to 2026-11-19)
were modifications of the vendor's firmware. They are discontinued and are
not part of this repository any more.
