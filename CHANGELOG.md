# Changelog

Versions follow `VERSION`. To release: write what changed under
"Unreleased", run `python3 release/bump-version.py patch|minor|major`, commit
and push to main. CI then builds the release images and publishes the
release with that version's section as its notes. Every other push to main
refreshes the rolling "latest build of main" pre-release, unless the message
of its last commit contains `[skip release]` (tests only, no build).

All releases are alpha for now: `release/STAGE` holds `alpha`, so version
0.3.0 is published as `v0.3.0-alpha`, marked as a pre-release on GitHub, and
the About page shows `0.3.0-alpha`. An empty `release/STAGE` ends that.

## Unreleased

- **Faster release builds (CI).** A push that changes only documentation
  starts no build. The download cache is saved again (files that Docker
  wrote as root kept it from being saved), the build images are loaded from
  a cache instead of being built, and the slim FFmpeg is reused while its
  inputs are the same (`BUILDINFO` says so). The kernel, the roots and LIVI
  are still built from source on every run. Not yet run in CI.

## 0.4.0 (2026-12-16)

Second alpha release: the new Amber interface, wired CarPlay, the Wi-Fi
country setting and first-start setup. **P2000 only; never install on a
P3000 (green case).** Experimental, at your own risk: read
[docs/SAFETY.md](https://github.com/gozmanyoni/OpenP2000/blob/main/docs/SAFETY.md)
and keep a recovery stick ready. A release candidate with the same
software (the third, built on 16 December 2026) was installed on the car
from a stick on 17 December 2026, and it works well. Each item
below says whether it was confirmed on the car; an item that still says
"not yet confirmed" was not checked on its own in that test.

- **New interface: Amber.** The car screen has a new look in warm amber,
  made for the iDrive knob: a vertical menu on the left, and on the right a
  preview of what is selected (the phone's state, what is playing with its
  album art, or a summary of the setting, such as the saved 16-band
  equalizer curve). It covers Home, CarPlay's connection screens, Media,
  devices, Settings (equalizer with a preview of each preset, volume, camera
  settings with pictures of the car, system, first-start setup) and the
  reverse view's guide lines and parking sensors. The focus moves with a
  short animation that redraws only the part of the screen that changed;
  `OPENP2000_MOTION=0` turns the animation off and `OPENP2000_ACCENT`
  (`amber`, `ice`, `red`, `white` or an RGB hex colour) changes the accent.
  Text is set in Roboto Medium, and the Light and Medium weights the design
  asks for now render (two font files had the wrong family name, so they
  fell back to Regular). About shows long values in full, and no settings
  label is cut short. Settings pages without a picture of their own show the
  OpenP2000 emblem from a ready-made bitmap instead of redrawing it from its
  vector source on every frame. It uses the same software renderer as
  before, no GPU. Confirmed on the car (17 December 2026), with these text
  fixes; its frame rate on the unit has not been measured.

- **No debugging traces in the kernel.** The USB trace and `usbmon` added
  while wired CarPlay was debugged, and the H.264 decoder's per-job trace
  switch (`hantro_vpu.ark_trace`, off by default), are gone. The fix that made
  wired CarPlay work stays. Confirmed on the car: the release candidates of
  16 and 17 December 2026 run this kernel.
- **Wired CarPlay works.** Plugging the iPhone into the unit's USB port
  starts CarPlay over the cable, with music and Siri; confirmed on the car
  (2026-12-16). It is on in the release images (0.3.0 had it off), and the
  release build now checks that. Two fixes made it work: the USB driver of the external port
  gives each of the phone's streams a hardware endpoint of its own
  (`musb_hdrc.ark_bigfifo`, switched on when CarPlay starts), and the USB
  network now reads the phone's status notifications. Siri's answers over
  the cable come as uncompressed audio and now pass a jitter buffer, so they
  are no longer cut. If the phone sends nothing over the cable's network for
  30 s, the unit gives up on the cable until the phone is unplugged, so
  wireless CarPlay can start (built, not yet needed on the car).
  Details: [the notes](https://github.com/gozmanyoni/OpenP2000/blob/main/kernel-boot/k612/research/wired-carplay-r7-20261216.md).
- **Driving side setting.** Settings > CarPlay has the steering wheel
  position; CarPlay reconnects with its dock on the driver's side, and the
  choice is kept across power-offs. The stick's `CP_HAND` is now only the
  default. Confirmed on the car; the same setting on the web interface's
  CarPlay page is built, not yet confirmed.
- **OpenP2000 icon on CarPlay's button back to the car.** It replaces LIVI's
  logo; confirmed on the car. The web interface can set your own label and
  picture for that button, shown from the next start (built, not yet
  confirmed). Only the OpenP2000 mark ships; no third-party logo is included
  or offered.
- **Wi-Fi country setting; 2.4 GHz by default.** Without a country chosen the
  access point now runs on 2.4 GHz channel 6, 20 MHz, in the worldwide radio
  domain: allowed inside a car in every market checked, and CarPlay works on
  it with no setup. The web interface has a new Wi-Fi page to choose the
  country where the car is driven; it takes effect at the next start, and the
  network name and passphrase stay the same. Australia, New Zealand and the
  United States then get 5 GHz channel 36; Canada, the EU/EEA, the UK,
  Switzerland, Japan and every other country stay on 2.4 GHz channel 6,
  because the unit's Wi-Fi driver cannot hold the 40 mW in-car limit for
  5 GHz (details and sources:
  [docs/SAFETY.md](https://github.com/gozmanyoni/OpenP2000/blob/main/docs/SAFETY.md#radio)).
  A unit updated from 0.3.0 (fixed to Australia, 5 GHz channel 36) runs on
  2.4 GHz until a country is chosen. Choosing the right country is the
  owner's responsibility. Built, not yet confirmed on the car.
- **First-start setup on the screen.** At the first start, and once on a
  unit updated from 0.3.0, the car screen shows a short setup: a welcome
  (OpenP2000 is experimental; the road comes first), the country where the
  car is driven (the same in-car table as the web interface, with the Wi-Fi
  band beside each country; the knob's tilt jumps a letter), a note on the
  clock, done. It works with the knob and with touch. **Later** leaves it
  for the next start; **Settings > System > Setup** runs it again. If a
  country is already set in the web interface, that step is left out. With
  no phone on the Wi-Fi the new band is used at once; while a phone is
  connected, or CarPlay runs, it changes at the next start and the screen
  says so. The reverse view stays on top of the setup, and a phone that
  connects during it gets CarPlay as usual: the setup waits behind it and
  comes back where it was. Built, not yet confirmed on the car.
- **Clock from the iPhone.** The top bar's clock showed a fixed 11:05. It
  now shows the iPhone's local time once CarPlay has connected and is blank
  before: the unit keeps no time while the car is off. Built, not yet
  confirmed on the car.

- **Calls no longer stay late after a hiccup; quicker first Siri and
  navigation prompts.** On build r6 a call could be 2 to 3 s late in both
  directions. Offline, a short stall of the call audio reproduced exactly
  that: the car kept the delay in the earpiece for the rest of the call, and
  the time stamps of the microphone audio sent to the phone fell behind by
  the same amount. Both directions now have a bound on how late audio may be:
  after a stall the call has a short gap instead of a lasting delay. Audio
  outputs kept ready for speech now also serve navigation prompts, one more
  is kept ready, and the microphone path is started once when music first
  plays, so the first Siri request and the first prompt start with less work.
  Each part can be switched off in `/etc/openp2000/carplay.env` (see
  `carplay.env.example`). Built and tested offline, not yet confirmed on the
  car
  ([notes](kernel-boot/k612/research/audio-first-stream-and-call-delay-20261215.md)).

- **Where to get the vendor update package.** The install and recovery
  guides now point to Mr12Volt's
  [iPhone 17 CarPlay fix page](https://www.mr12volt.com/pages/iphone-17-series-carplay-disconnection-fix),
  which publishes P2000 update packages per car brand (P2000 only, never a
  P3000). That package has not been tried as a way back from OpenP2000.

- **Commits are signed off (DCO).** Contributions now need a
  `Signed-off-by` line that certifies the Developer Certificate of Origin;
  a `DCO` check on pull requests tests every commit. There is no contributor
  licence agreement. See `CONTRIBUTING.md`.
- **Pushes that skip the release build.** `[skip release]` in the message
  of a push's last commit runs the tests on main but no build and no
  release. See `docs/BUILDING.md`.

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
