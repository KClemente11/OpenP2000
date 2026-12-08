# DSP equalizer on OpenP2000 / Linux 6.12 (research and design, 2026-12-07)

> **Changed 2026-12-08.** This note is kept as written. Paths under `firmware/`, `launcher/`, `audio/` (other than `audio/aec3-spa`), `scripts/`, `ssh/persistent`, `docs/` files that are no longer there, and `main:` paths name the earlier work on the vendor's firmware. That work and all vendor binaries were removed from the repository on that day. OpenP2000 contains no vendor software; where a command needs the vendor update package, the user supplies a copy (`P2000_STOCK_ZIP`). "Stock" means the original firmware, measured here as the baseline.

Offline only: no unit access, nothing sent to the MCU, nothing committed.
This is how the hardware EQ worked on `main` under the stock firmware, and a
design to bring it to OpenP2000 on 6.12 through the existing MCU transmit gate.

Labels: **[H]** confirmed on the unit (user report or unit log), **[C]** read
in code (decompiled MCU or vendor library, or repository source), **[E]**
emulator-verified, **[I]** inference, **[U]** unknown. `validation/…` paths
are the local, ignored working notes in the main checkout (not in Git).
`main:` paths are read with `git show main:<path>`. `main` and this branch
have no common Git ancestor (main was rewritten for publishing), so code from
`main` is copied, not merged.

---

## 1. How the EQ works on `main` (stock firmware)

### 1.1 Summary

```
stock unit without OpenP2000 (main, releases 2026-11-16 r2..r10):

phone page ─HTTP─▶ p2000-dspd ─unix socket─▶ dsp_bridge (in libLauncher-Box.so)
                                                 │ SettingWindow::sendSoundData(0x11, cmd, data, len)
vendor Sound page (SetSoundPanel) ───────────────┤
                                                 ▼  MsnEvent(8,0x193,0xc73d) app-protocol frame
                                     libMsnSound.so  Sound_MCU::onRecvAppProtocol
                                                 │  group 0x11 and cmd > 0x4F only:
                                                 │  wraps the frame as "P$" (0x50/0x24) raw pass-through
                                                 ▼  MsnEvent(8,0x191,0xc73d)
                                     libMcuCenter  McuCenterPlugin::customEvent → ProtocolUtils::writeDatas
                                                 ▼  /dev/ttyS2, 115200 8N1
                 BMW CIC MCU v3.8: FUN_0800618c stores bytes, sets a per-band dirty bit
                                                 ▼  main loop FUN_08007db0, one band per pass
                     EEPROM record (I2C 0xA0)  +  RBJ peaking biquad → ADAU1701 safeload (I2C 0x6E)
```

- **Who computes coefficients: the MCU.** Linux sends only indexes (gain,
  frequency in Hz, Q index). The MCU computes an RBJ peaking biquad in double
  precision at 48 kHz, converts to 5.23 fixed point and writes the five words
  to the ADAU1701 with one safeload batch per band. **The SoC never writes
  SigmaDSP parameter RAM**: the ADAU1701 is on the MCU's bit-banged I2C, not
  on any SoC bus (no ADAU1701 at 0x34–0x37 on any SoC adapter, nothing
  registered) [C][H read-only probe] (`main:docs/evidence/vendor-eq-path.json`,
  `main:docs/evidence/dsp-probe-20261115.json`, `research/audio-port.md:78-85`).
- **What exists: a 16-band parametric EQ and nothing else usable.** Every
  band is peaking (no shelves, no pass filters). There is no balance, fader,
  loudness, crossover or delay command that reaches the DSP from the SoC
  (1.5).
- **Hardware status:** a +12 dB band sent through this path from the phone
  page was audible in the car (user report 2026-11-16) [H]
  (`main:docs/evidence/dsp-trial-20261116.json`, `dsp-release-20261116.json`).
  The frequency response was never measured. The exact ttyS2 bytes of group
  0x11 were never captured on the wire [U]; they are known from code.

### 1.2 The three commands (the whole usable interface)

Frame format (same as every SoC→MCU frame; `kernel-boot/k612/tools/p2000-mcu-ready.c:75-95`):
`FA seq grp cmd len payload… XOR AF`, seq always `00` from the stock SoC,
XOR over every byte from `FA` to the last payload byte.

| Cmd | Payload (len) | Values | MCU RAM (`0x200028e4+`) | Source |
| --- | --- | --- | --- | --- |
| **11/51** gains | 16 bytes (`0x10`) | gain index 0..36 per band, 18 = flat, dB = (i−18)/1.5 (±12 dB, ⅔ dB steps); MCU clamps to 36 at coefficient time | `+0x28+band` | [C] FUN_0800618c (`validation/mcu-soc-protocol-20261119/mcu/ghidra-decomp-resolved.c:2108-2117`) |
| **11/70** frequencies | 32 bytes (`0x20`), 16 × big-endian u16 Hz | MCU does not clamp; vendor UI and `main` keep 31..18000 | hi `+0x18+band`, lo `+0x08+band` | [C] same, `:2119-2136`; **length must be 0x20 or the frame is ignored** |
| **11/71** Q indexes | 32 bytes (`0x20`), 16 × big-endian u16 | 1..295; Q = D/(i+C): 142.947/(i+4.946) i≤80, 131.247/(i−2.033) i≤160, 114.02/(i−23.067) i≤240, 97.048/(i−54.356) above; 1→24.0, 81→1.66, 95→1.41, 295→0.40; 0 treated as 1 | hi `+0x48+band`, lo `+0x38+band` | [C] `:2137-2151`; FUN_08008204 [E] |

Example wire bytes (computed with the `frame()` rule; not captured):

