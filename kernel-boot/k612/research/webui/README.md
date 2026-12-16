# OpenP2000 web page at http://openp2000.local (design and prototype, 2026-12-07)

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

This is the design note for OpenP2000's web interface: a small page served by the unit on its
own access point, for status, settings and the equalizer. The code is in
`kernel-boot/k612/webui/`.

Offline work only: **nothing here has run on the unit**, nothing was sent to it.
Labels: **[V]** verified here (file:line, build, test), **[I]** inference, **[U]** unknown
until the unit or a phone shows it.

Prototype: `kernel-boot/k612/webui/` (server, page, mocks, tests, armv7 build).
EQ backend: `research/dsp-eq/README.md` (the `openp2000-dsp` tool, designed in parallel).

## 0. Result

| | |
| --- | --- |
| Server | **One static C binary, `openp2000-webui`**: one process, one `poll()` loop, no threads, one request per connection, at most 6 clients, the page compiled in. armv7 musl static, stripped: **112,044 bytes** (text 110,002, data 924, bss 78,004, of which the page is 41.7 KB) [V `build-armv7.sh`] |
| Cost | **Zero wake-ups and zero CPU while nobody looks** (no timer when the listener is bound and mDNS is off) [V host: 0.00 s CPU in 3 s idle]. Unit data is read only per request; the page polls every 3 s only while it is visible. Idle RSS on the unit **≈150-250 KiB** [I: static musl, no heap at rest; host macOS build 1.8 MiB includes dyld; under qemu-user only qemu's RSS is visible]. Runs `SCHED_IDLE` + nice 19, `RLIMIT_DATA` 8 MiB |
| Name | **`openp2000.local` already resolves on the unit's AP** [I, to check on the unit]: the root runs avahi-daemon with `host-name=openp2000`, `publish-addresses=yes`, `allow-interfaces=wlan0` (`rootfs/files/etc/avahi/avahi-daemon.conf:6-25`), started by `openp2000-services` for CarPlay Bonjour. No new daemon. The binary has a 1-record mDNS responder built in (`--mdns`, off by default) for a root without avahi. `http://192.168.43.1` always works |
| Security | Bound to the AP address only; Host-header guard (DNS rebinding); **pairing code** (6 digits, new each start, shown on the unit screen) → HttpOnly SameSite=Strict session cookie; CSRF token + JSON content type + Origin check on every POST; lockout after 5 wrong codes; logs filtered (lines naming a secret withheld, MACs masked); no secret is ever read (no `/carry`, no `ssh/`, no hostapd.conf); **read-only unless the write switch is on**; strict CSP (hashes, no `unsafe-inline`, no external origin) |
| Unit data | versions, uptime, CPU %, load, memory, top processes (RSS/CPU), temperatures (none: `CONFIG_THERMAL` off), Wi-Fi clients (ARP on wlan0), Bluetooth links, CarPlay session/now playing/known phones (livi-core welcome, read-only), MCU signals (ACC, reverse MCU+GPIO, headlights, MCU version, from `/var/log/mcu.log`), autostart steps, file systems (flash state UBIFS, root, tmpfs), UBI health (bad PEBs, max erase count, corrupted volumes), 10 logs |
| EQ | `openp2000-dsp --json get/set/save/reset` as the backend (16 MCU peaking bands, ±12 dB in ⅔ dB steps, **no preamp**); prototype mock follows its contract (`research/dsp-eq/README.md` 2.3) |
| Auto-tune | **Feasible as a broad tonal correction (60 Hz-10 kHz, one seat), not more.** Plain-http pages get no microphone: use (A) a recording made with the phone's recorder app and uploaded, (B) the unit's own call microphone, or (C) a laptop through the existing SSH tunnel (`localhost` is a secure context). Self-signed HTTPS (D) is possible but costly and unverified on iOS. Simulated cabin: 3.5 → 0.6 dB rms deviation, still 0.6 after packing into the 16 MCU slots with ⅔ dB steps [V `tests/test_tune.mjs`]. `main` already has a measured-tested pipeline (`main:audio/dsp/autotune.mjs`, sweep deconvolution, L/R plan, verify step): **reuse it for the product** (6.4) |
| Tests | host: 21 server tests + 12 analysis tests, all pass [V `make test`]; armv7 binary served the page, pairing, status, logs and the DSP exec path under qemu-user in the `p2000-aec3-pwtest:0.1` (arm/v7) image [V] |
| Start | late and idle: after the autostart's `done`, +30 s, only if `/etc/openp2000/webui.enable` and no `p2000-webui.off` on the stick (section 7) |

## 1. Constraints that shaped it

- ARK1668: one Cortex-A5, ~174 MiB RAM, CarPlay H.264 + audio + calls must never stutter;
  **startup is the top priority** (memory note: startup time and CarPlay video first).
- Root is read-only squashfs, RAM tmpfs elsewhere; the UI and the autostart run **outside** the
  root (initramfs namespace, root at `/newroot`) [V `initramfs/p2000-autostart:114-121`].
- Kernel 6.12 config: `CONFIG_CGROUPS` off, `CONFIG_THERMAL` off, `CONFIG_HWMON` off,
  `CONFIG_IP_MULTICAST=y`, `CONFIG_IPV6=y` [V `kernel-boot/build/k612/install/config`]. So no
  cgroup CPU/memory limits; priority and rlimits only; no temperature source.
- livi-core's state socket accepts only clients of its own uid (root) and needs a
  `hello` with protocol 11 first [V `.local/mrlivi/native/crates/livi-core/src/server.rs:302-328`,
  `livi-core-proto/src/lib.rs:17`].
- The MCU listener writes car signals to the UI's key FIFO, which has **one reader** (the UI);
  a second reader would steal lines. The listener also logs every decoded frame to
  `/var/log/mcu.log` [V `kernel-boot/k419/tools/mculisten.c:13-16,193-197`] — that log is the
  web page's source.

## 2. Server choice

| Option | Size / RAM | CPU per request | Verdict |
| --- | --- | --- | --- |
| **C, one `poll()` loop, page compiled in (chosen)** | 112 KB static musl; RSS ≈ 150-250 KiB [I] | one process, file reads only; no fork except the DSP tool | matches the repo's other unit tools (`p2000-mculisten`, `p2000-mcu-ready`, `main`'s `p2000-dspd`); builds in the existing `p2000-dropbear-musl` image |
| Rust (std, no tokio) | ~300-600 KB static [I] | same | fine, but no armv7-musl Rust target is installed in any local image (`mrlivi-builder` has no default toolchain) [V]; no gain for ~1,000 lines |
| busybox httpd + shell CGI | httpd tiny, but **fork + sh + cat/grep per request** | tens of processes per status poll on one A5 [I] | rejected: a 3 s poll would spawn ~20 processes/s; also busybox httpd's applet set on the unit is unknown |
| lighttpd/nginx | 0.5-1.5 MB + config | low | rejected: size, config surface, still needs CGI/FastCGI for data |
| `main`'s `p2000-dspd` as is | small | low | written for the stock firmware (RAM files, vendor bridge, OTA); its **auto-tune page and model are the parts to reuse** (6.4), not the daemon |

