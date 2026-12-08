# ui-0035 notes

Base: the fork, branch `codex/mrlivi-p2000` bb328a75. `git am -3` tried in a fresh clone: tree bd967240, the
same as the agent clone's. Owner's request: the main Settings page had no back chevron, unlike its child
pages; the only way out was the car's Back key.

- **ui-0035** `openp2000-ui: back chevron on the main Settings page`
  - No Slint change: the chevron is the existing `SettingsHeader` part (`ui/settings/header.slint`, shown
    when `SettingsState.can-back`), so look, position, size and focus colour are the child pages'.
  - `livi-ui/examples/openp2000_simulator.rs` (what runs on the unit): `can-back` is always set. The
    chevron is focus stop 0 on the main page as well, and the page opens with the focus on it, as every
    child page does. A push on it calls the Back key's own route (`Controller::back`): one page up, from
    the main page to Home (focus on the first tile, as after the Back key).
  - Touch: `SettingsState.back` was not wired in the simulator example at all, so a touch on the chevron
    did nothing on any page. It is wired now to the same `Controller::back`.
  - `livi-ui` app (`settings_ui.rs`, `settings_ui/render.rs`, `keys_ui.rs`): `can-back` always set; on the
    main page the chevron (knob target or touch) opens Home (`keys_ui::open_home`, what its Back key ends
    in). The app keeps starting the focus on the first row, as on its child pages.
  - `openp2000_simulator.md`: two sentences.

## Behaviour on the unit (simulator example)

| Input | Main Settings page | Child page |
| --- | --- | --- |
| Page opens | focus on the chevron (new; was the first row) | focus on the chevron (unchanged) |
| Knob turn | chevron, then the rows; stops at both ends | unchanged |
| Knob push on the chevron | Home | one page up (unchanged) |
| Back key | Home (unchanged) | one page up (unchanged) |
| Touch on the chevron | Home | one page up (new: did nothing before) |

One push more than before to open the first section from Home (push, turn one step, push). Coming back
from a child page lands on the main page's chevron (it was the first row).

## Tests (container `mrlivi-builder:0.1`, `beta-2026-10-18`, `--offline`, `--network none`, aarch64 host build)

| Suite | Result |
| --- | --- |
| `cargo test -p livi-ui-model` | 146 ok |
| `cargo test -p livi-ui --example openp2000_simulator --no-default-features` | 47 ok |
| simulator `--check` 1280x480, default profile and `OPENP2000_PROFILE=p2000` | pass / pass |
| `cargo test -p livi-ui --bins` | 9 ok |
| `cargo build -p livi-ui --example openp2000_preview` | builds |

`--check` has a new `settings_back_checks`: the main page has the chevron as a focus stop and opens on it;
the chevron draws its focus; push, touch (`SettingsState.back`) and the Back key each end on Home with the
unchanged Home frame; a child page's chevron, pushed and touched, leads back to the main page. The other
settings checks now count Back as stop 0 on the main page too.

Screenshots (p2000 profile, 1280x480) in `../screens-openp2000/5-settings-back-chevron/`: the main page
before, after with the chevron focused, after with a row focused, and the General child page. The chevron
and the title sit at the same place on the main page and the child page; nothing overlaps.

Not run: the armv7 musl build, qemu-arm `--check`, rustfmt (the tree is not rustfmt-clean at the base), the
unit. The livi-ui app's Home route for the chevron is compiled and its tests pass, but no test drives it.