```
11/51 flat      fa 00 11 51 10 12 12 12 12 12 12 12 12 12 12 12 12 12 12 12 12 aa af        (23 bytes)
11/51 63 Hz +6  fa 00 11 51 10 12 1b 12 12 12 12 12 12 12 12 12 12 12 12 12 12 a3 af        (23 bytes)
11/70 factory   fa 00 11 70 20 00 1f 00 3f 00 50 00 a0 01 77 02 58 03 20 03 e8 04 e2 06 40
                08 98 0c 4e 11 30 18 9c 1f 40 46 50 11 af                                    (39 bytes)
11/71 all 81    fa 00 11 71 20 00 51 … 00 51 ba af                                           (39 bytes)
```

Important MCU behaviour, all [C] from the same function:

- **Only changed bytes set a dirty bit**, per band. Sending values equal to
  the MCU's RAM does nothing: no EEPROM write, no DSP write. So a boot resend
  of unchanged values is free, and a "nudge" to re-write the DSP needs a real
  change.
- **11/51 has no length check**: it loops over the frame's own length byte,
  writing `+0x28+i` and dirty bit `1<<i`. A length above 16 overwrites the Q
  bytes and beyond (RAM corruption up to 255 bytes). **A sender must send
  exactly 16.** 11/70 and 11/71 are ignored unless the length is exactly 0x20.
- The receiver (FUN_080064a6) is length-aware: a frame ends on `AF` only
  once `len+7` bytes have arrived, so `AF`/`FA` bytes inside a payload (e.g.
  175 Hz = `00 af`) are safe [C] (`ghidra-decomp-resolved.c:2160-2195`).
  Bad checksums are dropped silently; **nothing is acknowledged**: there is
  no reply to 11/51, 11/70 or 11/71 [C]. (The `docs/vendor-system/MCU.md:138` row "11/50,
  11/51, 11/58, 11/70, 11/71 → 11/10 reply, display text and label buffers"
  is a coarse summary; the parser above shows no reply for 51/70/71.)
- Group 0x11 is processed whatever the ready flag `0x20000010` is [C]; only
  11/58 touches that flag (1.5).
- The scheduler (FUN_08007db0, `:3585-3650`) services one dirty band per
  main-loop pass, and only while `*(0x20000008+1) != 0 && *0x2000294a == 0`
  [C; meaning of those flags U]. Per band: FUN_08009078 → FUN_08008f7a writes
  a 6-byte EEPROM record (freq lo, freq hi, gain, 0, Q lo, Q hi) at EEPROM
  offset 8×(band+1) through FUN_08007552, then FUN_08008804 recomputes the
  biquad (FUN_080086aa/FUN_08007f54) and writes b0, b1, b2, −a1, −a2 to
  ADAU1701 parameter addresses band×5..band×5+4 as one safeload (core control
  0x081C, I2C 0x6E/7-bit 0x37) [C][E] (`main:docs/evidence/vendor-eq-path.json`).
  Between the 11/51, 11/70 and 11/71 frames a band can briefly use the new
  gain with the old frequency (tens of ms) [I].

### 1.3 Persistence

Three layers on stock:

1. **MCU EEPROM (I2C 0xA0)** [C]. Byte 0 is a format marker `0xA5`. At MCU
   init FUN_080092aa (`ghidra-decomp-resolved.c:~4620-4650`) reads it: if
   `0xA5`, it restores the master level (EEPROM 2, FUN_080090fa), the 16 band
   records (EEPROM 8/0x30/0x58, FUN_08009150) and 8 bytes at 0x88; otherwise it
   writes factory defaults (FUN_08008ed2: all gains 18, Q index 95, frequencies
   31, 63, 80, 160, 375, 600, 800, 1000, 1250, 1600, 2200, 3150, 4400, 6300,
   8000, **16000** from the RW-data table at 0x200024de, master 0x3C) and the
   marker. So **every applied change is persistent in the MCU by itself.**
   This closes the earlier "EEPROM restore not traced" item at code level.
   Whether the MCU also pushes the restored values into the DSP at its own
   init (rather than waiting for Linux) was not traced [U].
2. **Vendor settings (Linux)**: `SetSoundPanel::onSyncTimeEvent` saves
   `EQMode`, `EQValues`, `UserEQ` (mode 7), `EQFreqList`, `EQQValueList` via
   `SettingWindow::setSettingValue`; `SettingWindow::initSoundParams` resends
   11/58, 11/53, 11/51, 11/55, 13/53, 11/50, 11/70, 11/71 at every start
   [C] (`main:docs/vendor-system/SETTINGS.md:306-317`). Modes 0–6 are presets
   (Original, Classical, Jazz, Pop, Vocal, Rock, Scene) from `EQPreset%1`;
   their gain tables were **not** recovered [U].
3. **`main`'s bridge**: `STORE` writes the applied EQ as the vendor User EQ
   (`EQMode` 7 + the four lists) so the vendor resends it at boot and its own
   Sound page shows it (`main:launcher/src/dsp_bridge.cpp:271-290`);
   `/data/p2000-dsp/active.eq` is only the page's record. Release r3
   (`8d3a774`, "kept EQ") made this the start-up EQ.

### 1.4 `main`'s implementation (what to reuse)