Budgets (to confirm on the unit): binary ≤ 150 KB; idle RSS ≤ 512 KiB; idle CPU 0 (no wake-ups);
a status request ≤ 10 ms CPU [I] (≈40 small file reads plus a `/proc` scan of ~70 PIDs and one
livi-core welcome, cached 3 s); response ≈ 6-8 KB JSON; page 41.7 KB once per visit.

Implementation limits (all enforced, all tested): header ≤ 4 KiB, body ≤ 8 KiB, no chunked bodies,
5 s per request (slow clients get 408 and cannot block others), 6 concurrent connections, DSP tool
6 s deadline and 32 KiB output cap, livi-core 0.8 s budget and 1 MiB welcome cap.

## 3. Name resolution: `openp2000.local`

| Option | Works on | Cost | Verdict |
| --- | --- | --- | --- |
| **avahi-daemon (already running)** | iOS, macOS, Android ≥ 12 [I], Windows 10+, Linux with nss-mdns | none: already started for CarPlay Bonjour, `host-name=openp2000`, `publish-addresses=yes`, wlan0 only; `carplay-outer.sh:42` sets `hostname openp2000` too | **use it**; verify with `dns-sd -G v4 openp2000.local` from the Mac on the AP [U] |
| Built-in responder (`--mdns openp2000 --mdns-if wlan0`) | same | +2 KB code, one UDP socket, a 1 s tick while enabled | fallback for a root without avahi (e.g. a future trim, or wired-only CarPlay). Answers A only, on wlan0 only (`IP_PKTINFO`), QM multicast, QU unicast and legacy unicast (id echoed, TTL 10); announces twice. Same design as the fork's `livi-mdns` (`native/crates/livi-mdns`, used only by the LIVI Link dongle firmware). **Never run both**: identical records do not conflict (RFC 6762 §9) but double the traffic |
| udhcpd `opt dns 192.168.43.1` + a tiny DNS server | **not for `.local`**: Apple systems send `.local` only to mDNS (RFC 6762 §3); a phone on a Wi-Fi without internet keeps cellular as primary and asks the cellular DNS for other names [I] | a DNS server, and a change to the per-unit `udhcpd.conf` in the carry archive (private provisioning input) | rejected |
| IP literal `http://192.168.43.1` | everything | none | always shown as the fallback (and as a QR code on the unit screen, later) |

