# Changelog

Versions follow `VERSION`. To release: write what changed under
"Unreleased", run `python3 release/bump-version.py patch|minor|major`, commit
and push to main. CI then builds the release images and publishes the
release with that version's section as its notes. Every other push to main
refreshes the rolling "latest build of main" pre-release.

All releases are alpha for now: `release/STAGE` holds `alpha`, so version
0.3.0 is published as `v0.3.0-alpha`, marked as a pre-release on GitHub, and
the About page shows `0.3.0-alpha`. An empty `release/STAGE` ends that.

## Unreleased

Nothing yet.

## 0.3.0 (2026-12-12)

The first public release (alpha) of OpenP2000: its own operating system for P2000 MMI
head units, containing no vendor software (the README says exactly what that
covers). Tested on one unit, a grey-case P2000, in a right-hand-drive BMW with
CIC. Install with [docs/INSTALL.md](docs/INSTALL.md).

**P2000 only. Never install on a P3000 (green case)**: it is different hardware
and would very likely be left unable to start. The older blue P2000 is
untested. See [Which unit you have](https://github.com/gozmanyoni/OpenP2000/blob/main/docs/COMPATIBILITY.md#which-unit-you-have).

**Experimental, at your own risk.** Installing can leave the unit unable to
start; keep the vendor's update package and test a recovery stick first. No
warranty and no promise of support. The reverse view and the parking sensor
display are aids only. The Wi-Fi country is fixed to Australia (5 GHz,
channel 36), which may not match the radio rules elsewhere. Read
[docs/SAFETY.md](https://github.com/gozmanyoni/OpenP2000/blob/main/docs/SAFETY.md)
and [docs/LEGAL.md](https://github.com/gozmanyoni/OpenP2000/blob/main/docs/LEGAL.md).

The release images are built by CI from this repository, including a freshly
built Debian root. The features below were confirmed on the car with images
built the same way on the maintainer's computer (builds r5 and r6); the exact
CI-built image of a release has not itself been run on the car unless its
notes say so.

Release images have the MCU ready command, the car settings and pairing kept
in the guarded state partition, and the equalizer's DSP frames switched on.
Wired CarPlay is off.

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
- Web interface over plain http, switched on from Settings, with its test
  signal and equalizer (Apply, Undo, Reset, shared with the screen).
- SSH access page (on/off, password made on the unit).
- All six MCU reverse settings on the Car page, with the CIC defaults.
- Build r5 (UI and CarPlay rebased onto upstream LIVI 10.7.0, OpenP2000
  0.2.0): everything above checked again after the rebase; the Call quality
  page works (every profile above Low overloads the CPU and delays call
  audio); the web equalizer's per-band editing and left/right auto-tune work
  and are shared with the screen. Known faults: the media page buttons do
  nothing and only two are reachable, and the About page's lower rows cannot
  be reached.
- Build r6 (fixes from the r5 car test): the media page buttons are reachable
  with the knob and control the phone, every About row can be reached, pages
  have back chevrons, the Call quality page is gone, and Settings > System >
  Web interface shows the Wi-Fi password. Wireless CarPlay works as before.

Built, booted on the car, not yet confirmed working there:

- Per-unit Wi-Fi access point passphrase.
- CarPlay settings (auto connect, phone appearance, volumes, camera on
  reverse gear) kept across power-offs: installed with the simpler settings
  pages, not yet checked after a power-off
  (`kernel-boot/k612/research/settings-simplify-and-persist.md`).

Offline only:

- Call echo cancellation fixed at the Low (`aecm`) profile in build r6: installed, no call on
  r6 reported yet.
- U-Boot boot logo replacement (not flashed).
- Over-the-air update tool and signed package format (no signing key
  deployed, not run on a unit).
- Restoring the complete original system (kernel and root) from a stick
  (never run on the unit).

Not working: Android Auto (switched off, never tried), wired CarPlay (tried in build r6, where
a plugged-in phone made the screen flicker and the USB link dropped; switched off again on main,
work on the branch `feature/wired-carplay`).

Documentation and licensing:

- The README is shorter; status, compatibility, safety, building, hardware,
  roadmap, testers and screenshots have their own pages under `docs/`.
  New screenshots of the equalizer, the call quality page and the web
  interface (simulator and mock unit, not from the car).
- Kernel source attribution corrected: the ported ARK1668 drivers are
  ArkMicro's GPL code from its Linux 4.19 SDK, published by Wh1terat; the
  build reads yogihybo's P305 project's copy of that SDK, which also carries
  that project's changes.
- The Realtek firmware licence (`LICENCE.rtlwifi_firmware.txt`, confirmed in
  linux-firmware's `WHENCE` at tag 20261019) is reproduced in
  THIRD-PARTY-NOTICES.md. The UI binaries are noted as GPL-3.0 (Slint),
  Dropbear's changes as GPL-3.0-or-later, and the vendor files used by the
  recovery stick modes are named.

## Earlier releases (discontinued)

The earlier "P2000 Research" releases (Box-P260 Custom, up to 2026-11-19)
were modifications of the vendor's firmware. They are discontinued and are
not part of this repository any more.
