# ui-0036 notes

Base: the fork, branch `codex/mrlivi-p2000` bb328a75 (ui-0034). `git am -3` tried in a second fresh
clone at bb328a75: tree `baccfefa6fd0508c84b28d2aa83deb3885c0d77b`, the same as the agent clone's
(commit b8929fd4 there). Goes with the boot side of 2026-12-09 in this tree
(`research/settings-simplify-and-persist.md`: `carplay-config.sh`, `p2000-autostart`, `nand-root.sh`).
Does not touch the Settings header (ui-0035, the back chevron, is another change); both edit
`examples/openp2000_simulator.rs`, in different functions.

- **ui-0036** `openp2000-ui: simpler P2000 settings tree; kept settings written to a file`
  - `livi-ui-model/src/settings/profile.rs`: the P2000 tree is Devices; CarPlay (Auto Connect, Phone
    Appearance, Music / Navigation / Voice assistant / Call volume); Car (Automatic on reverse gear,
    Reverse Guidelines, Reverse radar); Audio (Equalizer, Call quality); System (About, Web interface,
    SSH access, Restart System). New lists `PAGES`, `LAST`, `LABELS`; `MOVE` is (row, page) in order;
    `DROP` and `DEVELOPER` grew; `OPTIONS_DROPPED` is empty (the start page is hidden). LIVI's schema
    files are untouched; `OPENP2000_PROFILE=full` and a desktop keep LIVI's tree.
  - `settings/car_setting.rs`: `is_page` also answers for a page that shows some of the MCU rows (Car).
    The page itself (six rows) is unchanged and is what a system without the profile shows.
  - `settings/kept.rs` (new), `settings/mod.rs`: the seven kept keys written to
    `$OPENP2000_UI_SETTINGS_FILE` 1.5 s after the last change, only if different, atomically; nothing
    without the variable. No command is run.
  - `livi-ui/examples/openp2000_simulator.rs`: one call (`kept::observe`) in `Controller::change`; the
    `--check` follows the tree (CarPlay/Car pages, Developer > Car, the kept file).

## Tests (container `mrlivi-builder:0.1`, `beta-2026-10-18`, `--offline`, `--network none`, aarch64 host build)

The fork was mounted at a path of its own (`/src-ac947`) with the shared cache, so its crates were
built apart from other checkouts'.

| Suite | Result |
| --- | --- |
| `cargo test -p livi-ui-model` | 151 ok (146 at the base; profile tests rewritten, 4 new in `kept`) |
| `cargo test -p livi-ui --example openp2000_simulator --no-default-features` | 47 ok |
| simulator `--check`: no `OPENP2000_PROFILE` (the check's fake MCU tool switches the P2000 tree on), `=p2000`, `=full` | pass / pass / pass |
| `cargo test -p livi-ui --bins -j2` (default features, desktop) | 9 ok |

Screens looked at (p2000 run): `screens-openp2000/6-simpler-settings/` (root, Devices, CarPlay, a
volume page, Car before and after Guidelines Off, Audio, System, Developer, Developer > Car).
Seen there: in the simulator's stand-alone state the CarPlay volume rows show no percentage and Auto
Connect is unticked (the state has no such keys without a core); the two MCU rows on Car have no icon.

Not run: the armv7 musl build, qemu-arm `--check`, rustfmt (the tree is not rustfmt-clean at the base),
the unit.
