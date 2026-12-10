# The OpenP2000 fork of LIVI as patches

`openp2000-0001` to `openp2000-0009` are the whole OpenP2000 fork of LIVI
(https://github.com/f-io/LIVI, by Lasse Heitgres and the LIVI authors, GPL-3.0-or-later)
as nine topic commits on upstream LIVI `6f08c8c8` (2026-12-09). They are written with
`git format-patch --zero-commit --no-signature 6f08c8c8` from the fork branch `openp2000/upstream-6f08c8c8`; do not edit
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

The rebase onto `6f08c8c8`, what changed and what was checked: `../livi-upstream-rebase-20261210.md`.
The earlier series (aec, audio, core, knob, mic, mu, rt, st and ui patches on the older base `e7b20b81`)
and their notes are in Git history before that note.

`bt-mfi.dtsi-fragment` is a device-tree fragment for the kernel (`../bt-mfi-integration.md`).
`ui-0001-smoke.py` and `ui-0002-smoke.py` are smoke tests kept from the earlier series.