## 4. Security

Threat model: the AP is WPA2 (passphrase per unit), but every device that joins can reach the
server: the driver's CarPlay phone (any app with Local Network permission), passengers'
phones, the SSH laptop. A web page in a browser on such a device may also be hostile (CSRF,
DNS rebinding).

1. **Bind**: the AP address only (`--listen 192.168.43.1:80`), retried every 5 s until wlan0 has
   it. Not on loopback, not on any future USB network. (The CarPlay session itself uses wlan0 too;
   the page shares the link, so polling stops when the page is hidden.)
2. **Pairing**: at each start the server draws a uniform 6-digit code from `/dev/urandom`, writes it
   to `/run/openp2000-webui/pair-code` (dir 0700, file 0600, `O_NOFOLLOW`) [V test]. The UI shows it
   (fork patch: Settings > Developer > Web access, reading that file — the UI runs outside the root
   like the server, so the path is shared); SSH users can `cat` it. `POST /api/pair {"code"}` →
   session cookie `omsid` (128-bit, HttpOnly, SameSite=Strict, 8 h idle), plus a 128-bit CSRF
   token in the JSON. 4 sessions max (least recently used evicted), all in RAM: a restart unpairs
   everyone. 5 wrong codes → 30 s lockout, doubling per further miss up to 15 min, for everyone
   (the right code waits too) [V test]. 10⁶ codes at ≤ 5 tries/min: ~70 days mean to guess, and the
   code changes every boot.
3. **Every POST**: `Content-Type: application/json` (so no HTML form can post), the `X-CSRF-Token`
   header equal to the session's token, an `Origin` (when sent) equal to `http(s)://<Host>`, a body
   that is exactly one JSON object [V tests].
4. **Host guard**: `Host` must be `openp2000.local`, `openp2000`, the listen address or a `--host`
   name, else 421 — a rebinding page on `evil.example` gets nothing [V test].
5. **Read-only by default**: EQ changes, saves, resets and test signals need the write switch
   (`--write`, set by the autostart from `/etc/openp2000/webui-write.enable` in the root image or
   `p2000-webui-write.enable` on the stick); without it they return 403 and the page greys them out
   [V test]. Nothing in the API reboots, installs, uploads files or runs a command named by the
   request: the DSP tool and the test-signal helper get **server-built argv only** (signal from an
   enum; level clamped to -50..-10 dBFS; 1-30 s) and the EQ JSON goes to the tool's **stdin**, where
   the tool validates every field before any I/O (`research/dsp-eq` 2.4).