| Piece | What | Reuse on 6.12 |
| --- | --- | --- |
| `main:audio/dsp/service/dsp_wire.{c,h}` | strict one-line format `EQ f,q,g ×16`, bounds 31..18000 / 1..295 / 0..36, canonical formatter, the three payload builders, `dsp_eq_flat()` (factory freqs, Q 81, gain 18) | **copy verbatim** into the new tool |
| `main:audio/dsp/model.mjs`, `fit.mjs`, `profile.mjs`, `autotune.mjs` | exact MCU math (bit-exact with the emulated MCU for 56 bands [E]), response prediction, curve fitting, tone controls, auto tune; browser + Node | the web UI can load these unchanged; preset tables are generated offline with them |
| `main:launcher/src/dsp_bridge.cpp` | coalescing (latest wins), ≥150 ms between sends (`:48`), send order gains → freqs → Qs, only changed commands (`:304-325`), 4 s after vendor start-up | same policy, re-implemented in C over the gate |
| `main:audio/dsp/service/p2000-dspd.c` | HTTP API (`/api/status`, `PUT /api/eq` with the EQ line, profiles, measure) | the web agent may mirror it; the backend below is the MCU side only |

Commits: `ba39942` (path mapped), `4e2e62d` (model), `040b1a5` (page, daemon,
bridge), `3e13bb4`/`399bcdd` (r2 on the unit), `8d3a774` (r3, kept EQ).

### 1.5 Everything else (why there is no balance, fader, loudness, crossover)

| Item | Finding | Label |
| --- | --- | --- |
| 11/53 sound field, 11/55 subwoofer | forwarded by `Sound_MCU`, but no handler in the MCU's group-0x11 parser | [C] |
| 13/53 | not forwarded at all (`MsnDecoder::onRecvAppProtocol` is empty for group 0x11/0x13; `Sound_MCU` forwards group 0x11 only) | [C] (`validation/…/linux-side.md:94-95`, `libMsnSound.so` 0xce80) |
| **11/58** | MCU stores `value+0x1E` at `+0x58` = **DSP master level**: FUN_08008e18 writes a 2-word safeload at DSP parameter 0x50 (curve FUN_08008d82(0x42, v), 0 = mute), saved to EEPROM 2; factory 0x3C. **Side effect:** inside a strap-change window it sets the ready flag (`docs/vendor-system/MCU.md:141`). The value stock sends was not recovered | [C], value [U] |
| 11/50 | calls FUN_08005a8a(0x10) (likely a reply/report) | [C], meaning [U] |
| DSP mute | FUN_08008e5c toggles a mux at DSP 0x70 from `+0x59` (set from MCU state, not from a SoC command) | [C] |
| Fixed filter block | FUN_08008b58 writes three 5-word biquads at DSP 0x61/0x66/0x6B (frequency 20000 Hz, 6000 Hz or (n&0x7F)×100 Hz from `+0x5E/+0x60`) — probably a fixed low-pass/crossover; no SoC command sets `+0x5E` in the analysed parser | [C], setter [U] |
| Loudness, delays | none in the MCU's SoC interface | [C] |
| BD37033 faders/loudness | the SoC's BD37033 path never answered on this unit and stock never drives it with `SoundType=5` | [H read-only][C] (`research/audio-port.md:26,74-82`) |
| Balance | only possible on the SoC side: the 6.12 `sddac-hifi` codec has Left/Right Playback Volume 0..127, or PipeWire channel volumes; output is stereo | [C] (`research/audio-port.md:37`) |
| Fader | impossible: one stereo DAC feeds the DSP | [C] |

