# The OpenP2000 fork of LIVI as patches

`openp2000-0001` to `openp2000-0017` are the whole OpenP2000 fork of LIVI
(https://github.com/f-io/LIVI, by Lasse Heitgres and the LIVI authors, GPL-3.0-or-later)
as seventeen topic commits on upstream LIVI `6f08c8c8` (2026-12-09). They are written with
`git format-patch --zero-commit --no-signature 6f08c8c8` from the fork branch `openp2000/amber-release`; do not edit
them by hand.

```bash
git clone https://github.com/f-io/LIVI && cd LIVI && git checkout 6f08c8c8
git am /path/to/patches-proposed/openp2000-*.patch
```

| Patch | Area |
| --- | --- |
| 0001 | P2000 platform: ARK video layer, video player sink, key bridge, `platform/p2000` build |
| 0002 | Audio: realtime outputs, call microphone, fixed codecs |
| 0003 | Core and helper options, the P2000 config profile, Bluetooth reconnect pacing |
| 0004 | Settings model: the P2000 tree, equalizer, kept settings, SSH, web interface (with Show Wi-Fi password), About; no Call quality page since r6 |
| 0005 | UI: design, Home, reverse view, knob navigation, back chevrons on Media and CarPlay's page |
| 0006 | The P2000 UI binary (`openp2000_simulator`) and its checks; Media buttons send the phone's media commands |
| 0007 | NOTICE, README and docs |
| 0008 | Raspberry Pi 5 install and trial scripts |
| 0009 | OpenP2000 0.2.0: the version the About page shows by default |
| 0010 | Fork branch `openp2000/wired-fix` (162212ad): wired CarPlay arbitration (Bluetooth waits for the cable, at most 3 starts per session) and a bulk-only NCM bridge. Swapped into r6 over SSH on 2026-12-12; wired CarPlay still did not work |
| 0011 | Fork branch `openp2000/wired-wifi-setup` (688af152, on 0010): the first-start setup (welcome, Wi-Fi country from `/lib/p2000/wifi-country.tab`, clock note; knob and touch; Settings > System > Setup runs it again), the live Wi-Fi switch through `/bin/p2000-wifi-country` when no phone session runs, and the top bar's clock from the phone's time and offset (blank before). The setup was shown on the car (2026-12-16); the rest built and tested offline, not confirmed on the car (`../first-start-setup-20261215.md`) |
| 0012 | Fork branch `openp2000/wired-wifi-audio` (19d90694, on 0011; first written as `openp2000/audio-smooth` c4de7c30 on 0010): a bound on how late a call's microphone audio is sent, with the RTP time moved on by what a stall lost; the warm output pool size and one warm output for every low-latency stream type of its rate; a microphone prewarm; `examples/call_delay_repro`. All opt-in, set by `openp2000-carplay` (`../audio-first-stream-and-call-delay-20261215.md`). Built, not confirmed on the car |
| 0013 | Fork branch `openp2000/wired-ncm-notify` (62499d35, on 0012): the NCM bridge reads the phone's notification endpoint again (one read kept queued, never cancelled; what the phone reports is logged), and a wired session whose USB network carries nothing from the phone for 30 s, or that has no NCM function, is given up until the phone has been off the bus for 60 s, so Bluetooth can start wireless CarPlay (`../wired-carplay-r7-20261216.md`). Confirmed on the car with wired CarPlay working (2026-12-16); the 30 s give-up has not been needed there yet |
| 0014 | Fork branch `openp2000/wired-ncm-notify` (a3b77797, on 0013): a low-latency 16-bit PCM stream (wired CarPlay's Siri, calls and prompts) goes through `rtpjitterbuffer ! rtpL16depay` like Opus instead of straight to the converter; `LIVI_AUDIO_PCM_JITTER=0` keeps the earlier path (`../wired-carplay-r7-20261216.md`). Built and tested offline (unit tests; the chain on ARMv7 GStreamer 1.26 under 0 to 60 ms jitter); confirmed on the car: Siri's answers over the cable play in full (2026-12-16) |
| 0015 | Fork branch `openp2000/carplay-hand-icon` (7654e0a4, on 0014): the driving side (`hand`, LIVI's Steering Wheel Position) moves from the Developer page to the end of the CarPlay page as "Driving side" and becomes the eighth kept setting (`settings/kept.rs`, `hand=0|1`); `carplay-config.sh` takes it over the stick's `CP_HAND` (`../carplay-hand-and-button-20261216.md`). Confirmed on the car on the screen (2026-12-16); the web interface's setting is not yet |
| 0016 | Fork branch `openp2000/carplay-hand-icon` (90a555dc, on 0015): the default pictures of CarPlay's button back to the car (`livi-core-proto/res/icon-{120,180,256}.b64`) are the OpenP2000 ring from `../../branding/carplay-icon-*.png` instead of LIVI's logo tile; the web interface's own name and pictures replace them (`../carplay-hand-and-button-20261216.md`). The default ring confirmed on the car (2026-12-16); a picture from the web interface not yet |
| 0017 | Fork branch `openp2000/amber-release` (cc09aa10, on 0016, tree `800ff164`; first written as `amber` 5715cd73, then 3fe381dc with only the commit message corrected, tree `ee132531`, which the first 0.4.0-alpha candidate was built from; 9dd7519a adds the About rows fix, the Roboto Light and Medium weights and Roboto Medium body text, which the second candidate was built from; cc09aa10 adds the baked Settings preview emblem): the [Amber rotary interface](../amber-ui-20261216.md): vertical knob menu with a preview on the right, 22 illustrations in `ui/assets/amber` and the mountain landscape `ui/assets/ridge.png`, media with album art, settings with equalizer and preset previews, the reverse view's overlays, short focus motion on the partial repaint path, `OPENP2000_MOTION=0` and `OPENP2000_ACCENT`. Built for ARMv7 and checked in the simulator under QEMU; in release 0.4.0-alpha; the first candidate (3fe381dc) runs on the car, the later fixes are simulator only |

Patches 0001 through 0016 correspond to the fork branch `openp2000/main-pr` (2026-12-16): the branches named above with the author address of 0009 and 0010 set to the GitHub noreply address; same tree (`c5396452`).

The rebase onto `6f08c8c8`, what changed and what was checked: `../livi-upstream-rebase-20261210.md`.
The earlier series (aec, audio, core, knob, mic, mu, rt, st and ui patches on the older base `e7b20b81`)
and their notes are in Git history before that note.

`bt-mfi.dtsi-fragment` is a device-tree fragment for the kernel (`../bt-mfi-integration.md`).
`ui-0001-smoke.py` and `ui-0002-smoke.py` are smoke tests kept from the earlier series (they still
use the old client name and some old expectations: their known failures are the same before and
after 0011). `ui-0003-setup-smoke.py` checks 0011's setup in the `--core` mode with a fake core:
`python3 ui-0003-setup-smoke.py path/to/openp2000_simulator` (a Linux build of the example).
