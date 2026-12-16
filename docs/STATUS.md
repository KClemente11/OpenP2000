# Features and status

Everything here was developed and tested on **one unit**, mine:

- a Box-P2000 (sold under the Mr12volt brand as Box-P260/P2000),
- in a right-hand-drive BMW with the CIC head unit and an iDrive knob (no
  touchscreen),
- with the unit's original MCU firmware, which reports a BMW CIC version.

I make no claim that it works on another unit, hardware revision, head unit
or car. Release images are built automatically from this repository; unless
a release's notes say otherwise, that exact image has not been run on a car
([INSTALL.md](INSTALL.md)). You can also build the system yourself
([BUILDING.md](BUILDING.md)).

## Status labels

| Label | Meaning |
| --- | --- |
| **Confirmed on the car** | Ran on my unit in my car, and I or the unit's log reported the result. |
| **Built, not yet confirmed on the car** | Part of a build, passes its offline tests, but not yet seen working on the unit. The latest build ("r5") has booted on the car; these parts are in it. |
| **Offline/simulator only** | Never on the unit. |
| **Partly working** | Runs on the car, but part of it does not work yet (see the notes). |
| **Not working** | Does not work, or is switched off and was never tried. |

## Features

| Feature | Status | Notes |
| --- | --- | --- |
| Linux 6.12 kernel and OpenP2000 root installed in the unit's NAND | Confirmed on the car | Boots without a USB stick since 2026-12-06. The original boot loaders, U-Boot environment and user data partition are not written. |
| Wireless CarPlay | Confirmed on the car | H.264 video decoded by the SoC's hardware decoder (mainline `hantro` driver with an ARK1668 variant) and shown on the 1280x480 panel without a copy. |
| Cold start to the first CarPlay picture | Confirmed on the car | 29.7 s, measured once on 2026-12-08 as kernel time; U-Boot's own time is not included. The original firmware takes about 30 s in my car, timed by eye, not on the same scale. |
| iDrive knob and keys | Confirmed on the car | Turn, tilt, push, Back and the steering wheel buttons drive the UI and CarPlay. The knob reaches CarPlay's on-screen buttons. |
| Music, Siri and phone calls | Confirmed on the car | Through the car's audio and microphone. Calls and Siri keep the single CPU core close to full load. |
| Call echo cancellation | Confirmed on the car | The `aecm` profile of [audio/aec3-spa](../audio/aec3-spa/README.md): on a test call the far end heard no echo. |
| Reverse view | Confirmed on the car | Appears in reverse gear, guide lines follow the steering wheel, parking sensors are drawn. My car's camera gave no signal (it may be broken), so the live camera picture is not confirmed. |
| Car settings kept across power-offs | Confirmed on the car | Saved in a small guarded state partition in NAND, together with the phone pairing: CarPlay reconnects after a cold start without pairing again. On in every release image. |
| Night mode | Confirmed on the car | The UI follows the car's headlights. |
| Kernel boot splash | Confirmed on the car | OpenP2000's own picture instead of kernel text. |
| Recovery of the original kernel from a USB stick | Confirmed on the car | Run once on the unit. |
| Graphic equalizer | Confirmed on the car | 16 bands, sent to the original MCU, which drives the unit's audio DSP. Depends on the DSP option being fitted. On in every release image. |
| Ready signal and car settings sent to the MCU at start | Confirmed on the car | At each start the unit sends the MCU the original firmware's ready command (13/59) and the saved car settings. On in every release image. |
| SSH access page | Confirmed on the car | Off by default. Switch on or off and generate a password on the unit's screen. See [SSH.md](SSH.md). |
| Web interface | Confirmed on the car | A switch in Settings starts a small web server on the unit's own Wi-Fi, with a pairing code. The address is `http://openp2000.local` or `http://192.168.43.1`: plain http only, `https://` does not connect. Its test signal (pink noise) and its equalizer (Apply, Undo, Reset, shared with the screen) are confirmed on the car. Measuring with the phone's microphone needs https and does not work. Per-band editing and the left/right sweep auto-tune (measured through the unit) are confirmed on build r5; the result is saved and shared with the screen. |
| Call echo cancellation fixed at Low | Confirmed on the car (build r6) | On build r5 the Call quality page's every profile above Low overloaded the CPU and delayed the call audio, while Low worked well. Build r6 runs only the `aecm` (Low) profile and removes the page; a call on r6 with it worked on the car. Call settings saved by r5 (noise suppression, voice level, microphone boost) are now ignored. |
| UI and CarPlay on upstream LIVI 10.7.0 (OpenP2000 0.2.0) | Confirmed on the car | Build r5: boot, About, CarPlay after a cold start, music, Siri, calls, knob, night mode, reverse view, kept settings and pairing, equalizer and SSH all checked again after the rebase. |
| Media page | Confirmed on the car | Upstream LIVI's new layout. Build r6: the knob reaches Back, previous, play/pause and next, the buttons control the phone, and the page has a back chevron. On r5 only two buttons were reachable and they did nothing. |
| About page | Confirmed on the car | Build r6: the knob scrolls through every row. On r5 the rows below the first screen could not be reached. |
| Show Wi-Fi password | Confirmed on the car | Build r6: Settings > System > Web interface shows the unit's network name and access point passphrase, so a user can join the unit's Wi-Fi for the web interface. |
| Wired CarPlay | Confirmed on the car (2026-12-16) | The iPhone in the USB port: CarPlay over the cable with music and Siri (test build `wired-all-4a4bbbc`). The external port's USB driver gives each of the phone's streams its own hardware endpoint (`musb_hdrc.ark_bigfifo`, set when CarPlay starts) and the USB network reads the phone's notifications; Siri's uncompressed answers pass a jitter buffer. A cable whose network stays silent for 30 s is given up until the phone is unplugged, so wireless CarPlay can start: built, not yet needed on the car. Calls over the cable not checked separately. Details: [wired-carplay-r7-20261216.md](../kernel-boot/k612/research/wired-carplay-r7-20261216.md); earlier attempt: [wired-carplay-r6-20261211.md](../kernel-boot/k612/research/wired-carplay-r6-20261211.md). |
| Driving side (steering wheel position) | Confirmed on the car (2026-12-16) | Settings > CarPlay; CarPlay reconnects with its dock on that side; kept across power-offs, the stick's `CP_HAND` is only the default. The web interface's CarPlay page has the same setting (applied at the next start): built, not yet confirmed. See [the note](../kernel-boot/k612/research/carplay-hand-and-button-20261216.md). |
| CarPlay's button back to the car | Confirmed on the car (2026-12-16) | Shows the OpenP2000 ring instead of LIVI's logo. Your own label and picture from the web interface (shown from the next start): built, not yet confirmed. |
| Wi-Fi country setting and 2.4 GHz default | Built, not yet confirmed on the car | Without a country the access point runs on 2.4 GHz channel 6 in the worldwide domain; the web interface's Wi-Fi page saves the owner's country for the next start (AU, NZ, US: 5 GHz channel 36; every other country: 2.4 GHz channel 6). Offline tests only. Release 0.3.0's fixed Australia setting (5 GHz channel 36) is the only one that ran on the car. See [SAFETY.md](SAFETY.md#radio). |
| First-start setup on the screen | Partly confirmed on the car | Shown at the first start of a test build on the car (2026-12-16); with a phone already paired, CarPlay came up over it. The rest: Shown once at the first start (and on a unit updated from 0.3.0): welcome, Wi-Fi country, a note on the clock. Knob and touch. Settings > System > Setup runs it again. The country it saves is the web interface's; with no phone on the Wi-Fi the band changes at once, otherwise at the next start. Simulator and offline tests only. |
| Clock from the iPhone | Built, not yet confirmed on the car | The top bar shows the iPhone's local time after CarPlay has connected, blank before; it used to show a fixed 11:05. The unit has no clock that runs while the car is off. Simulator and offline tests only. |
| Amber interface | Confirmed on the car | New look for the whole car screen in release 0.4.0-alpha: vertical knob menu with a preview on the right, media with album art, settings with equalizer preset previews, reverse view overlays, short focus motion on the partial repaint path. The first 0.4.0-alpha candidate was flashed on 16 December 2026 and works well by my report on the car; About cut text short there. The third candidate, with the About, font and Settings emblem fixes, was flashed on 17 December 2026 and works well on the car. Its frame rate on the unit is not measured. See [the note](../kernel-boot/k612/research/amber-ui-20261216.md). |
| Bounded call delay and quicker first speech streams | Built, not yet confirmed on the car | Calls, Siri and navigation prompts: a bound on how late the car plays the downlink and sends the microphone audio, so a stall leaves a short gap instead of the 2 to 3 s lasting delay heard in both directions on build r6; one ready output serves Siri, calls and prompts of its rate; the microphone path is started once when music first plays. Reproducer and unit tests only. See [the notes](../kernel-boot/k612/research/audio-first-stream-and-call-delay-20261215.md). |
| Per-unit Wi-Fi passphrase | Built, not yet confirmed on the car | Each unit makes its own access point passphrase at first start. The images carry none. |
| Boot logo shown by U-Boot | Offline/simulator only | The tool and the picture exist. The logo partition (mtd8) has not been flashed; the unit still shows the original logo first. |
| Over-the-air updates | Offline/simulator only | A signed add-on package format (Ed25519, Monocypher) with an update tool, tested in QEMU with simulated NAND including power cuts. No signing key is deployed and nothing has run on the unit. |
| Restoring the complete original system (kernel and root) from a stick | Offline/simulator only | The stick mode exists. It has never been run on the unit. |
| Android Auto | Not working | LIVI supports it, but it is switched off in the P2000 build and no session has been tried. |
| Touch input | Not working | Untested: my car has no touchscreen. Touch stays a configuration option. |