New in this study (code, not on the unit): the stock route was resolved.
Before, `vendor-eq-path.json` said "dispatches it to the MCU adapter" while
`linux-side.md:94-95` showed the MCU adapter ignores group 0x11. Disassembly
of `libMsnSound.so` (`usr/lib` of the original firmware's root)
shows `Sound_MCU::onRecvAppProtocol` (0xce80): frame length > 6, byte 2 ==
0x11, byte 3 > 0x4F → `makeProtocolPackage(0, 0x50, 0x24, frame, len)` sent as
`MsnEvent(8, 0x191, 0xc73d)`, which `McuCenterPlugin::customEvent`
(`validation/…/linux/out/mcucenter_all.c:2938-2960`) writes verbatim to ttyS2.
So the wire bytes are exactly `makeProtocolPackage(0, 0x11, cmd, data, len)`.
Whether `SoundType=5` instantiates `Sound_MCU` or `Sound_MCU_OnlyEQ` (which
filters 0x50/0x51/0x53 differently) was not resolved [I: `Sound_MCU`, the
name `main` already uses].

---

## 2. Design for OpenP2000 on 6.12

### 2.1 Principles

- One sender: a small static C tool **`openp2000-dsp`**, sending **only**
  11/51, 11/70, 11/71, **only** through the kernel TX gate
  (`patches/install-mcu-tx-gate.patch`, hardware-proven by the 13/59 and
  16/xx car settings, commits `7d8ef85`, `ff3add3`). Never 11/50, 11/53,
  11/55, 11/58, never another group.
- Same values as `main` (reuse `dsp_wire.c`), same order, same debounce.
- One-shot CLI (like `p2000-mcu-ready --settings-only`), JSON in/out, so the
  UI (helper thread, as `car_setting.rs`) and the web server both exec it.
  An optional `serve` mode is phase 2 (2.8).
- Separate tool rather than more flags on `p2000-mcu-ready`: that tool's
  boot role and 34+ host tests stay untouched; the shared parts (gate
  session, frame builder, tty discovery) move to a small shared C file
  `tools/p2000-mcu-tx.{c,h}` that both link (or are copied, if the owners
  prefer no refactor). Both take the same lock (2.4).

### 2.2 Files

| Path | Role |
| --- | --- |
| `kernel-boot/k612/tools/openp2000-dsp.c` | the tool; `dsp_wire.{c,h}` copied from `main` next to it |
| `kernel-boot/k612/tools/openp2000-dsp-test.py` | host test on a pty + fake gate file (pattern of `p2000-mcu-ready-test.py`) |
| `/run/p2000-modules/bin/openp2000-dsp` | installed like `p2000-mcu-ready` (modules image `bin/`, `inner.sh` glue) |
| `/var/lib/openp2000/dsp-eq.conf` | **saved** EQ; add to `NAND_STATE_COPY` in `install/nand-root.sh:96` |
| `/etc/openp2000/dsp-eq.conf` | optional image default (absent by default) |
| `/run/openp2000-dsp/applied` | RAM: last EQ the tool sent successfully this boot (for diffs and `get`) |
| `/run/openp2000-dsp/tx.lock` → shared `/run/p2000-mcu-tx.lock` | flock serialising every gate user |
| `/var/log/mcu.log` | the tool appends one line per send (as `p2000-mcu-ready` does at boot) |

`NAND_STATE_COPY` becomes
`"root/.config/LIVI/devices.json var/lib/openp2000/car-settings.conf var/lib/openp2000/dsp-eq.conf"`;
`state_path_ok` already allows `var/lib/openp2000/` (car-settings precedent).

State file format (strict, parsed by `dsp_wire_parse` for the EQ line):

```
# OpenP2000 equalizer, written by openp2000-dsp. Vendor indexes: f Hz, Q index, gain index.
preset=custom
EQ 31,81,18 63,81,27 80,81,18 160,81,18 375,81,18 600,81,18 800,81,18 1000,81,18 1250,81,18 1600,81,18 2200,81,18 3150,81,18 4400,81,18 6300,81,18 8000,81,18 18000,81,18
```

Exactly one `EQ` line, at most one `preset=` line (`[a-z0-9-]{1,24}`),
`#` comments, nothing else. Written atomically (tmp, fsync, rename), as
`car_setting.rs:197-213`. A file that does not parse is never sent (exit 5).

### 2.3 CLI and JSON interface (for the UI and the web agent)

Invocation: `openp2000-dsp [--json] [--dry-run] COMMAND [ARGS]`. With `--json`
the tool reads at most one JSON request from stdin for `set` and always
prints exactly one JSON object on stdout (one line), whatever the outcome;
human text goes to stderr. Root only (the gate is 0600 root, `CAP_SYS_ADMIN`).
A web server that is not root must call it through a root helper, never by
opening the gate itself.

#### Data types

```jsonc
// Band: canonical = indexes. Derived fields are output only.
{ "freqHz": 63,          // int 31..18000
  "qIndex": 81,          // int 1..295
  "gainIndex": 27,       // int 0..36, 18 = flat
  "gainDb": 6.0,         // output: (gainIndex-18)/1.5, 2 decimals
  "q": 1.662 }           // output: Q from qIndex, 3 decimals

// Eq: exactly 16 bands, index 0..15 in array order.
{ "bands": [Band × 16], "preset": "custom" }
```

Input conveniences (converted, then validated; the reply always shows the
indexes actually used): `gainDb` (rounded to the nearest index:
`round(db*1.5)+18`) instead of `gainIndex`; `q` (nearest index by the vendor
formula) instead of `qIndex`. Giving both forms for one field is an error.

#### Commands

| Command | Effect | Sends? | Writes state? |
| --- | --- | --- | --- |
| `status` | tool version, gate present/state line, lock free, last send result, saved/applied present, limits | no | no |
| `get` | `{"saved":Eq\|null,"applied":Eq\|null,"default":Eq,"limits":{…}}`; `default` = `dsp_eq_flat()` | no | no |
| `presets` | `{"presets":[{"id","label","bands":[16 gainIndex]}…]}` | no | no |
| `set` (stdin `{"eq":Eq}` or `{"bands":[{"index":3,"gainIndex":24},…]}` partial, `"apply":bool`, `"save":bool`) | merges partial bands into `applied` (else `saved`, else flat), validates all 16 | if `apply` | if `save` |
| `band N --gain-db X [--freq F] [--q-index I] [--apply] [--save]` | one band (CLI form of `set`) | if `--apply` | if `--save` |
| `preset ID [--apply] [--save]` | gains from the preset, keeps freqs/Qs | if `--apply` | if `--save` |
| `apply [--from saved\|default\|FILE]` | sends the chosen EQ (default: saved) | yes | no |
| `save` | writes `applied` to `/var/lib/openp2000/dsp-eq.conf` | no | yes |
| `reset [--apply] [--save]` | flat (`dsp_eq_flat`: factory freqs, Q 81, gain 18) | if `--apply` | if `--save` |
| `boot` | for the autostart: if the saved (else `/etc`) file exists and parses, `apply` it once; otherwise do nothing, exit 0 | maybe | no |

`--dry-run` (any command): everything except the gate: frames are printed
as hex (`"frames":["fa 00 11 51 …"]`) and nothing is opened. Default for a
build without the gate attribute is refusal (exit 3), never a direct write,
except on a tty with no device-tree node (pty tests), as `p2000-mcu-ready`.

#### Send rules (inside `apply`)

1. Take `/run/p2000-mcu-tx.lock` (flock, wait ≤ 2 s, else `busy`).
2. Rate limit: if the last send ended less than **250 ms** ago, sleep the
   rest (bounded ≤ 250 ms). Token bucket: ≤ **1200 bytes per 10 s**, else
   `rate_limited` with `retryAfterMs` (protects the MCU EEPROM from a stuck
   caller; a full apply is 101 bytes, so ~11 full applies per 10 s, ~40
   gain-only ones).
3. Diff against `/run/openp2000-dsp/applied`; with no applied file this boot,
   send all three. Send only changed commands, in the order 51, 70, 71.
4. One gate session per frame (`open 23` or `open 39`, both ≤ the gate's
   64-byte maximum), ≥ 50 ms between frames (stock: 30 ms). Gate report
   must be exactly N sent, 0 dropped, idle 1, else stop (exit 4).
5. Write `applied` only after all frames of this apply were accepted by the
   gate; a partial apply records which commands went out (`"sent":["51"]`)
   and exits 1. Append one line to `/var/log/mcu.log`.

Per apply: ≤ 3 frames, ≤ 101 bytes, ≤ ~0.2 s. Callers coalesce (latest
wins); the UI sends at most one `set … apply` in flight.

#### Replies

Success:
```json
{"ok":true,"cmd":"set","applied":{"bands":[…],"preset":"custom"},"saved":null,
 "sent":["51"],"bytes":23,"dryRun":false,"frames":["fa 00 11 51 10 12 1b … a3 af"]}
```
(`frames` only with `--dry-run` or `--verbose`.)

Error:
```json
{"ok":false,"cmd":"set","error":{"code":"invalid_value","message":"gain index out of range",
 "field":"bands[3].gainIndex"},"exit":2}
```

| Exit | `error.code` | Meaning | Caller action |
| --- | --- | --- | --- |
| 0 | — | done (or nothing to send) | — |
| 1 | `partial_send` / `not_sent` | gate refused or tcdrain failed; `sent` lists what left | show "not sent", allow retry |
| 2 | `usage`, `invalid_json`, `invalid_value`, `unknown_preset` | request refused before any I/O | fix input |
| 3 | `no_transmit` | MCU port has no gate (receive-only DTB) | hide/disable the page |
| 4 | `gate_mismatch` | gate count after a send was wrong | stop, report; no retry |
| 5 | `invalid_state_file` | saved/default file does not parse; nothing sent | offer `reset --save` |
| 6 | `busy` / `rate_limited` (`retryAfterMs`) | lock held > 2 s or byte budget spent | retry later |
| 7 | `io_error` | cannot write the state file / run dir | report |

### 2.4 Safety

- **Bounds**, enforced before any I/O (exit 2): 16 bands always; freq
  31..18000; Q index 1..295; gain index 0..36. Payload lengths are
  constants (16/32/32) — the 11/51 overflow (1.2) cannot be triggered.
- **Commands allowlist** compiled in: group 0x11, cmd 0x51/0x70/0x71. No
  raw/hex mode in the tool.
- **Boost cap (policy, optional):** `/etc/openp2000/dsp-policy.conf`
  `max_gain_index=27` (+6 dB) would cap UI/web input; default = hardware 36.
  `main`'s `factory-tuned` policy (±3/−6 dB) is a good default for premium
  amplifiers. A +12 dB narrow boost at high volume can clip the DSP or the
  amplifier; the UI page uses ±12 but shows dB.
- **Never brick the DSP:** the SoC never writes the ADAU1701; the MCU
  computes and writes coefficients exactly as it does for the stock app, and
  RBJ peaking filters at these limits are stable. The only persistent side
  effect is the MCU's own EEPROM band records, which the stock app wrote on
  every change too. Worst case is a bad-sounding EQ, fixed by `reset --apply`.
- **Restore stock values:** `openp2000-dsp reset --apply --save` sends the
  vendor flat EQ (Linux factory: freqs 31..18000, Q 81, gain 18). Any EQ with
  all gains 18 is acoustically flat (|dB| < 0.001 → pass-through, [C]),
  whatever the frequencies and Qs. A reflash to stock firmware also restores
  the vendor EQ, because `initSoundParams` resends the vendor's saved EQ at
  every stock start.
- **Concurrency:** both `p2000-mcu-ready` and `openp2000-dsp` must take
  `/run/p2000-mcu-tx.lock` before opening the gate. Today `p2000-mcu-ready`
  takes no lock; the gate refuses a second `open` (EBUSY) but bytes written
  by another process while a gate is open could leave through it. Add the
  flock to `p2000-mcu-ready` in the same change.
- **EEPROM wear:** only changed bands are written (MCU-side diff). A knob
  detent changes one band → one 6-byte EEPROM record. The 250 ms floor and
  the byte budget bound a stuck caller to ≤ 4 records/s.
- **Kill switch:** `/var/lib/openp2000/dsp.off` or `/etc/openp2000/dsp.off` makes
  every sending command exit 3 with `no_transmit` and `boot` a no-op.

### 2.5 Boot resend

In `install/p2000-autostart`, after `mcu_ready_send` in `mcu_ready_step`
(only when the ready step itself ran and returned 0):

```sh
# The saved equalizer (research/dsp-eq): only if a state or image file exists.
dsp_eq_send() {
	[ -x "$KMOD_DIR/bin/openp2000-dsp" ] || { mark dsp-eq "off (no openp2000-dsp)"; return 0; }
	P2000_ROOT=$ROOT "$KMOD_DIR/bin/openp2000-dsp" boot >> "$MCU_LOG" 2>&1; rc=$?
	case $rc in
	0) mark dsp-eq "done" ;;
	5) mark dsp-eq "failed (dsp-eq.conf invalid: nothing sent)" ;;
	*) mark dsp-eq "failed (exit $rc)" ;;
	esac
}
```

`boot` reads `$P2000_ROOT/var/lib/openp2000/dsp-eq.conf`, else
`$P2000_ROOT/etc/openp2000/dsp-eq.conf` (the autostart runs outside the root,
the car-settings lesson in `dc456eb`). Absent both: nothing sent. Because the
MCU restores the EQ from its EEPROM and ignores unchanged values, the boot
resend normally changes nothing; it only matters after the MCU state
diverged (stock reflash and back, MCU EEPROM reset). Order: 13/59, 16/xx
settings, then 11/51/70/71, ≥ 50 ms apart; ≤ 101 extra bytes. Off by
default until test step 6.

### 2.6 OpenP2000 UI: Settings > Audio > Equalizer

Fork `livi-ui-model` (read-only here; to be a proposed patch
`ui-0014-openmmi-ui-equalizer.patch`), modelled on
`native/crates/livi-ui-model/src/settings/car_setting.rs`:

- New module `settings/dsp_eq.rs`: `TOOL = "/run/p2000-modules/bin/openp2000-dsp"`
  (env `OPENP2000_DSP_TOOL` for tests), `available()` = tool executable,
  `CONFIG_KEY = "mcuDsp"`, `ROUTE = "equalizer"`.
- `schemas/audio.rs` gets `dsp_eq::node()` (None where unavailable) appended
  to the Audio route; `settings/profile.rs` keeps it visible in the P2000
  profile (add `audio/equalizer` to `VISIBLE` in the tests).
- Page rows (all knob-friendly, existing node kinds):
  1. **Preset** select: Flat, Bass, Treble, Bass + Treble, Vocal, Custom.
  2. **Bands** sub-page: 16 `Node::number` rows labelled by frequency
     ("63 Hz"), `range(-12, 12, 0.67)`, shown `"+6.0 dB"`; path
     `mcuDsp.band<N>`.
  3. **Reset to flat** action.
  (Frequency and Q editing stays in the web UI; the knob page edits gains.)
- `with_values(state)` fills `config.mcuDsp` from `openp2000-dsp --json get`
  (the applied EQ, else saved, else flat). A change runs
  `openp2000-dsp --json set --apply --save` with stdin
  `{"bands":[{"index":N,"gainDb":X}]}` on a helper thread, coalesced (latest
  wins, one in flight), 20 s timeout, and the title shows
  "Equalizer - sent" / "not sent: <reason from exit code>" as
  `car_setting::title_note`.
- Simulator: a fake `openp2000-dsp` script via `OPENP2000_DSP_TOOL`, as the car
  page tests do.

Presets are OpenP2000's own (the vendor tables are unknown, 1.3). Their
gain-index tables are generated offline with `main:audio/dsp/fit.mjs` against
target curves and checked with `vendorResponseDb` (peak within ±1 dB of the
target, no band beyond ±6 dB), then compiled into the tool; `presets` returns
them so the UI and the web page show the same list.

### 2.7 For the web UI agent

- Exec `openp2000-dsp --json …` as root (or via a root helper); parse the one
  JSON line; map `exit` codes as in 2.3. Never write the gate or the tty.
- Live dragging: coalesce in the browser/server, send at most one
  `set {"apply":true}` per 250 ms, `save` 2 s after the last change (as
  `main`'s page). The tool sleeps up to 250 ms itself and refuses with
  `rate_limited` beyond the byte budget.
- The browser can import `main:audio/dsp/model.mjs` for exact response curves
  (bit-exact MCU math) and `fit.mjs` for tone controls; send the resulting
  16 bands as indexes.
- `get` → `limits`:
  `{"bands":16,"freqHz":[31,18000],"qIndex":[1,295],"gainIndex":[0,36],"flatGainIndex":18,"gainDbStep":0.6667,"minSendIntervalMs":250,"maxGainIndexPolicy":36}`.
- No balance/fader/loudness endpoints from this backend (1.5). Balance, if
  wanted, is a separate SoC-side control (PipeWire channel volumes).

### 2.8 Phase 2 (optional)

`openp2000-dsp serve --socket /run/openp2000-dsp/sock`: the same JSON requests
one per line on a root-only Unix socket, keeping state in memory and
coalescing internally (like `main`'s bridge). Only if exec-per-change proves
too slow on the unit.

---

## 3. On-unit test plan (each step only with the user's approval)

Per the standing rule, every upload, send, reboot or install is asked for
separately; nothing below is a routine step.

0. **Offline (no approval needed):** build static armhf; host tests on a pty
   with a fake gate file: bounds, exact frames vs `main`'s `dsp_wire`
   payloads + `frame()`, diffing, lock, rate limit, partial-send handling,
   `--dry-run` writes zero bytes; `nand-test.sh` with the new copy-list entry.
1. **Receive-only observation (approval: read files on the unit):**
   `cat /sys/class/tty/ttyAMA*/p2000_tx_gate` (closed); confirm the boot's
   `/var/log/mcu.log` shows the 13/32 reply and 16/xx traffic; watch for any
   group-0x11 frame from the MCU for a few minutes with music playing
   (expected: none). Ask the user what EQ was last set under stock (the MCU
   EEPROM still holds it) and whether it sounds EQ'd now.
2. **Dry run on the unit (approval: copy the tool to RAM `/tmp`, no flash):**
   `openp2000-dsp --dry-run --json reset --apply` — prints the three frames,
   opens nothing; gate line unchanged.
3. **First transmission, one frame (approval):** music at moderate volume;
   `openp2000-dsp --json band 1 --gain-db 6 --apply` (one 11/51 frame, 23
   bytes; it sends 70/71 too only if `applied` is absent — so first run
   `apply --from default` in a separate approved step, or add a
   `--only gains` test flag). Check: gate `sent=23 dropped=0 idle=1`, dmesg
   open/close lines, `mcu.log`, user hears more bass. Then
   `band 1 --gain-db 0 --apply`.
4. **Frequencies and Qs (approval):** send the factory 11/70 and 11/71 (no
   audible change if flat); then move a boosted band (e.g. +6 dB from 63 to
   125 Hz) and listen.
5. **MCU persistence (approval: power cycle):** with boot resend still off,
   set a clear EQ, full ACC-off long enough for MCU STOP, start again: is the
   EQ still audible? Confirms the EEPROM restore and the MCU's own DSP load at
   init (1.3, [U]).
6. **Boot resend (approval: root image with the tool and the copy-list entry
   flashed):** save an EQ, reboot; autostart status `dsp-eq done`,
   `mcu.log` line; then delete the file and check `boot` is a no-op.
7. **UI page (approval):** knob through Settings > Audio > Equalizer; count
   gate sessions in dmesg during fast turning (≤ 4/s); title shows "sent".
8. **Web UI (approval):** through the other agent's page.
9. **Restore (approval):** `reset --apply --save`; confirm flat by ear; note
   that a stock reflash restores the vendor EQ.

Rollback at any step: `openp2000-dsp reset --apply` (flat), delete
`/var/lib/openp2000/dsp-eq.conf`, or create `/var/lib/openp2000/dsp.off`.

---

## 4. Open questions

1. **Wire bytes never captured.** The group-0x11 frames are known from the
   vendor and MCU code only; step 3 is the first time a non-vendor sender
   emits them. A logic-analyser capture of uart2 TX under stock would settle
   it but needs stock firmware running.
2. **Which `Sound_*` class `SoundType=5` creates** (`Sound_MCU` assumed;
   `Sound_MCU_OnlyEQ` also forwards gains but differently).
3. **What EQ is in the MCU EEPROM now** — the last stock User EQ (r3 kept the
   page's EQ as the vendor User EQ). There is no MCU read-back command; only
   the user's memory or a listening test tells.
4. **Does the MCU load the EEPROM EQ into the DSP at its own init?** The
   restore into RAM is in code; the DSP write at init was not found (step 5).
5. **Scheduler gating** `*(0x20000008+1)` and `*0x2000294a`: when does the
   MCU defer DSP/EEPROM writes (ACC states, amplifier off)? A send while
   gated would apply later, not be lost [I].
6. **11/58 master level**: value stock sends, curve FUN_08008d82, strap-window
   ready side effect. Excluded until understood; it is the only further DSP
   control reachable from the SoC.
7. **Vendor presets** (`EQPreset%1`, modes 0–6) not recovered from
   `libSetting.so`; OpenP2000 presets are new.
8. **EEPROM identity and endurance** (MCU-private 24Cxx vs anything shared
   with the ADAU1701 self-boot); the writes are the same the stock app caused.
9. **Measured response vs model** (`main`'s open item): only one +12 dB band
   was heard; no sweep measured.
10. **Lock in `p2000-mcu-ready`** (2.4) — needs the tool owner's change.
11. Fork HEAD: the checkout at `.local/mrlivi` is `558240e6` (album artwork),
    one commit after the briefed `65a7b708`; that commit touches only
    `livi-ui/examples/openp2000*` (diffed), so the settings files cited above
    are the same at both.

---

## 5. Implemented (2026-12-08, offline; nothing sent to any MCU, not on the unit)

A reduced first cut of sections 2.1-2.6: the UI page plus a small sender with
a sending switch. The JSON CLI, the byte budget, `boot` resend and the web
page (2.3, 2.5, 2.7) are **not** built.

| Piece | Where |
| --- | --- |
| Sender `openp2000-dsp` (C, 11/51, 11/70, 11/71 only, through the TX gate) | `kernel-boot/k612/tools/openp2000-dsp.c` |
| Host test (pty + simulated gate, 47 checks) | `kernel-boot/k612/tools/openp2000-dsp-test.py` |
| UI page Settings > Audio > Equalizer | fork patch `patches-proposed/ui-0022-openmmi-ui-equalizer-page.patch` (`settings/dsp_eq.rs`, hooks in `view.rs`, `schemas/audio.rs`, `settings_ui.rs`, tests) |
| Simulator checks and screens | fork patch `ui-0023-openmmi-ui-equalizer-simulator.patch`; PNGs in `research/screens-dsp/` |
| Saved EQ kept in NAND state | `install/nand-root.sh` `NAND_STATE_COPY` += `var/lib/openp2000/dsp-eq.conf`; check in `install/nand-test.sh` (not run) |

### 5.1 The sending switch

Sending is **off by default** at three levels, and the image does not contain
the switch file:

1. The page only calls the tool when `/etc/openp2000/dsp-eq.enable` exists. Without
   it a change is saved to `/var/lib/openp2000/dsp-eq.conf`, nothing is started
   and the page title says "Equalizer - preview, sending is off".
2. `openp2000-dsp --send` itself checks the same file: without it it prints the
   frames, opens neither gate nor tty, exits 8.
3. `openp2000-dsp` without `--send` is a dry run (prints the hex frames).

To turn sending on (only after the approval of 5.4 step 3): create the empty
file `/etc/openp2000/dsp-eq.enable` in the root (or, for the test, in the RAM
root: `touch /etc/openp2000/dsp-eq.enable`). To turn it off: delete it.

### 5.2 Page and file

Equalizer page: **Preset** (Flat, Bass, Treble, Bass and treble, Vocal,
Custom), **Bands** (16 rows, `31 Hz` ... `18 kHz`, -12..+12 dB in 2/3 dB steps;
knob: open the row, step with - / +), **Reset to flat**. Only gains are edited;
frequencies and Q stay the factory values (31, 63, 80, 160, 375, 600, 800,
1000, 1250, 1600, 2200, 3150, 4400, 6300, 8000, 18000 Hz, Q index 81). Editing
a band sets the preset to Custom (or to the preset whose gains it now equals).
A change is debounced 300 ms (a turning knob sends once), then one
`openp2000-dsp --send --only gains --file /var/lib/openp2000/dsp-eq.conf` runs on
a helper thread (20 s timeout); the title shows "sending...", "sent" or
"not sent: <reason>".

`--only gains` sends **11/51 only** (23 bytes). The UI sends all three (`--only
all`) only if the file's frequencies or Q differ from the factory ones (never
from the page).

Preset gain indexes (flat = 18, 1 step = 2/3 dB), all at most +7 steps (+4.7 dB):

| Preset | gain indexes (31 Hz ... 18 kHz) |
| --- | --- |
| flat | 18 x16 |
| bass | 25 25 23 21 19 18 18 18 18 18 18 18 18 18 18 18 |
| treble | 18 x10, 19 20 21 22 23 23 |
| loudness | 24 24 22 20 18 17 16 16 17 18 19 21 22 23 24 23 |
| vocal | 15 15 16 17 18 19 20 21 21 21 20 19 18 17 16 15 |

These are OpenP2000's own and have not been listened to or measured.

### 5.3 Exact frames (computed by the Rust page and checked against the C tool and the Python test)

```
Flat   11/51  fa 00 11 51 10 12 12 12 12 12 12 12 12 12 12 12 12 12 12 12 12 aa af         (23 bytes)
       11/70  fa 00 11 70 20 00 1f 00 3f 00 50 00 a0 01 77 02 58 03 20 03 e8 04 e2 06 40
              08 98 0c 4e 11 30 18 9c 1f 40 46 50 11 af                                   (39 bytes)
       11/71  fa 00 11 71 20 00 51 (x16) ba af                                            (39 bytes)
Bass   11/51  fa 00 11 51 10 19 19 17 15 13 12 12 12 12 12 12 12 12 12 12 12 a9 af         (23 bytes)
```
The UI normally sends only the 11/51 frame. These match section 1.2's
examples (computed, never captured on the wire).

### 5.4 On-unit test plan (every step needs the user's approval first)

Nothing below is a routine step; each upload, send, reboot or flash is asked
for separately. Roll back at any step: `openp2000-dsp --send --file <flat>`
(or the page's Reset to flat), delete `/etc/openp2000/dsp-eq.enable`, delete
`/var/lib/openp2000/dsp-eq.conf`.

0. **Integration (needs the user; not done here).** The tool is not yet part of
   the modules image. `install/inner.sh` would need, next to the p2000-mcu-ready
   lines 387-393 and 473/480: a static armhf build of `tools/openp2000-dsp.c`,
   `python3 -I tools/openp2000-dsp-test.py <host build>`, `cp ... "$K/bin/openp2000-dsp"`
   with mode 0755 and the file in the `p2000-kernel-id` hash. That changes the
   kernel/modules id, so it is a normal build-and-flash decision.
   Also apply ui-0022/0023 to the fork and rebuild the UI. The tool must take
   `/run/p2000-mcu-tx.lock` like `p2000-mcu-ready` (open question 10: that tool
   still takes no lock).
1. **Preview, no send (approval: copy the tool and the UI to RAM, or flash).**
   No `dsp-eq.enable`. Open Settings > Audio > Equalizer, turn bands, choose
   presets. Expected: title "preview, sending is off"; `/var/lib/openp2000/dsp-eq.conf`
   written; `cat /sys/class/tty/ttyAMA*/p2000_tx_gate` stays `closed ... sent=0`
   (unchanged counters); no group-0x11 bytes. `openp2000-dsp --file ...` (dry run)
   prints the frames above.
2. **Dry run on the unit (approval).** `openp2000-dsp --send --file <flat>` without
   the enable file: must print "sending is off", exit 8, gate counters unchanged.
3. **First transmission, one frame (approval, music at moderate volume).**
   `touch /etc/openp2000/dsp-eq.enable`. Run by hand
   `openp2000-dsp --send --only gains --file <bass file>` (one 23-byte 11/51):
   gate `sent=23 dropped=0 idle=1`, dmesg open/close lines, `mcu.log`, more bass
   audible. Then the same with the flat file. Expect nothing in return from the
   MCU (no reply to 11/51).
4. **Frequencies and Q (approval).** `openp2000-dsp --send --only all --file <flat>`
   once: 11/51, 11/70, 11/71 (23 + 39 + 39 bytes, 50 ms apart). Makes the MCU's
   centres equal the page's labels (the MCU factory 16th band is 16 kHz, `main`
   and the page use 18 kHz). Flat gains: no audible change.
5. **The page, sending on (approval).** With the enable file: Preset Bass, then
   one band, then Reset to flat. Title "sent" each time; count gate sessions in
   dmesg during fast knob turning (expect one per pause, 300 ms debounce, not
   one per detent); every session `open 23`.
6. **MCU persistence (approval: power cycle).** Set a clear EQ, ACC off long
   enough for the MCU to stop, start again: is the EQ still audible? (EEPROM
   restore, section 1.3.)
7. **Restore (approval).** Reset to flat, delete the enable file, keep or delete
   the state file. A reflash to stock restores the vendor EQ (1.3).

### 5.5 Open questions (new)

- Which gain/Q/frequency state the MCU EEPROM holds now (the last stock User
  EQ): the first send changes it; there is no read-back.
- The page labels the last band 18 kHz as in `main`; the unmodified MCU says
  16 kHz until step 4 of the plan.
- `openp2000-dsp` and the NAND state copy are in this tree; the modules image,
  the kernel id and the UI binary are not rebuilt (shared builds not run here).
- The fork patches are against `33249aa4` and touch `view.rs`, `settings_ui.rs`,
  `schemas/audio.rs`, `openp2000_simulator.rs`, `profile.rs` (one test filter
  line) like the Car Setting page did; other pages added in parallel may need a
  rebase of those hook lines.
