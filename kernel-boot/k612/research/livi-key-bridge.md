# LIVI key bridge: iDrive and steering-wheel keys to livi-core

Offline work on 2026-11-22 against fork commit `7b54729f` (branch `codex/mrlivi-p2000`). Labels: **[R]** read in
source, **[B]** built/run in the builder container, **[I]** inferred. Nothing here was run on the unit.

## What was built [B]

Crate `native/crates/openp2000-keys` (binary `openp2000-keys`), built by `platform/p2000/build.sh app` next to
`livi-core`. Patch: `scratchpad/mrlivi-keys.patch` (5 files: new crate, `Cargo.lock`, `build.sh` `app` and `tests`
modes; `git apply --index` checked on a clean checkout of `7b54729f`). No existing source file changed.

- armhf binary `scratchpad/keys-artifacts/openp2000-keys`, 527600 bytes, stripped, sha256
  `8166fe792cc96ff3fa214add5168ea97eea94fb349ab92b24f8440f01f5e4f70`.
- `readelf -d` NEEDED: `libgcc_s.so.1`, `libc.so.6`; interpreter `/lib/ld-linux-armhf.so.3`. Checked against the
  stick root's `usr/lib/arm-linux-gnueabihf`: both exist (libc exports up to GLIBC_2.41, binary needs at most
  GLIBC_2.34; libgcc_s up to GCC_14.0.0, binary needs GCC_4.3.0). `ldd` inside the chroot was not run.
- Tests: `cargo test -p openp2000-keys` in `mrlivi-builder:0.1` (host arch, aarch64 Linux): 17 passed, 0 failed.
  They cover line parsing, name and binding mapping, press/release bookkeeping, and an end-to-end run against a fake
  core socket and a real FIFO (framing from `livi-core-proto`, client from `livi-core-client`), the rotation
  fallback and `--bind-rotation`, protocol-mismatch exit, missing FIFO, and the log rate limiter. The fake core is
  not the real core.
- The shared `.local/mrlivi-build/artifacts/openp2000-app/` was restored to its original four files (SHA256SUMS
  verified: `livi-core`, `livi-helperd`, `livi-gst-host` OK). The build's own `SHA256SUMS` (now listing
  `openp2000-keys`) is saved in `scratchpad/keys-artifacts/`.

## How keys reach core [R]

- FIFO line format, written by `p2000-mculisten` (`kernel-boot/k419/tools/mculisten.c:98-101`):
  `{"key":"<Name>","pressed":true|false}\n`. Only MCU states press (1) and release (3) are written; hold (2) is not
  (`:81`). A repeat of the same code within 50 ms is dropped (`:75-87`). Names come from `map=CODE:Name,...`
  (`initramfs/init:144-150`).
- UI to core: `ToCore::Input { Input::Key { code, down } }` (`livi-ui/src/keys_ui.rs:408-413`, release `:495-533`).
  `code` is a winit physical-key name (`format!("{key:?}")`, `keys_ui.rs:~505`), not an action name.
- Core resolves the code against the live config bindings (`livi-core/src/projection.rs:299-340`, `bound`) and acts in
  `projection/input.rs:80-107` (`key`), `:129-177` (`cp_key`), `:179-` (`aa_key`). Unbound (empty) bindings never
  match. The bridge therefore reads `config.bindings` from the welcome state (and `config` patches) and sends the code
  the user's bindings assign to the action, instead of hard-coding codes.
- Default bindings (`livi-core-proto/src/config.rs:595-635`): left/right/up/down `ArrowLeft/Right/Up/Down`,
  selectDown `Enter`, back `Backspace`, home `KeyH`, next `KeyN`, prev `KeyB`, voiceAssistant `KeyV`,
  **knobLeft/knobRight/knobUp/knobDown empty**. `p2000_defaults()` (`:577-593`) sets `car_play_primary_input = Knob`
  and does not bind the wheel.
- Core only accepts clients with its own uid (`server.rs:303-307`) and refuses a different `PROTOCOL` (`:326-328`,
  currently 11 in `livi-core-proto/src/lib.rs:17`) with a `refused` message; the bridge exits 3 on that.

