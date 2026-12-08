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

Built, booted on the car, not yet confirmed working there:

- SSH access page (on/off, password made on the unit).
- Web interface switch. The web interface could not be reached from the
  phone on the car; under investigation.
- Call quality settings page.
- Per-unit Wi-Fi access point passphrase.

Offline only:

- U-Boot boot logo replacement (not flashed).
- Over-the-air update tool and signed package format (no signing key
  deployed, not run on a unit).
- Restoring the complete original system (kernel and root) from a stick
  (never run on the unit).

Not working: Android Auto (switched off, never tried), wired CarPlay.

## Earlier releases (discontinued)

The earlier "P2000 Research" releases (Box-P260 Custom, up to 2026-11-19)
were modifications of the vendor's firmware. They are discontinued and are
not part of this repository any more.
