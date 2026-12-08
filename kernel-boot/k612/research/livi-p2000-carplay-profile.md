# P2000 CarPlay profile in the OpenP2000 fork of LIVI: codec, input, single display, defaults

Checkout: `.local/mrlivi` (branch codex/mrlivi-p2000, base b2462e2b). All changes are uncommitted. Paths below are under `native/crates/` unless stated.

## Keys added (both in `livi-core-proto/src/config.rs`, struct `Config`, `#[serde(default)]`, so older config files and state JSON still load)

| Key | Values | Stock default | P2000 default | Read in |
| --- | --- | --- | --- | --- |
| `projectionVideoCodec` | `"auto"`, `"h264"` | `"auto"` | `"h264"` | `livi-core/src/carplay.rs` `ConfigSource::refresh` via `allowed_codecs` |
| `carPlayPrimaryInput` | `"touch"`, `"knob"` | `"touch"` | `"knob"` | `livi-core/src/carplay.rs` `stack_config` |

Both are added to `NEEDS_RESTART` in `livi-ui-model/src/settings/restart.rs`. No Settings-UI entry (it needs i18n strings in 5 locales plus schema nodes; not a few lines).

## Code changes

- `livi-core-proto/src/config.rs`: enums `VideoCodecPolicy` and `PrimaryInput`, the two fields, stock defaults, and `p2000_defaults()` (overlay on `defaults()`).
- `livi-core/src/carplay.rs`:
  - `allowed_codecs(codecs, policy)`: `H264` returns `Codecs::default()` (hevc, vp9, av1 all false). `refresh()` applies it to the probe result before BOTH `stack_config` (CarPlay `hevc`) and `aa_config` (Android Auto). Android Auto therefore also advertises H.264 only, and `h264_only` in `livi-aa-stack/src/config.rs:170` becomes true. `set_codecs` and `offers_hevc` are untouched, so "auto" is identical to before.
  - `stack_config`: `primary_input_device` was the literal `Some(1)`; now `Touch -> 1`, `Knob -> 3`, from named constants.
- `livi-cp/src/info.rs`:
  - `PRIMARY_INPUT_TOUCH = 1` (new, pub) and `PRIMARY_INPUT_KNOBS = 3` (now pub).
  - `knob_only(d, kind)`: true only for the main display with `primary_input_device == Some(3)`. When true, the display `features` is the knobs bit (0x02) only and the touchscreen HID is not in `hidDevices` (knob, media and telephony HIDs stay). In every other case (touch, None, the cluster display) output is unchanged: features 0x0a, touchscreen HID declared first. In "touch" mode the knob HID is still declared alongside touch, as today.
  - `add_display_panels`: the virtual instrument-cluster panel is added only when a display of type 111 exists (plus an early return when no panel results, which keeps the old "no displays" behaviour). With a cluster present the output is unchanged.
- `livi-core/src/config_file.rs` + `livi-core/Cargo.toml`: cargo feature `p2000` (empty). `load()` calls `load_with(host, P2000_PROFILE)`; `profile_defaults(p2000)` returns `p2000_defaults()` or `defaults()` as the base of the existing merge, so every key in `config.json` still wins. With the profile on, the existing "panel size becomes projection size" shortcut is skipped (otherwise a detected panel would override 1280x480).

## Knob enumeration value

`primaryInputDevice = 3` ("knobs"). Source: `PRIMARY_INPUT_KNOBS: u64 = 3` in `livi-cp/src/info.rs` (previously the fallback when `primary_input_device` is None); the only in-code definition. The display feature bit for knobs is `DISPLAY_FEATURE_KNOBS = 0x02`, high-fidelity touch is `0x08`. The touch value `1` has no name in the code; I named it `PRIMARY_INPUT_TOUCH` because the old code used literal 1 for touch (the previous report inferred touch; the code gives no proof). I could not find a spec or other documentation of the enumeration in this repository.

## P2000 defaults mechanism

`cargo build -p livi-core --features p2000` (always-compiled `p2000_defaults()`, chosen at `ConfigFile::load`). Set: `carPlayNavTile=false`, `dashboard` all false, 1280x480, fps 30, `carPlayHlsVideo=false`, codec `h264`, input `knob`. Not wired into `platform/p2000/build.sh`: the `ui` mode builds only the livi-ui example, which does not link livi-core.

## Tests