## Mapping

| MCU code | FIFO name (default map) | FIFO name (distinct map) | Binding used | Default code sent | CarPlay effect in core [R] |
|---|---|---|---|---|---|
| 03 rotate left | `Left` | `RotateLeft` | `knobLeft`, else `left` | `ArrowLeft` (wheel unbound) | `KnobLeft`: wheel -1 (`input.rs:152-155`); fallback is `Left`: knob x -127 (`:132-135`) |
| 04 rotate right | `Right` | `RotateRight` | `knobRight`, else `right` | `ArrowRight` | `KnobRight`: wheel +1 (`:156`); fallback x +127 |
| 01 tilt up | `Up` | `Up` | `up` | `ArrowUp` | knob y -127 |
| 02 tilt down | `Down` | `Down` | `down` | `ArrowDown` | knob y +127 |
| 0c tilt left | `Left` | `Left` (alias `TiltLeft`) | `left` | `ArrowLeft` | knob x -127 |
| 0d tilt right | `Right` | `Right` (alias `TiltRight`) | `right` | `ArrowRight` | knob x +127 |
| 05 push | `Enter` | `Enter` (aliases `Select`, `Push`) | `selectDown` | `Enter` | `SelectDown`: knob select down, core releases it after 200 ms (`:148`, `:170-176`, `projection.rs:63`) |
| 06 Back | `Back` | `Back` | `back` | `Backspace` | knob back (`:150`) |
| 09 wheel Next | `Next` | `Next` | `next` | `KeyN` | CarPlay media button NEXT (`:160`) |
| 08 wheel Previous | `Previous` | `Previous` (aliases `Prev`) | `prev` | `KeyB` | media button PREV (`:161`) |
| 17 wheel Voice | `Voice` | `Voice` (alias `Siri`) | `voiceAssistant` | `KeyV` | `StackCmd::Siri` (`:165`): one `requestSiri` buttonDown+buttonUp click (`livi-cp/src/stack/commands.rs:235-245`) |
| (none) | `Home` | `Home` | `home` | `KeyH` | knob home; no MCU code is mapped to it by default |

Names are case-insensitive; an unknown name is logged once and ignored.

### The default listener map

`03:Left,04:Right,01:Up,02:Down,0c:Left,0d:Right,05:Enter,06:Back` folds rotation and tilt into `Left`/`Right`, so
with it the bridge cannot tell them apart: rotation and left/right tilt are both a directional knob deflection
(`ArrowLeft`/`ArrowRight`). That moves CarPlay focus one step per event and works, but the wheel path is never used.
For distinct handling restart the listener with

```
map=03:RotateLeft,04:RotateRight,01:Up,02:Down,0c:Left,0d:Right,05:Enter,06:Back,09:Next,08:Previous,17:Voice
```

or boot with `p2000.keymap=03:RotateLeft,04:RotateRight,01:Up,02:Down,0c:Left,0d:Right,05:Enter,06:Back,09:Next,08:Previous,17:Voice`
(`initramfs/init:145`; the init script already passes `map=$map` to the listener). To add only the wheel buttons to
the default map, append `,09:Next,08:Previous,17:Voice`.

Rotation as wheel needs `knobLeft`/`knobRight` bound in core. By default they are not, so the bridge sends the
directional code and logs that once. `--bind-rotation` makes it set `bindings.knobLeft=BracketLeft` and
`knobRight=BracketRight` through `Action::SetConfig` when they are empty. That edits and **saves** core's config
(`server.rs:90-98`), so it is opt-in. Whether the wheel feels better than directional steps on the car is
unverified [I].

## Press, release, repeats

- Every press is forwarded as `down:true`, every release of a key the bridge saw pressed as `down:false`, using the
  code that the press sent (so a bindings change in between cannot orphan a release). A release without a press is
  dropped. A second press of an already-down key is forwarded again, because a rotation detent is one event each.