6. **No secrets in pages**: the server never opens `/carry`, `ssh/`, keys, seeds, hostapd.conf or
   udhcpd.conf. Logs come from an allowlist of 10 files; any line containing passphrase, psk,
   password, secret, private, seed, credential, authorized_keys, wpa_key or pmk is replaced by
   `[line withheld]` (counted in the reply), MAC addresses are masked to the last two bytes (as
   `openp2000-carplay logs` does) [V test: the mock net.log's passphrase line is withheld]. The page
   contains no data; the pairing code is never in a page.
7. **Headers**: CSP `default-src 'none'; script-src 'sha256-…'; style-src 'sha256-…';
   connect-src 'self'; …; frame-ancestors 'none'` (hashes computed at build time by
   `tools/mkassets.py`, which also refuses inline handlers, `style=` attributes and external URLs),
   `X-Frame-Options: DENY`, `nosniff`, `no-referrer`, `Cache-Control: no-store`,
   `Permissions-Policy: microphone=(self)`.
8. **Code risk**: a network-facing C program running as root (it must: core's socket and
   `openp2000-dsp` are root-only). Mitigations: fixed buffers, a single parser path, no `%`-decoding
   (paths with `%` or `..` are refused), a 300-request fuzz test that must leave the server alive
   [V]. Phase 2: privilege separation — the network child as `nobody` in an empty chroot, the
   parent (root) answering only fixed queries over a socketpair.
9. **Plain HTTP** on WPA2: the session cookie travels in clear on the WPA2 link (per-station
   encryption keys; a station that knows the passphrase and saw the handshake could decrypt
   another station's traffic [I]). Acceptable for read-only data and EQ settings; it is one more
   reason the write switch is off by default.

## 5. API (JSON; `/api/info` and `/api/pair` need no session)

| Method, path | Source (read-only unless noted) | Notes |
| --- | --- | --- |
| `GET /` | compiled-in page | no data inside |
| `GET /api/info` | — | `{"name","version","paired","write"[,"csrf"]}` |
| `POST /api/pair` `{"code"}` | — | 200 + cookie + `{"csrf","write"}`, 403 wrong, 429 `{"retry_s"}` |
| `POST /api/logout` | — | drops the session |
| `GET /api/status` | `/proc/{uptime,loadavg,stat,meminfo,mounts,version,net/arp,<pid>/stat}`, `/sys/class/{thermal,ubi,bluetooth}`, `statvfs` on `/r/state`, `/newroot`, `/tmp`, `/run`; `/etc/p2000-kernel-id`, `/newroot/etc/p2000-root`, `/run/p2000-root.src`, `/run/p2000-net.status`, `/run/p2000-autostart.status`, tail of `/var/log/mcu.log`; **livi-core**: one `hello` → `welcome`, pruned to `sessions`, `front`, `nowPlaying` (no artwork), `devices`, `mfi` (config and telemetry dropped), cached 3 s | one object: `carplay`, `uptime_s`, `versions`, `cpu` (busy % since the previous request), `memory_kib`, `temperatures`, `storage`, `ubi`, `wifi`, `bluetooth`, `mcu`, `autostart`, `processes` |
| `GET /api/logs` | — | the allowlist: autostart, kernel (`/dev/kmsg`, non-blocking), net, mcu, hostapd, dropbear, ui (`/tmp/openp2000-ui/log`), core (`/newroot/tmp/livi-core.log`), keys, webui |
| `GET /api/logs/<name>?lines=N` | last 64 KiB, ≤ 1000 lines | filtered (4.6) |
| `GET /api/dsp` | `openp2000-dsp --json get` | `{enabled, saved, applied, default, limits}` |
| `POST /api/dsp/eq` (write) | `openp2000-dsp --json set`, body on stdin | `{"eq":{"bands":[16]},"apply":true}` or partial `{"bands":[{"index",…}],"apply":true}`; applying also saves |
| `POST /api/dsp/save` (write) | `openp2000-dsp --json save` | writes nothing (applying already saved) |
| `POST /api/dsp/reset` (write) | `openp2000-dsp --json reset --apply` | flat now, sent and saved |
| `POST /api/dsp/test` (write) | test-signal helper `--json pink\|sweep\|lrsweep\|stop --level-dbfs N --seconds N [--record]` | clamped server-side (4.5); `"record":true` only with `lrsweep` (6.5) |
| `GET /api/dsp/recording` | `<run>/openp2000-testsignal.wav`, ≤ 1 MiB | the unit microphone's recording of the last `lrsweep` with `record`; 404 until complete (6.5) |
| `GET`/`POST /api/driving-side` `{"side":"lhd"\|"rhd"\|"default"}` | `/newroot/var/lib/openp2000/ui-settings.conf`: rewrites only its `hand=` line (read, other lines kept, `.new` + rename, ≤ 1024 bytes) | for the next start; no write switch needed (as the Wi-Fi country); `../carplay-hand-and-button-20261216.md` |
| `GET`/`POST /api/carplay-brand` `{"label"}`, `{"icons":{"120","180","256"}}` (base64 PNG) or `{"reset":true}` | `/newroot/var/lib/openp2000/carplay-label.conf`, `carplay-icon-{120,180,256}.png` | body up to 100 KiB on this route only (8 KiB elsewhere); each picture's PNG header and size checked, ≤ 24 KB, not decoded; same note |

Tool exit codes map to HTTP: 0→200, 2 (refused input)→400, 3 (no transmit gate)→501, 6 (busy,
rate limited)→429, others→500, always with the tool's own JSON; tool missing→503, hung→504,
no valid JSON→502 [V tests]. The server never sends anything to core but the hello: no actions,
no inputs, no subscriptions.

Cost note: livi-core logs `[core] openp2000-webui connected` for every connection; with the 3 s
cache and a visible page that is ~1 line per 3 s in `/newroot/tmp/livi-core.log` (tmpfs, ~50 KB per
hour of viewing) [I]. If that matters, keep one connection open while a page is visible (read and
discard patches) or raise the cache to 10 s.

## 6. EQ backend and auto-tune

### 6.1 Backend contract (from `research/dsp-eq/README.md` 2.3, adopted)

`openp2000-dsp [--json] COMMAND`, one JSON object on stdout, root only, installed as
`/run/p2000-modules/bin/openp2000-dsp` (reachable from outside the root, where the server runs).
The EQ is the MCU's: **16 peaking bands, frequency 31-18000 Hz, Q index 1-295 (Q 24…0.40), gain
index 0-36 (±12 dB in ⅔ dB steps), no shelves, no preamp, one EQ for both channels**; every apply is
persistent in the MCU EEPROM by itself; the tool waits 250 ms before each send (the byte budget of the
design was not built). What is implemented: `research/webui-integration.md`, "The web equaliser". The
web page only ever calls `get`, `set` (stdin), `save`, `reset --apply`. `mock/openp2000-dsp`
implements that subset with the same validation and exit codes (no I/O). The tool interface is
the pluggable seam: a SoC-side EQ (PipeWire filter-chain) could later answer the same JSON.

### 6.2 What "auto-tune" can honestly do here

Pink-noise RTA or a log sweep, measured at the listening position, power-averaged over 3-5
positions ~20-30 cm apart, compared with a target (flat, or a car curve: +4 dB below ~110 Hz,
-1 dB/oct above 1 kHz to -4 dB), corrected with a few **cut-biased** peaking filters (boost counts
half, combined boost ≤ +2 dB because there is no preamp; cut ≤ 9 dB; Q 0.7-4; 60 Hz-10 kHz only;
bands without 10 dB over the noise floor ignored), then packed into the 16 MCU slots and quantised
to ⅔ dB. The active EQ is in the measured path (the DSP is after the DAC), so its predicted response
is subtracted from the measurement before fitting.

Limits:

- **One seat, tonal balance only.** No time alignment, crossover, per-channel EQ, phase, or
  subwoofer level: the MCU path has none of them (`research/dsp-eq` 1.5). Expect to flatten
  broad 3-8 dB bumps (boom around 80-120 Hz, a 2-4 kHz glare); a predicted 3 dB → ~1 dB rms.
- **Microphone**: phone MEMS microphones are uncalibrated and roll off below ~80-100 Hz and above
  ~12-16 kHz [I]; iOS applies voice processing unless `echoCancellation/noiseSuppression/
  autoGainControl:false` are honoured [U on iOS Safari]; recorder apps may apply their own processing.
  `main` trusts a phone recording to 16 kHz and the unit microphone to 7 kHz.
- **CarPlay**: while the phone projects CarPlay, iOS may route its microphone to the car
  [U]; measure with CarPlay audio paused, ideally with a phone that is not the CarPlay phone.
- **Level**: the test signal's acoustic level depends on the car volume (MCU/amplifier, after the
  DAC). The signal is fixed and quiet (-20 dBFS default, never above -10), the user sets the
  volume first.
- **Verify, don't trust**: after applying, measure again (`main`'s `verifyTune` does this and
  refits once). Apply does not save; "Keep for start-up" saves.