Added:
- `livi-core-proto`: `the_new_keys_default_for_older_configs_and_read_their_names`, `the_p2000_profile_changes_only_its_own_keys`.
- `livi-cp/src/info.rs`: `a_knob_primary_display_declares_no_touchscreen`, `a_touch_primary_display_keeps_touch_and_the_knob`, `the_cluster_display_keeps_touch_features_beside_a_knob_main_display`, `without_a_cluster_display_no_virtual_cluster_panel_is_invented` (replaces the old virtual-panel test, whose premise changed); `a_display_without_uuid_or_sizes_still_yields_a_cluster` now uses a type-111 display.
- `livi-core/src/carplay.rs`: `the_h264_policy_overrides_what_the_probe_found` (probe with h265 sw only, which `offers_hevc` accepts: auto gives hevc and `hevcInfo`, h264 gives neither, vp9 off too), `the_primary_input_picks_what_the_phone_is_told`, `the_p2000_profile_advertises_one_knob_driven_h264_display`.
- `livi-core/src/config_file.rs`: `the_p2000_profile_fills_what_the_file_leaves_out_and_keeps_what_it_sets` (partial file with `carPlayPrimaryInput: touch` and a height keeps both, the rest from the profile). The panel-defaults test is gated `cfg(not(feature = "p2000"))`.
- Golden vectors (`livi-cp/src/ts_vectors.rs`, `livi-aa-stack`) have cluster present and `primary_input_device` None, so their bytes are unchanged by design; not run (see below).

Results:
- `livi-core-proto` and `livi-ui-model` via the container (`mrlivi-builder:0.1`, beta-2026-10-18, offline, network none): 41 and 90 tests passed; clippy `--all-targets` clean.
- `livi-cp/src/info.rs`: its `bplist.rs`, `hid.rs`, `info.rs` compiled in a scratch crate (they depend only on each other): 23 passed, clippy clean for those files. Same container.
- rustfmt `--check` (repo `rustfmt.toml`) on all changed Rust files: clean. dprint was not run (npm plugins unavailable); markdown tables were aligned by hand.
- NOT RUN: `cargo test`/`clippy` for `livi-cp` (whole crate) and `livi-core`. The offline cargo cache in `.local/mrlivi-build` only holds what livi-ui and openp2000-ark-video need; `livi-cp` needs `aead 0.6.1` and others that are not cached, and I was told not to touch the network. The new tests in `carplay.rs` and `config_file.rs`, and the unchanged golden vectors, are therefore uncompiled. They were reviewed by hand against the signatures; the first thing to run once the dependencies are cached is `cargo test -p livi-cp -p livi-core -p livi-aa-stack` and `cargo clippy` on them.

## Deviation: vehicleStateProtocolInfo is NOT removed with the cluster off

The request asked that the virtual cluster panel AND `vehicleStateProtocolInfo` follow the cluster condition. I only did the panel. Reason: `vehicleStateProtocolInfo` carries the climate and seat controls (`carPlayVehicleClimate`), engine data and volume/notice characteristics, not just cluster content. Cluster accessories are added only with a theme (`with_cluster_content`, theme-gated in `stack_config`). Dropping the block would silently remove climate on the phone, and the existing test `vehicle_state_is_always_described_and_enabled_only_when_offered` shows it is meant to be always present. With no theme and no cluster nothing cluster-specific is in it. If climate is not wanted on the P2000, the owner can turn it off with `carPlayVehicleClimate=false`; removing the whole block is a one-line change in `livi-cp/src/stack/control.rs:199` (`&& cfg.cluster.is_some()`), but I did not make it.

## Capabilities report: what was wrong or imprecise

- Line references and the logic of the report checked out. Not wrong, but add: the AA `cluster_displayed` and the report's section 4.2 "optional" removal: the virtual panel sits in `info.rs` `add_display_panels` (not only `control.rs`), and the panel gate fits there.
- The report calls `primaryInputDevice` 1 "inferred touch". The code only shows `1` was hard-coded; the enumeration is undocumented in the repo (see above).
- The report suggests dropping the vehicle-state entry together with the panel; that also drops climate (see the deviation above).
- The report's remark that the fork has a UI example that "does not use gst-host" holds: the P2000 builds do not link `livi-core`, so none of these settings has an effect on the unit until the core is wired in.

## Not verifiable without a phone

- That an iPhone accepts a display with features 0x02 and `primaryInputDevice` 3 and no touchscreen HID, and sends no touch-oriented UI.
- That removing the virtual instrument-cluster panel does not change how the phone treats vehicle state or the dock.
- That H.264-only (`hevcInfo` absent, no `hevc` feature) is honored for both CarPlay and Android Auto sessions.
- Knob HID behaviour: rotate/tilt/push mapping was not touched.
- The real unit's decoder probe result; the policy bypasses it, so the unit's behaviour no longer depends on it.
