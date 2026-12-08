# Call echo canceller: shipped in the stick image, off by default

Date 2026-11-24. Offline work; nothing touched the unit. Design and numbers: `call-echo-cancel.md`,
`call-echo-cancel-cost.md`, `audio/aec3-spa/README.md`. Labels: **[V]** verified offline here, **[U]** needs the unit.

## What changed

- **LIVI fork: nothing to rebase.** `aec-0001` is already the fork commit `37909e62` ("carplay: optional helper and
  microphone device for telephony streams"), an ancestor of `f0b13f40`; its diff is line-for-line the patch file
  (+230/-14 in `livi-cp`). So there is no `aec-0002`; `aec-0001-call-microphone-helper.patch` stays as the record.
  The `livi-core` in the image (`f7ffc125...`) contains the `LIVI_CALL_MIC_*` option **[V, strings]**.
- Image `build.sh` installs three files, inert until enabled; check-inside.sh tests them.
- `openp2000-call-aec` (helper) reads two new optional variables; the config template is unchanged.

## Files (in the image)

| path in the image | source | SHA-256 |
| --- | --- | --- |
| `/usr/lib/arm-linux-gnueabihf/spa-0.2/aec/libspa-aec-p2000.so` (329,108 B) | `audio/aec3-spa/build/libspa-aec-p2000.so` (`sh audio/aec3-spa/build.sh`), pinned in `build.sh` (`AEC_PLUGIN_SHA256`) | `28d8e65fd892ae7620b81d20eed88f22185eddecc4f0507fa444b70725359b25` |
| `/etc/openp2000/call-aec.conf` | `audio/aec3-spa/call-aec/call-aec.conf` | `29448ab569a5a4c6e0aeaac2145b5458027882d427aa95e2f4aa0be20bf2fdde` |
| `/usr/local/sbin/openp2000-call-aec` | `audio/aec3-spa/call-aec/openp2000-call-aec` | `d9c3ab1933065fafe9cb35d835b1f0ddf733bdf7775c63715b6e92324126601b` |

`AEC_CALL=0 sh kernel-boot/k612/rootfs/build.sh` leaves the three out; a missing or different plugin fails the build.
The plugin needs only libstdc++, libm, libgcc_s, libc (all in the image) **[V]**; the existing "no `not found` in ldd"
check covers it.

## Switch (in `/etc/openp2000/carplay.env`, read when `openp2000-carplay start` starts livi-core)

On (only a telephony stream ever starts it; Siri keeps `audioInputDevice`):

```
LIVI_CALL_MIC_HELPER=/usr/local/sbin/openp2000-call-aec
LIVI_CALL_MIC_DEVICE=p2000_mic
LIVI_CALL_MIC_WAIT_MS=4000
```

Optional, no rebuild (helper env, inherited from livi-core):

```
OPENP2000_CALL_AEC_PROFILE=aecm      # fast (default) | aecm | proven
OPENP2000_CALL_AEC_GAIN_DB=6         # 0..24, fixed gain after the canceller (profile default 6)
```

Off: delete or comment the three `LIVI_CALL_MIC_*` lines and `openp2000-carplay stop; openp2000-carplay start` (without
`LIVI_CALL_MIC_HELPER` the stack never runs the helper; nothing else in the image starts it). Per call, `start` writes
`/run/user/0/openp2000-call-aec.conf` (template + profile/gain), launches `pipewire -c` on it, and `stop` kills it; an
unknown profile or gain makes `start` return 1 and the call stays on the plain microphone.

Proposed (not applied; the launcher is not mine to edit): add the three `LIVI_CALL_MIC_*` lines, commented, to
`carplay.env.example`.

## Verified offline

- Fork `f0b13f40`: `cargo test -p livi-cp` 178 passed, clippy `-p livi-cp --all-targets` no warnings; `build.sh tests`
  all crates pass; `build.sh app` builds armv7 binaries identical to those in the image (`livi-core` `f7ffc125...`, `livi-gst-host` `9b95e316...`, `livi-helperd` `3b4acb1c...`, `openp2000-keys` `cc8fb0b5...`; the image's `openp2000-ui` `c4cabb07...` was not rebuilt). `cargo fmt --check` on the whole workspace reports
  existing differences in `livi-ui` and `openp2000-keys` (not in `livi-cp`), unrelated to this feature.
- `audio/aec3-spa/call-aec/test.sh` (PipeWire 1.4.2 + WirePlumber + pipewire-pulse armhf under qemu, null nodes named
  `ark_dac`/`ark_adc`, the unit's clock settings), with the new helper: start/stop, failure paths, plus the new checks
  (unknown profile and gain refused, `aecm` + 3 dB reach the config, default `fast`): 34 `ok`, 0 FAIL, "helper robustness: 0 failed".
- `call-aec.conf` targets `ark_dac` and `ark_adc`, which `50-p2000-ark.conf` creates; checked in check-inside.sh.
- The helper runs in the chroot environment (`XDG_RUNTIME_DIR=/run/user/0`, no systemd, sh + pactl + pipewire only)
  in `check-inside.sh` against the real WirePlumber profile with null ARK nodes.

## Image built here

`kernel-boot/build/k612/rootfs/p2000-root.sqsh`, 135,049,216 B, SHA-256
`1ce32b8a6d534ae8c7e4f0d1f6204b66c09ce1cb023393986a3edccac1038b12`, same packages as before. `check-image.sh`: FAILED CHECKS 0
(including the new canceller checks: idle = no source and no process; helper start gives `p2000_mic`, `aecm` through the
env switch, stop leaves no process). Binaries inside: the four above plus `openp2000-ui`.

## Needs the unit [U]

CPU of `fast` beside 60 fps H.264; echo and double talk at the unit's speaker/mic geometry; whether the cheaper delay
search locks without a hint; helper start time against SETUP-to-first-audio; microphone level through the mono downmix
of the left-only `ark_adc`; the data loop's realtime priority (`rt.prio = 60`) under the chroot's limits; quantum 1024
with a 480-sample block on the real ALSA nodes.

## On-unit test plan (after the user's go-ahead for each step)

1. Proven state (CarPlay session up). Add the three lines, restart the carplay services, place one call. No other
   change; baseline call first without the lines.
2. Start time: `/run/user/0/openp2000-call-aec.log` and `ls -l --time-style=full-iso` on the `.pid` and `.ready` files
   against the first `[cp]` audio line for the telephony stream in `/tmp/livi-core.log`; `start` must be ready before
   the first audio (else the call used the plain mic; raise `LIVI_CALL_MIC_WAIT_MS`).
3. CPU during the call, per thread: `top -H -b -d 1 -n 40` (`pipewire -c` data loop `data-loop.0`, `livi-gst-host`
   decoder thread, `pipewire`, system idle), `pw-top -b -n 3` (ERR, BUSY of `p2000_mic_capture`), vdec interrupt delta over
   5 s for the video rate, and `Udp: RcvbufErrors` before/after. Go if the video rate is within 1 frame/s of a call
   without it and no xruns. No canceller process may exist before or after the call (`pgrep -f 'pipewire -c'`).
4. Quality: the far end reports echo at 50 % and 80 % volume, double talk, level. If echo remains, try
   `OPENP2000_CALL_AEC_PROFILE=proven` once (about twice the CPU); if CPU is the problem, `aecm`. If too quiet or loud,
   `OPENP2000_CALL_AEC_GAIN_DB`.
5. Siri after a call: still the plain `audioInputDevice`, no `pipewire -c` process while Siri listens.