## Known gaps and risks

**Slower, heavier or unreliable today**

- **Start-up is not faster than the original firmware yet.** The first
  CarPlay picture came 29.7 s after a cold start in one measurement; the
  original firmware takes about 30 s in my car. The earlier 21 s figure was
  my optimised version of the original firmware, not the original itself.
- The web interface speaks plain http only: type `http://openp2000.local` or
  `http://192.168.43.1`; `https://` does not connect. The unit's equalizer
  screen shows frequencies set from the web page under its own fixed band
  names.
- The Wi-Fi access point has sometimes failed to come up after a cold start.
- The access point runs at 20 MHz; the wider 80 MHz channel is not set up
  in OpenP2000 yet.
- A Wi-Fi country saved in the web interface is applied at the next start.
  The screen's first-start setup applies it at once only when no phone is on
  the Wi-Fi; restarting the access point live has not been tried on the
  car. OpenP2000 sets no transmit power limit of its own: the Wi-Fi driver ignores it, so
  the countries that limit 5 GHz in a car to 40 mW stay on 2.4 GHz. The
  unit's radio output has not been measured.
- Bluetooth and the 2.4 GHz access point share the band. The UI keeps the
  unit discoverable during a CarPlay session; whether that disturbs CarPlay
  on 2.4 GHz has not been checked on the car.