### 6.3 The microphone problem (getUserMedia needs a secure context)

`http://openp2000.local` is not a secure context, so browsers give it no live microphone
(localhost is the exception). Options:

| | Flow | Works on | Unit cost | Verdict |
| --- | --- | --- | --- | --- |
| **A** | page asks the unit to play the signal; the user records with the phone's recorder (or camera) app, then picks the file in the page (`<input type=file>` works over http); decoded with `decodeAudioData`, analysed in the browser | any phone [I]; m4a/AAC decode in Safari [I], `.mov` audio [U] | none (playback only) | **default** (prototype: "Play pink noise" + "Add a recording") |
| **B** | the unit records with its own (call) microphone while it plays (`arecord` on the 48 kHz `ark_adc` capture, mic on the left channel, `research/call-mic-sharp.md:13-16`) and returns the capture | no phone needed | a capture during playback, only while tuning | **also offer**; mic fixed near the headliner, voice-band response unknown, trust to ~7 kHz (`main`) |
| **C** | laptop: `ssh -L 8080:192.168.43.1:80` (existing operator access), browse `http://localhost:8080` → secure context → live mic with the laptop's microphone | macOS/Windows/Linux laptops | none | **power users**; the server accepts `Host: localhost` only with `--host localhost` (add it in the autostart line when wanted) |
| **D** | self-signed HTTPS on 443 with a per-unit key generated at first start (kept in the flash state, never in an image) | Chrome/Android after clicking through [I]; **iOS Safari after "visit this website": live mic unverified [U]**; a per-unit CA profile installed and trusted in iOS settings works [I] but is a heavy user procedure | TLS library (BearSSL ≈ +60-100 KB [I]), ECDHE handshakes on the A5, cert warnings, key management | only if live phone measurement is demanded **and** verified on an iPhone first |
| **E** | Android Chrome flag `unsafely-treat-insecure-origin-as-secure` | Android only | none | document, don't rely on |

