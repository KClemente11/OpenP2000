# OpenP2000 UI: checkbox settings "cannot be toggled"

2026-12-06, offline only (nothing ran on the unit). Fork `.local/mrlivi`, branch `codex/mrlivi-p2000`, HEAD
`47544671`. Labels: **[V]** verified here by a build/run, **[I]** inferred, **[U]** unverified.

## Answer

Neither "Enter never arrives" (a) nor "core rejects the value" (b) is the cause. The push reaches the checkbox and the
value flips, but on the unit the user cannot *see* the change, and the focus then jumps away so the next push does
something else. Touch (c) was also not wired in this UI, but that is a separate fault and does not affect the
controller.

1. **The tick is a font glyph the unit does not have [V].** `ui/settings/controls.slint:24-29` draws a checked box as
   `Text { text: "✓"; }`. The only fonts the UI has are the four embedded Roboto files (`ui/app.slint:5-8`,
   `default-font-family: "Roboto"` `:131`). Roboto has no U+2713 (`fc-query` charset of `Roboto-400.ttf` ends at
   `2122 2212 feff fffd`). The desktop build falls back to a system font; the framebuffer build is static musl
   (`platform/p2000/build.sh` `ui` mode, `+crt-static`), so fontique's `fontconfig-dlopen` cannot load anything, and
   the stick/NAND root deletes `/usr/share/fonts` anyway (`kernel-boot/k612/rootfs/build.sh:74`). A checked box is
   therefore drawn empty, exactly like an unchecked one.
   - Reproduced with the unit's build configuration (armv7 musl static, `SLINT_EMBED_RESOURCES=true`) under
     `qemu-arm-static` in `mrlivi-builder:0.1`: Settings > Appearance with `darkMode: true` shows the Dark Mode box
     empty. The same source built for the container's glibc (DejaVu installed) shows the tick. [V]
2. **A push on a checkbox moves the focus to Back [V by reading, confirmed in the run].** In the framebuffer UI
   (`examples/openp2000_simulator.rs`, shipped as `openp2000-ui`/`openp2000-ui-armv7`), `activate()` handles a Switch row
   at `:854-859` and then always calls `settings_screen()` and `enter_main()` (`:862-864`). `enter_main()`
   (`:762-771`) sets the focus index to 0, which on a sub-page is Back. So: push, the box does not visibly change
   (fault 1), push again and the page closes. To the user this is "cannot be toggled".
3. **Touch on the box does nothing in this UI [V by reading].** The box's `TouchArea` calls `SettingsRow.toggle`
   -> `SettingsState.toggle(i)` (`ui/settings/controls.slint:31-34`, `ui/settings/row.slint:226-231`; `ui/settings/view.slint:207`), but the
   framebuffer UI wires only `platform-key`, `home-open` and `page-chosen` (`openp2000_simulator.rs:1574-1593`), so
   `SettingsState.toggle` has no handler. The desktop UI wires it (`src/settings_ui.rs:361-383`). The P2000 has no
   touch panel; this matters for touchscreen cars and mouse use of the simulator.

What was ruled out:

- **Key path (a) [V].** MCU push -> listener FIFO `{"key":"Enter",...}` -> `core_link::Keys::route` -> `ui_key`
  gives `Enter` (`examples/openp2000/core_link.rs:172-183`) -> Slint `KeyPressed(Return)` -> `platform-key` FocusScope
  (`ui/app.slint:30-38`) -> `Controller::key` -> `keys::decide` returns `Activate` for Enter in the main zone with a
  plain focus (`livi-ui-model/src/keys.rs:193-205`) -> `activate()` -> `Settings::toggle`. The run below drives
  exactly this path with real Slint key events and the value flips.
- **Value applied/reverted (b) [I].** `Settings::toggle` (`livi-ui-model/src/settings/view.rs:563-569`) patches the
  node's config path with the negated value; `Controller::change` merges it locally at once and sends
  `SetConfig` (`openp2000_simulator.rs:614-626`, `openp2000/core_state.rs:46-57`). Core's `set_config`
  (`livi-core/src/server.rs:89-97`) only fails on an unknown key or a failed save; the checkbox paths are core
  config keys and the save goes to the RAM overlay. A state message that arrives before core has applied the patch
  can redraw the old value for that moment (`follow_core_state`, `:631-653`), then core's `config` change redraws the
  new one: a flicker at most, not a lost toggle. Not observed against a real core [U].

## Fix (proposed patch)

`kernel-boot/k612/research/patches-proposed/ui-0001-openmmi-ui-checkbox-rows-can-be-toggled.patch`
(sha256 `a38218204e0089a2f22f0257ae6cba9c62e51062bf106398ae0125464bef0f28`; `git apply --check` clean on `47544671`).
The number clashes with the older `ui-0001-openmmi-ui-core-client-and-projection-switch.patch` in the same
directory; rename if the series numbering matters.

- `ui/settings/controls.slint`: the tick is a `Path` (stroke, 24x24 viewbox) instead of the glyph. `Path` is drawn by
  the software renderer (its `path` feature comes with slint `std`; `ui/dashboard/gauge.slint` already uses it).
  Shared with the desktop UI, which also builds (`cargo check -p livi-ui`, default features).
- `examples/openp2000_simulator.rs`: new `Controller::toggle(ui, index)`: flips the row (the row's own `change`/
  `action` first, as the desktop UI does, else `Settings::toggle`), redraws the page and keeps the focus (clamped if
  rows disappear). `activate()` uses it instead of falling through to `enter_main()`. `SettingsState.on_toggle` is
  wired to it, so touching the box works. `state.json` rows carry `checked`.
- `--check` gains `toggle_checks`: Settings > Appearance > Dark Mode, push (value flips, focus and page stay, frame
  fingerprint changes), push again (flips back, frame identical to before), touch twice via `SettingsState.toggle`.

## Tests run (temporary worktree, since removed)

All in `mrlivi-builder:0.1`, toolchain `beta-2026-10-18`, `--offline`:

- armv7 musl static build of `openp2000_simulator` (unit flags), `qemu-arm-static -cpu cortex-a7 ... --check`: pass;
  `toggle-before.png` shows the drawn tick, `toggle-after.png` the empty box, focus on the Dark Mode row. [V]
- Before the patch, same build: Dark Mode box empty although `darkMode` is true. [V]
- Host (aarch64 glibc) `--check`: pass. [V]
- `cargo test -p livi-ui --example openp2000_simulator --no-default-features`: 27 passed, 0 failed. [V]
- `cargo check -p livi-ui` (desktop features): clean. [V]

## Not verified

- On the unit: the drawn tick, its stroke weight at 1280x480, and the round trip with the real core [U].
- Persistence across power-off is out of scope (RAM overlay; handled separately).
