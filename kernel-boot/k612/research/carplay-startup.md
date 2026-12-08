# Boot to CarPlay on Linux 6.12 (NAND root): critical path (2026-12-07)

Read-only analysis of one boot (kernel 58b5e468…, root c234faf7…, a USB stick was in). Logs:
dmesg, autostart, net, core (`/newroot/tmp/livi-core.log`, wall clock = uptime until the phone
sets the time; afterwards uptime = stamp − 03:45:30), mcu.log (zero = init's listener at 2.88 s).

**First CarPlay picture ≈ 44.4 s kernel time** (+ unmeasured U-Boot and xz decompress). Stock ≈ 21 s.

| t (s) | Step |
| --- | --- |
| 0.09 | splash (coldboot) |
| 0.65–1.33 | two USB controller resets in series (~0.32 s each) |
| 1.38–2.61 | UBI scans (root 1.1 s, userdata) |
| 2.95 | init |
| 3.70–4.73 | state mount (UBIFS recovery 0.22 s, unclean every boot) |
| 5.05 | autostart; 5.67–6.22 MCU ready + 6 settings, **blocking** |
| 6.8 | LCD, UI start |
| 7.24–10.48 | bt modules, BT link sync + rtl8761b firmware (1.05 s) |
| 10.2–11.4 | audio modules |
| ~11.5–17.6 | `openp2000-services`: D-Bus, bluetoothd, Avahi, session bus, PipeWire trio (5 × `sleep 0.5`) |
| 17.65–18.03 | media (hantro) |
| ≤22.43 | livi-core running |
| 22.87–27.29 | core stall (Mutter query cap 3 s, CPU saturated by extra spawns) |
| 30.93 | helper starts BT; 33.45 adapter up |
| 35.81 / 36.65 | paging / phone connected (reconnect loop 1 s sleep) |
| 36.8–37.3 | iAP2, MFi, session start |
| 38.75 | phone on Wi-Fi |
| 38.82–41.42 | **full pair-setup every boot (2.6 s)**: CarPlay identity/pairings in RAM (`/root/.config/LIVI/cp/`) |
| 41.5–42.4 | pair-verify, auth-setup, RECORD/SETUP |
| 44.37 | video layer init (≈ first picture) |

Also on the path: gst-host codec probe runs to its 10 s timeout (40.18), `livi-helperd
--wifi-ap-status`, `gst-device-monitor`, a wireplumber `systemctl` restart that is ignored;
`loglevel=8` console scrolling ≈ 4.6 ms per kernel line on the hidden page (~0.6 s CPU);
1 s stick grace on boots without a stick.

## Ranked changes (estimates)

Safe now (scripts/config/image): 1. CarPlay-first autostart order (bt, i2c, D-Bus, bluetoothd,
Avahi, config waiting only for `/carry/hostapd.conf`, livi; audio/PipeWire/media after, niced):
5–7 s. 2. Replace the 0.5 s settles with readiness checks: 1–2.5 s. 4. `loglevel=4` (+ lpj):
0.6–0.7 s. 5. MCU ready in the background (same gate and bytes): ~0.6–1.2 s. 6. Stick grace to one
check: ~0.75–1 s without a stick. 7. `LIVI_DONGLE=0`, matching Wi-Fi channel/width in config,
ship `99-livi-hfp.conf`: ~0.3–1 s CPU. 8. Nice the UI and PipeWire.

Needs the user's decision: 3. Persist `root/.config/LIVI/cp/{identity,pairings}.json` in the NAND
state (per-unit private key, same class as the BlueZ link keys): pair-verify instead of
pair-setup, ~2.6 s.

LIVI fork (P2000 switches): 9. Core start slimming (skip Mutter query under
`LIVI_NO_COMPOSITOR`, spawn helper first, no `wifi_ap::follow` with an external AP, defer codec
probe and device monitor): 3–6 s. 10. Page as soon as the adapter is up: 1–2 s. 11. rfkill off the
async worker. 12. Baked GStreamer registry: ~1 s to picture.

Kernel/init (care): bt group + i2c-dev built in with rtl8761b as EXTRA_FIRMWARE (~1–1.5 s, size
limit), autostart before the state mount (~1 s), async USB probe (~0.6 s), BBT from stock-bbt,
kernel compression (measure U-Boot + decompress first by filming ACC-on → splash).

Projected after 1–3, 9–10: first picture ≈ 20 s kernel time (≈ 21–23 s from power-on).

Measurements to add: collect `/run/p2000-autostart.status` (per-step uptime), hostapd.log in init's
namespace, UI log, gst-host.log, bluetoothd.log; `/proc/*/stat` start times after CarPlay is up;
one uptime line per daemon in `openp2000-services`/`openp2000-carplay`; monotonic stamps in the core log.

## Startup changes (offline)

Changed 2026-12-07. Nothing here has run on the unit yet. The offline tests pass (see Tests below). Savings are the estimates from above and have not been measured.

| # | Change | Where | Expected |
| --- | --- | --- | --- |
| 1 | CarPlay-first order. After the LCD, prep and UI steps: `bt i2c` → `services-bt` (system D-Bus, bluetoothd, Avahi) → config (waits only for the carry and wlan0, not `net_settled`) → keys → livi. Then the `audio` group, then `services-audio` (session bus and PipeWire trio, niced) runs in the background while `media` (hantro) loads. `openp2000-services start bt\|audio` (plain `start` = both, as before). `openp2000-carplay` starts only the bt part if it is missing. It starts the audio part in the background only when the sound card is already loaded (a start by hand). | `initramfs/p2000-autostart`, `rootfs/files/usr/local/sbin/openp2000-services`, `openp2000-carplay` | 5–7 s |
| 2 | The 0.5 s settles are replaced by readiness checks: system/session bus socket, `org.bluez` and `org.freedesktop.Avahi` owned (dbus-send), `pipewire-0` and `pulse/native` sockets, pid alive. All are polled every 0.1 s and bounded. bluetoothd and Avahi start together. Concurrent starts of one part are serialised (flock). `openp2000-carplay`'s fixed 2 s after core's start now ends when core's socket appears (2 s at most). | same | 1–2.5 s (+ up to 2 s in openp2000-carplay) |
| 3 | `root/.config/LIVI/cp/{identity.json,pairings.json,accessory-id}` added to `NAND_STATE_COPY`. Directories are created 0700 in the root and in the flash state. `diag.sh` never reads them, and the tests plant fake ones and check they are not in the dump. | `install/nand-root.sh`, `install/p2000-state` | ~2.6 s (pair-verify instead of pair-setup) |
| 4 | NAND kernel command line: `loglevel=4 lpj=2297856`. 2297856 is this kernel's own calibration on the unit (`Calibrating delay loop... 459.57 BogoMIPS`), and the calibration took 59 ms. The install kernel keeps `loglevel=8`. | `install/nand.fragment`, `install/verify.sh` | 0.6–0.7 s |
| 5 | MCU ready and settings sent in the background. The gate is decided at once, the send keeps the same tool, bytes and order, and the status mark is written when it finishes (at the latest before `done`, via the new `before_done` hook). | `install/p2000-autostart` | 0.6–1.2 s |
| 6 | `NAND_STICK_GRACE_S=0`: one look for a USB mass-storage interface, no 1 s wait. On the unit the stick's interface was there 1.05 s before init. A later stick is the hot-plug stick (diagnostic record, p2000-state save), and its start switches apply at the next start. | `install/nand-root.sh` | ~0.75–1 s without a stick |
| 7 | `LIVI_DONGLE=0`. `carplay-config.sh` writes `wifiType`, `wifiChannel` and `wifiChannelWidth` (HT40±/VHT), plus `country` if `country_code=` is set, from the access point file it already reads. Only those named keys are read, and the passphrase handling is unchanged. `/etc/wireplumber/wireplumber.conf.d/99-livi-hfp.conf` is shipped with livi-core's exact content, together with `LIVI_WIREPLUMBER_ROLES_SHIPPED=1`. | `openp2000-carplay`, `rootfs/outer/carplay-config.sh`, `rootfs/files/etc/wireplumber/...` | 0.3–1 s CPU |
| 8 | UI at nice +5 (BusyBox renice before exec; removed again, see "Rebalanced audio and media"). PipeWire and pipewire-pulse at nice 5: set at launch, and kept afterwards by a top-level `module.rt.args = { nice.level = 5 }` (`pipewire*.conf.d/45-p2000-nice.conf`). Without that file, module-rt would set -11. Wireplumber at 10: set at launch, then every thread is reniced once it runs, because WirePlumber takes no module-rt override. The data threads stay SCHED_FIFO 88/83. | `initramfs/p2000-autostart`, `openp2000-services`, `rootfs/files/etc/pipewire` | CPU share for core |
| 9 | Timing record `/run/p2000-boot-times` in the root, linked from the initramfs `/run`. It gets one `<uptime> autostart <step> <result>` line per status mark, `services <daemon> ready|exited`, and `carplay start/core start/core running`. `diag.sh` adds it to `summary.txt` and `boot-times.txt`. | all of the above, `install/diag.sh` | measurement |

Fork switches set in core's environment (fork 7edd399f and later; core ignores unknown ones): `LIVI_HELPER_FIRST=1 LIVI_WIFI_AP_EXTERNAL=1 LIVI_BT_PAGE_AT_ONCE=1 LIVI_LOG_UPTIME=1 LIVI_AUDIO_DEVICE_MONITOR_DELAY_S=60 LIVI_WIREPLUMBER_ROLES_SHIPPED=1 LIVI_GST_CODECS=<h264 hw+sw only>`. `LIVI_BT_POWER_FIRST` is deliberately not set (measure first).

Risks:
- **Audio timing.** LIVI opens audio per stream at the phone's SETUP (pulsesink/pulsesrc, `livi-audio/src/player.rs`), and it does not retry a pipeline that started while pipewire-pulse was down. The opus prewarm (first media stream, once per process) would park a dead output in that case. PipeWire is up a few seconds after core's start. Today SETUP comes ~15–20 s after core, and with the fork's slimming it could come ~8 s after. Watch `services pipewire-pulse ready` against core's SETUP in the timing record. If it is ever late, load the `audio` group before `livi` or set `LIVI_AUDIO_PREWARM=0`.
- **Session bus.** The session bus is not up at core's start. Only the Mutter display query and `systemctl --user` use it, and both fail soft. The display query now fails at once instead of waiting up to 3 s.
- **wlan0.** livi waits for wlan0 as well as the carry: the accessory id comes from wlan0's address unless `cp/accessory-id` is kept. With the flash state, the first value is kept from then on.
- **Console level.** `loglevel=4` also applies with `p2000-diag.on`: the console then shows warnings and worse. The full log stays in dmesg and the dump.
- **nice override.** The nice levels were checked in the 2026-11-25 root image under QEMU with `CAP_SYS_NICE`: main threads at 5/5/10, data loops still real-time. `check-image.sh` now passes `--cap-add SYS_NICE`, so the check is real. They have not been checked on the unit.

## On the unit (2026-12-07)

- Combined build (kernel 765f648f…, root 7665d956…): boots, but Bluetooth pairing never
  finished and CarPlay did not start. Cause (code): with Bluetooth built in, hci0 existed before
  /init and `load_group` skipped the bt group's remaining modules (rfcomm, AF_ALG). Fixed in
  e188073 (load any missing listed module; rfcomm and AF_ALG built in) with audio started right
  after the Bluetooth services.
- Fixed build (kernel 2cf964ac…, id a9990dce…, root 0b814854…): **user: CarPlay works.** Boot
  timing (`/run/p2000-boot-times`) not yet read.

### Measured on the fixed build (2026-12-07, kernel 2cf964ac…, root 0b814854…)

`/run/p2000-boot-times` + core log (uptime stamps) + `/proc/*/stat`:

| t (s) | Step |
| --- | --- |
| 4.46 | autostart start |
| 5.84 / 6.06 | LCD / UI started (UI niced +5; splash until its first frame) |
| 6.10 | bt built in |
| 7.54–12.20 | services-bt (system D-Bus 9.04, bluetoothd 11.89, Avahi 12.18): 4.7 s under load |
| 12.17 | hostapd (access point) |
| 12.82 | config written; 13.66 audio modules loaded (background) |
| 13.76–18.91 | PipeWire trio starting (pipewire 4.3 s, pipewire-pulse 5.8 s, wireplumber 1.5 s CPU in total) |
| 15.23 | keys ok (2.4 s after config: CPU contention) |
| 16.78 | livi-core exec; first log line 19.55 |
| 20.42 | helper exec |
| **20.59 → 27.37** | **core logs nothing (stall, under investigation)** |
| 22.5–25.1 | media (hantro) modules |
| 27.74 | helper lines appear: MFi, BlueZ profile, adapter up, `_airplay._tcp` |
| 28.09 / 29.12 | paging |
| 30.79 | phone connected (BT) |
| 31.6 | active session |
| 33.65–33.81 | **pair-verify only** (identity kept in NAND: no pair-setup) |
| 34.83 | RECORD |
| 37.16 | SETUP screen (1.7 s after the iAP tunnel) |
| ~37.5 | first picture (arkfb layer up) |

First picture ≈ 37.5 s (was ≈ 44.4 s). Remaining: CPU contention 13–27 s (PipeWire start now
overlaps the CarPlay start; user also sees the splash longer) and the 6.8 s core stall.

### Rebalanced audio and media (offline)

Built and checked offline only; not yet on the unit.

- **UI at normal priority.** `ui_start` in `initramfs/p2000-autostart` no longer renices the
  UI +5, so its first frame does not wait behind the start-up. PipeWire, pipewire-pulse and
  WirePlumber keep their nice levels (`openp2000-services`).
- **PipeWire after core's helper.** The sound card's modules still load in the background right
  after `services-bt`. `openp2000-services start audio` now waits until core's log
  (`$ROOT/tmp/livi-core.log`, which is `/tmp/livi-core.log` inside the root) has the helper's
  `[helperd] adapter … up` or `published _airplay._tcp` line, whichever comes first. Fallbacks:
  `livi started` + 8 s, and 20 s after `services-bt` at most. Without LIVI (no carry once the
  network start has finished, or `livi not started`/`failed`) it starts at once. The waits use
  one quiet `grep -E` every 0.3 s. Nothing from the log is printed or recorded.
- **Decoder after the phone's Bluetooth connect.** The `media` (hantro) group loads in the
  background once the log has `phone connected` or `active session`, or 3 s after
  `reconnect: paging`, and 12 s after `livi started` at most. Without LIVI it loads at once.
  `done` still waits for it, and a failed load still counts.
- **Records.** New status and timing lines are `autostart audio-wait <reason> after X s` and
  `autostart media-wait <reason> after X s`. Reasons are `helper up`, `livi + 8.0 s`,
  `cap 20.0 s`, `phone connected`, `paging + 3.0 s`, `cap 12.0 s` and `no livi`. X counts from
  `services-bt` for audio and from `livi started` for media. They contain no addresses.
- **Core environment** (`openp2000-carplay`). `TOKIO_WORKER_THREADS=2` gives two tokio workers,
  so one blocking step no longer stalls core's only worker; the helper inherits it through
  `sudo -E`. `LIVI_UPDATE=0` turns off the fork's update checker; cores without that switch
  ignore it. `rootfs/check-inside.sh` checks both.

Expected effect, from the timings above (to be measured): the PipeWire trio's ~7 s of CPU moves
from 13.8–18.9 s to after the helper's adapter/Avahi lines (~27.7 s), when core waits on the
phone. The hantro load moves from 22.5–25.1 s (inside the core stall) to after the phone's
connect (~30.8 s), still ~6 s before the first video SETUP (37.2 s). Audio SETUP came at 37.9 s,
so PipeWire has ~10 s to start, and the 20 s cap after `services-bt` (~32 s) bounds it anyway.
`services-bt`, keys, core's start and the helper should get the single core sooner, and the
UI's first frame should come earlier. The two tokio workers should shorten or split the 6.8 s
core stall if it is a blocked worker. If audio comes after the first stream, the 8 s and 20 s
limits (`AUDIO_AFTER_LIVI`, `AUDIO_CAP` in tenths of a second) are the ones to lower.
- Build kernel f1b6447f… / root a659c5d2… (fork 33249aa4, rebalanced boot): **user: works, a bit
  faster, but the CarPlay connection is hit and miss.** Not yet measured (no SSH). Check next time
  over SSH: core log paging reasons ("not known to BlueZ yet" / "no link-local address"), helper
  start without sudo, reconnect attempts and backoff, phone Wi-Fi join, `/run/p2000-boot-times`.

### Measured on the all-built-in build (2026-12-08, kernel 477dec74…, root f652fd88…)

**User: everything works, faster, still a bit slow.** One cold start, read over SSH
(`/run/p2000-boot-times`, `dmesg`, core log with uptime stamps, `/proc/*/stat` start ticks):

| t (s) | Step |
| --- | --- |
| 0.10 → 0.48 | gap in the kernel log between squashfs and PF_ALG (initcalls; jitterentropy's start-up test is the likely one: built in since BT=y selects ECDH → RNG_DEFAULT → DRBG → JITTERENTROPY) [I] |
| 0.62 → 0.96 | NAND bad-block scan (RAM table) |
| 0.98 → 1.65 | two musb probes, each a 0.33 s controller reset and VBUS power cycle, synchronous |
| 1.69 → 2.64 | UBI attach of mtd6 (688 PEBs scanned) |
| 3.85 → 4.16 | UBIFS recovery of p2000-state (every boot: power is cut, never unmounted) |
| 4.47 | autostart start |
| 5.70 / 5.96 | LCD / UI started |
| 6.03 / 6.12 | bt / i2c built in |
| 8.16 → 13.38 | services-bt (system D-Bus 10.20, bluetoothd 13.27, Avahi 13.37) |
| 13.79 → 15.89 | config written → **keys ok: 2.1 s, the key listener restarted for nothing (below)** |
| 16.38 | **`services audio start`: PipeWire started by openp2000-carplay itself (below)** |
| 16.47 → 19.47 | livi-core exec → first log line (with PipeWire 16.6, WirePlumber 19.0, pipewire-pulse 19.3 starting) |
| 21.49 / 21.47 | helper / gst-host exec |
| 24.44 | helper's first line (MFi) |
| 27.09 / 27.79 | adapter up / `_airplay._tcp` published |
| 27.97 → 28.96 | paging → phone connected (1 s) |
| 30.14 | CarPlayStartSession sent |
| 31.79 | phone's control connection over Wi-Fi |
| 34.29 | SETUP screen |
| 35.18 | first picture (`layer=4: show window`) |
| 44.60 | first media audio |

First picture **≈ 35.2 s** (37.5 s on f1b6447f, 44.4 s at the start). The phone part (paging →
picture, 7.2 s) is mostly the phone's. The rest of the CarPlay path is CPU-bound on the single
core.

Causes found:

1. **PipeWire started with core.** `openp2000-carplay` starts `openp2000-services start audio`
   itself when `/proc/asound/cards` lists SDDAC, meant for a start by hand. With the sound card
   built into the kernel it is always listed, so the trio started at 16.4 s, together with core
   and the helper. That bypassed the autostart's "PipeWire after the helper" wait (its own
   `audio-wait helper up` at 27.6 s found it running). pipewire-pulse alone was ready only at
   25.6 s. Fix: `openp2000-carplay` leaves audio to the autostart while the timing record has
   `autostart start` without `autostart done`. Root only; no kernel change needed for this one.
2. **Key listener restarted at every boot (2 s before core).** `p2000-mculisten` splits its
   `map=` argument in place (each `,` becomes a NUL), so `/proc/<pid>/cmdline` shows the map as
   separate arguments. `carplay-outer.sh keys` compared only the first one with the full map,
   always found a difference, and ran kill, 1 s, start, 1 s. Fix: join the arguments after
   `map=` again before comparing. This runs in the initramfs, so it needs a kernel build.
3. **GStreamer registry rebuilt at every boot.** `~/.cache/gstreamer-1.0/registry.armv8l.bin` is
   in the RAM overlay. livi-gst-host (21.5 s) rescans all 39 plugins next to the helper, and the
   device monitor does it again later. It cannot be made in a container: v4l2codecs registers
   `v4l2slh264dec` only where the decoder exists. Fix: `rootfs-nand/build.sh GST_REGISTRY=<file>`
   ships one copied read-only off the unit (171106 B, sha256 2e9879b5…, made by root f652fd88…).
   The build refuses a file without `v4l2slh264dec` or one naming a plugin that is not in the
   trimmed root. GStreamer rescans any plugin whose size or time differs, so a stale file costs
   no more than today.

Not changed (kernel; each needs care or a measurement first):
- **Async musb probe** (`driver_async_probe=…,musb-ark`): ~0.6 s off the root mount. But init
  takes one look for a stick at start (`NAND_STICK_GRACE_S=0`), and a later USB bus could miss
  an update stick. Needs a stick test.
- **Jitterentropy start-up test** (~0.38 s, inferred): it cannot be a module while BT is built
  in. Moving its registration to a worker would need a kernel patch. Measure first with
  `initcall_debug`: the log buffer is 128 KiB, enough, and the console level hides the lines.
- **BBT from `stock-bbt`** instead of the scan (0.35 s): reading the vendor's table format; not
  started.
- **UBIFS recovery of p2000-state** (0.3 s): needs a clean unmount on ACC off (MCU power
  signal); not started.

### Measured on the speed build (2026-12-08, kernel abd353de…, root 1f2261b5…)

One cold start, read over SSH. Previous build (35.2 s) in brackets.

| t (s) | Step |
| --- | --- |
| 13.62 | services-bt ok (13.40) |
| 13.97 | keys ok, 0.07 s after config (15.89, 2.1 s): listener kept, started by init at 2.88 s |
| 14.43 | livi-core exec (16.47) |
| 16.60 / 16.92 | first log line / helper started (19.47 / 19.99) |
| 20.63 | helper MFi (24.44) |
| 22.69 / 23.44 | adapter up / `_airplay._tcp` published (27.09 / 27.79) |
| 23.23 → 25.00 | PipeWire trio, after `audio-wait helper up` (was 16.4 → 26.0, alongside core) |
| 25.12 | phone connected (28.96) |
| 26.42 | CarPlayStartSession (30.14) |
| 28.06 | control connection (31.79) |
| 28.81 | SETUP screen (34.29) |
| **29.71** | **first picture** (`layer=4: init display`) (35.18) |

First picture **≈ 29.7 s, 5.5 s sooner.** The registry ships in the lower layer and was not
rewritten: `/r/rw/upper/root/.cache` is absent. The sound card's first stream configures the
DAC at 24.7 s. The UI start (5.85 → 6.08) is unchanged. What remains: services-bt (8.2 →
13.6 s, under load from the UI start and init's network), core's start (14.4 → 16.6) and the
helper's (16.9 → 22.7), then the phone (~7 s).