The prototype's page detects `window.isSecureContext` and shows the live button (C) or the
record-and-upload flow (A); `?demo` simulates a cabin for trying the flow on the Mac.

### 6.4 Test signal and what to reuse from `main`

`openp2000-dsp` sends EQ commands only; it plays nothing. Two ways to play the signal:

1. **Recommended (as `main`)**: the browser generates the sweep plan (left only, gap, right only,
   gap, both; `channelSweepPlan`) as a WAV and uploads it; the unit plays it through PipeWire
   (`pw-cat --playback -`, stdin streamed, nothing stored) and, for option B, records at the same
   time and returns the capture. The unit needs no generator and the excitation is exactly what the
   analysis expects. Needs one new streaming endpoint (`POST /api/measure`, `audio/wav` ≤ 4 MiB,
   streamed to the player — not in the prototype).
2. **Prototype stand-in**: a helper `openp2000-testsignal --json pink|sweep|stop --level-dbfs N
   --seconds N` (`mock/openp2000-testsignal`); on the unit it would be a few lines of C writing pink
   noise to `pw-cat --playback`. (Done 2026-12-09 as `src/testsignal.c`, with `pacat`:
   `../webui-integration.md`, last section.)

For the analysis, the prototype's `ui/tune.js` (pink-noise RTA, greedy cut-biased peaking fit,
16-slot packing) is self-contained and tested, but `main` has the better, already-tested
pipeline (`main:` paths are the earlier stock-firmware work, removed from the repository
2026-12-08): `main:audio/dsp/model.mjs` (MCU math, bit-exact for 56 bands), `fit.mjs`,
`autotune.mjs` (Farina sweep, regularised deconvolution, IR window, fractional-octave smoothing,
L/R power average above ~200 Hz and both-channel sum below, `removeActiveEq`, `verifyTune`), and
`main:audio/dsp/web/` (the page, record-and-upload and unit-mic flows). **Product step: serve
those modules from the binary (same CSP-hashed inlining) and drop `tune.js`.**
(Superseded 2026-12-10 by 6.5: the sweep plan and its analysis are ported into `tune.js`
instead, and the unit generates the sweep itself; no upload endpoint was needed.)

### 6.5 Left/right sweep, phone recording and the car microphone (2026-12-10)

Brings back what the earlier stock-firmware page had: per-band editing on the page, and an
auto-tune that plays a sweep on the car's left speakers, then the right, then both, from a
phone recording or with one click through the unit's own microphone.

- **Signal**: `openp2000-testsignal lrsweep`: a 4 s logarithmic sweep 20 Hz-20 kHz (50 ms
  raised-cosine fades) on the left only, 1.5 s silence, the right only, 1.5 s, both, 1 s
  silence; 16 s, -20 dBFS RMS like the other signals. `ui/tune.js` `lrSweep` generates the same
  sweep; `tests/test_tune.mjs` checks the unit's `--pcm lrsweep` samples against it (max
  difference below 2e-4 of full scale).
- **Car microphone** (`--record`, `"record":true`): the helper starts
  `pacat --record --rate=16000 --channels=1` on the root's default input 0.3 s before the
  player, records until the whole signal and 0.5 s more has passed, and renames
  `<run>/openp2000-testsignal.wav.part` to `.wav` only when the signal played to its end
  (≤ 640 KB of samples). Stopped, a call, or a recorder that dies: no file. Any new signal or
  stop removes the old recording. The page polls `GET /api/dsp/recording` after the 16 s,
  parses the WAV itself (no resampling) and analyses it. Which input is the default source on
  the unit, and whether it is the cabin microphone, is **not confirmed on the car**; the page
  uses 80 Hz-7 kHz from it only.
- **Phone recording**: "Play left/right sweep" then "Add a recording" (any format the browser
  decodes); 30 Hz-16 kHz used. The live microphone measurement (secure context only) stays on
  pink noise.
- **Analysis** (`measureLR`, ported from the earlier `autotune.mjs`): the 15 s with the most
  energy are cut out of the recording, deconvolved with the sweep (regularised spectral
  division), the three impulse responses found 5.5 s apart (loudest peak, best of three
  alignments), each windowed (5 ms / 150 ms) into 1/3-octave levels. One curve per position:
  both channels (-6 dB) below 200 Hz, the left/right power average above, blended over an
  octave. Per position the page shows the left/right level difference, the arrival difference
  and a polarity warning (bass of both > 4 dB below the coherent sum). A recording without the
  sweep (peaks < 20 dB over the median) is refused. The fit is the existing `fitEQ`/`packBands`.