- For CarPlay core acts on `down` only (`input.rs:102`: `Some(Link::Cp(id)) if down`), so releases are harmless
  no-ops and nothing can stick; the select key is released by core itself after 200 ms. Wheel and tilt are momentary
  knob events: one MCU press is one detent/step. The MCU hold state is not written to the FIFO, so there is no key
  auto-repeat from a held tilt; adding one would be bridge-side timing, not done.
- Siri: the bridge forwards press and release separately, so a hold reaches core. But in the CarPlay path core
  turns the *press* into a click and ignores the release (`input.rs:102`, `:165`; `commands.rs:240`), so
  hold-to-talk is not available for CarPlay. For Android Auto core does honour the release
  (`input.rs:182`, `VoiceAssistantRelease`, using the `voiceAssistantRelease` binding or the same code). If hold
  semantics for CarPlay are wanted, they would be added in `cp_key`/`StackCmd::Siri` in livi-core/livi-cp; not
  invented here.
- Core ignores navigation keys while the projection is not frontmost, except Home, media, phone and voice
  (`projection.rs:272-285`, `input.rs:96-98`). With a DAB service active, Next/Previous go to DAB instead
  (`input.rs:87-95`).
- Media keys need an active CarPlay session; with no phone connected core drops every key (`input.rs:101-104`) [R].

## Behaviour of the process

- Opens the FIFO read-write (never sees EOF; same as `openp2000_simulator`'s FIFO use is intended, the simulator
  itself reads stdin JSON with the same `{"key","pressed"}` shape, `openp2000_simulator.rs:1299,1461`). Opening
  read-write also means the listener's per-key non-blocking write open always finds a reader, so the listener will
  not log "(no key reader)" while the bridge runs [I].
- Connects to `--socket`, else `$LIVI_CORE_SOCKET`, else `$XDG_RUNTIME_DIR/livi/core.sock`
  (`livi-core-proto/src/runtime.rs:11-20`), via `livi_core_client::Client`. Reconnects every second when core is gone;
  keys that arrive while disconnected are dropped (counted, logged), never queued. The "cannot reach core" error is
  logged once per distinct reason.
- stderr, one line per forwarded key, at most 20 log lines a second, the rest counted.
- Exit codes: 2 usage, 3 protocol mismatch (message names both versions), 1 FIFO error (cannot open, EOF).

## Run it in the chroot

The chroot is `/newroot`; init mounts a fresh tmpfs on `/newroot/run` (`initramfs/init:131`), so the outer FIFO is not
visible. Bind-mount it after that point (the target must exist as a file):

```
touch /newroot/run/p2000-keys
mount --bind /run/p2000-keys /newroot/run/p2000-keys
cp openp2000-keys /newroot/usr/local/bin/   # or run from a bind-mounted directory
chroot /newroot env HOME=/root XDG_RUNTIME_DIR=/run/user/0 \
    /usr/local/bin/openp2000-keys --fifo /run/p2000-keys
```

`XDG_RUNTIME_DIR=/run/user/0` matches core's environment (`livi-services-build.md` section 5), so the default socket
is `/run/user/0/livi/core.sock`; pass `--socket` otherwise. Run it as the same user as core (root there). Start it
after the mount; core may start before or after it. The FIFO must be created by the listener (mode 600, root);
`mkfifo` in `init:146`. If the listener was started with the default map, see "The default listener map".

## Not verified offline

- Everything on the unit: FIFO bind mount, listener output on real iDrive and wheel presses, the codes 08/09/17
  (taken from the coordinator's capture, not checked here), and that core accepts the bridge's socket connection.
- That the fake core in the tests matches the real core's welcome message in every detail; the client parses the
  welcome state as untyped JSON and reads only `config.bindings`.
- The effect inside CarPlay (focus movement, wheel behaviour, Siri, next/previous) and the `--bind-rotation` feel.
- That core's `welcome` state carries `config.bindings` in camelCase on this build: read from `livi-ui-model`'s
  `binding()` use of the same state, not observed on the wire. If it were missing, the bridge falls back to the
  empty bindings and drops keys with a logged "no binding".
- `ldd` inside the stick root; startup ordering with core; behaviour across a real core restart (only a
  missing-core and refused-protocol case are tested, not a mid-run disconnect).