- The CPU is close to full load during calls and Siri, and the Bluetooth
  serial link can lose bytes under load.

**Not working or not done**

- Android Auto: switched off, no session ever tried.
- Wired CarPlay: calls over the cable and the fallback to wireless after a
  silent cable have not been checked on the car. The kernel without the
  debugging traces (since the wired change) is built, not yet confirmed on
  the car.
- With a phone already paired, CarPlay can come up over the first-start
  setup screen.
- Touch input: untested.
- The live reverse camera picture is not confirmed (no camera signal in my
  car).
- The U-Boot boot logo and over-the-air updates have never run on a unit.
- The clock is blank after each start until CarPlay connects: the unit
  keeps no time while the car is off.

**Not tested**

- Every platform other than BMW CIC (see [COMPATIBILITY.md](COMPATIBILITY.md)).
- Cars with touchscreens and other hardware revisions.
- The parts of the "r5" build marked "Built, not yet confirmed on the car".
- The full recovery of the original system (kernel and root). Only the
  kernel-only recovery was run on the unit.
- A power loss during a flash.
- More than one unit. All tests were on mine.

**Risks of installing**

- A flash can leave the unit unusable. The unit has no accessible serial
  console. The only recovery I know of is the original U-Boot updater,
  which needs the boot loaders intact. OpenP2000 never writes them.
- Going back to the original system needs the vendor's own update package,
  which this repository does not contain. Get it and keep it before you
  install anything.
- A stick that still holds an `update` file flashes again at every cold
  start. Remove the stick after installing.

**Risks of using it in the car**

- The reverse view is an aid only, and its live camera picture is not
  confirmed. The guide lines and the parking sensor display have not been
  measured against real distances.
- The Wi-Fi country is the owner's choice, in the first-start setup or the
  web interface; without one the access point stays on 2.4 GHz channel 6. A wrong country can break the
  local radio rules ([SAFETY.md](SAFETY.md#radio)).

See [SAFETY.md](SAFETY.md) and [RECOVERY.md](RECOVERY.md).