- **Band editing**: each of the 16 bands has a gain slider (⅔ dB steps), frequency and Q;
  a change is sent as `{"bands":[{"index":i,…}],"apply":true}` when released, one request at a
  time (the newest waiting change wins; 429 retried after 300 ms); Undo puts back the
  equaliser from before the first change.
- **Checks (offline only)**: `make test`: `test_tune.mjs` 18 (sweep identity with the C
  generator, L/R level 3.00 dB and arrival 1.00 ms recovered from a simulated car, 1 kHz peak
  found and cut, reversed polarity flagged, noise refused, the mock unit's 16 kHz WAV end to
  end), `test_webui.py` 28, `test_testsignal.py` 15 (L/R/both sample layout, recording with a
  fake paced recorder, no file after stop or a failed recorder). `rootfs/test-webui-outside.sh`
  in `p2000-k419:0.3` with `--cap-add SYS_NICE`: all checks pass. armv7 musl build clean with
  `-Werror`. Browser check against `run-mock.sh`: band edit, Undo, Measure with the car →
  Propose → Apply, no horizontal scroll at 375 px. **Nothing of this has run on the unit.**

## 7. Integration on the unit

> **Superseded 2026-12-08** by `research/webui-integration.md`: the server starts from `openp2000-services start web`
> (boot hook in `openp2000-carplay`, on-screen switch), not from the autostart; DSP writes follow
> `--write-file /etc/openp2000/dsp-eq.enable`. The text below is the original proposal.

**Where**: `install/p2000-autostart-nand` wraps `mark()`; add a hook on the `done` step, so the
server starts after LIVI, in the background, never in the critical path (proposed, not applied):

```sh
# research/webui: the web page, late and idle; opt-in by the root image, veto by the stick
WEBUI=$ROOT/usr/lib/openp2000/openp2000-webui
webui_late() {
	[ -e "$STICK/p2000-webui.off" ] && { mark webui "off (p2000-webui.off on the stick)"; return 0; }
	[ -f "$ROOT/etc/openp2000/webui.enable" ] || { mark webui "off (no /etc/openp2000/webui.enable)"; return 0; }
	[ -x "$WEBUI" ] || { mark webui "failed (no $WEBUI)"; return 1; }
	w=; [ -f "$ROOT/etc/openp2000/webui-write.enable" ] || [ -e "$STICK/p2000-webui-write.enable" ] && w=--write
	( sleep 30; exec "$WEBUI" --listen 192.168.43.1:80 --root "$ROOT" $w \
		--dsp "$KMOD_DIR/bin/openp2000-dsp" --tone "$KMOD_DIR/bin/openp2000-testsignal" \
		>> /run/openp2000-webui.log 2>&1 ) &
	mark webui "starts in 30 s${w:+ (write actions on)}"
}
# in mark(): case "$1" in done) webui_late ;; esac   (after the status line is written)
```

- **Binary**: in the NAND root image (`/usr/lib/openp2000/openp2000-webui`, 112 KB; static, so it
  runs from outside the root by path) — not in the initramfs, whose kernel image is size-bound
  (`research/install-kernel-size.md`).
- **Priority**: the binary sets `SCHED_IDLE` itself (runs only when the CPU would idle), nice 19,
  `RLIMIT_DATA` 8 MiB; children (the DSP tool) inherit `SCHED_IDLE` — acceptable, `openp2000-dsp`
  sends ≤ 101 bytes. No cgroups in this kernel. The 30 s delay keeps it off the boot path entirely;
  a CarPlay session start never waits for it.
- **Off switches**: no `/etc/openp2000/webui.enable` in the root (build default off until tested),
  `p2000-webui.off` on the stick, `p2000.autostart=0` (no autostart at all), or kill the process
  (stateless: nothing to clean up but `/run/openp2000-webui/`).
- **Pairing code on screen**: a fork patch in the UI's Developer page reading
  `/run/openp2000-webui/pair-code` (proposed `ui-00xx-web-access`), with the URL and a QR code.
- **No NAND writes**: the server writes only `/run` (tmpfs). EQ persistence is the MCU EEPROM plus
  `openp2000-dsp save` → `/var/lib/openp2000/dsp-eq.conf` (the dsp-eq design adds it to
  `NAND_STATE_COPY`).

## 8. Test plan

Host (done, `cd kernel-boot/k612/webui && make test`):

- `tests/test_webui.py` (21): page self-contained with hashed CSP; unpaired info; Host guard;
  every data endpoint needs pairing; wrong code; cookie flags; status content against the mock
  tree (versions, MAC masking, MCU decode, UBI, artwork and config pruned from core's state,
  exactly one hello with protocol 11 sent to core); log filtering, kmsg formatting, traversal and
  `%` refusal; POST guards (no/wrong CSRF, text/plain, foreign Origin, bad JSON, PUT→405); the
  openp2000-dsp contract through the server (set/refuse/save/reset); test-signal clamping and enum;
  header/body limits and chunked refusal; slow clients don't block (408 after 5 s); 300-request
  fuzz; lockout; read-only mode; random code file modes; core absent/refused/silent within 1.5 s;
  DSP tool missing (503) and hung (504); mDNS legacy unicast answer (id echoed, A, TTL 10; other
  names and AAAA ignored); idle CPU 0.
- `tests/test_tune.mjs` (12): FFT, pink flat ±1.5 dB, known peak measured, biquad model vs
  time-domain filter, fit on a simulated cabin (flat and car targets) within limits, invalid
  bands untouched, flat in → no EQ, graphic fit, power average, 16-slot packing with ⅔ dB steps.
- Mac preview: `./run-mock.sh` → `http://127.0.0.1:8080` (code 123456), `?demo` for auto-tune;
  checked in the browser pane at desktop and 375 px widths.

armv7 (done): `./build-armv7.sh`; the binary ran under qemu-user in `p2000-aec3-pwtest:0.1`
(arm/v7) against the mock tree: page, pairing, status, logs, DSP exec through `/bin/sh`, clamped
test-signal argv [V]. (`SCHED_IDLE` returned ENOSYS under qemu-user only.)

On the unit (each step only with the user's approval, per the standing rule; nothing yet):

1. Copy the binary to `/tmp` over the existing SSH session, start it by hand **read-only** with
   `--listen 192.168.43.1:8081` (not port 80), from outside the root as the autostart would.
2. From the Mac on the AP: `dns-sd -G v4 openp2000.local` (avahi), then the page by name and by IP;
   pair with the code from `/run/openp2000-webui/pair-code`.
3. With a CarPlay session playing video and audio: `top -d 1` for 60 s with the page open and
   polling — webui CPU per poll, livi-core and gst-host unchanged, no audio/video stutter;
   `grep VmRSS /proc/$(pidof openp2000-webui)/status` idle and after 100 polls.
4. Check every status field against the unit (MCU signals while shifting into reverse, UBI numbers
   against `/sys/class/ubi`, Wi-Fi clients against hostapd).
5. Only after `openp2000-dsp` passes its own unit plan: `--write`, `openp2000-dsp --dry-run` first, then
   one gain change from the page, reset.
6. Auto-tune with option A, then B; compare with a REW measurement if one is available.
7. Autostart hook in a NAND root built with `WEBUI=1`; confirm the boot timeline
   (`/run/p2000-autostart.status`) is unchanged up to `done`.

## 9. Files (all new, uncommitted)

| Path | What |
| --- | --- |
| `kernel-boot/k612/webui/src/webui.c` | HTTP, sessions, pairing, guards, routes, main loop |
| `src/status.c`, `src/core.c`, `src/dsp.c`, `src/mdns.c`, `src/util.c` (+ headers) | unit data; livi-core hello/welcome; DSP/test-signal exec; mDNS A responder; strings, JSON scanning, files |
| `ui/index.html`, `ui/tune.js` | the page; auto-tune analysis (pure, node-testable) |
| `tools/mkassets.py` | inlines `tune.js`, CSP hashes, emits `build/assets.h` |
| `mock/mktree.py`, `mock/core.py`, `mock/openp2000-dsp`, `mock/openp2000-testsignal` | mock unit tree, livi-core socket, EQ tool (dsp-eq contract), signal helper |
| `tests/test_webui.py`, `tests/test_tune.mjs` | host tests |
| `Makefile`, `run-mock.sh`, `build-armv7.sh` | host build/test, Mac preview, unit build (`build/` is ignored) |

## 10. Open questions

1. Does avahi actually answer `openp2000.local` A queries on the unit (IPv4 multicast on wlan0 with
   rtw88)? [U] If not, `--mdns` is the fallback.
2. iOS Safari: live `getUserMedia` on a self-signed HTTPS page after the warning bypass; and
   `decodeAudioData` of Voice Memos `.m4a` / camera `.mov` [U].
3. Microphone route while the phone projects CarPlay [U].
4. The unit microphone's frequency response (option B) [U].
5. Per-request CPU and idle RSS on the A5 (budget section 2) [U].
6. Whether `pw-cat` playback alongside a live CarPlay audio stream is clean (test signal only while
   CarPlay audio is paused, by design) [U].
