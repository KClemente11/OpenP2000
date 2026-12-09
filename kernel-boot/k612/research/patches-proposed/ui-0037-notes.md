# ui-0037 notes

Base: the fork, branch `codex/mrlivi-p2000` 2514fb6a (ui-0036). `git am -3` tried in a second fresh
clone at 2514fb6a: tree `080d40b673ba6f249a5b42a478164b56f10d249c`, the same as the agent clone's
(commit 7a328e32 there). UI only; the boot side and `rootfs-nand/car-settings.conf` are unchanged.

- **ui-0037** `openp2000-ui: all six MCU reverse rows back on the Car page` (owner's request after
  flashing ui-0036)
  - `livi-ui-model/src/settings/profile.rs`: `MOVE` sends all six Car Setting rows to Car in the
    stock order (0x83, 0x8A, 0x84, 0x87, 0x93, 0x94) after Automatic on reverse gear; 0x83 and 0x8A
    left `DEVELOPER`, 0x84 and 0x87 left `DROP`. The other ui-0036 moves are as they were.
  - `settings/car_setting.rs`: the fallback default of Reverse condition (0x8A) is 2, Gear Position
    (was 0, Parking Key), as in the image's default file. No change to the file format, the write,
    the tool's call or when it runs.
  - `livi-ui/examples/openp2000_simulator.rs`: `--check` follows (seven rows, knob focus through all
    of them, Reverse condition and Guidelines changed, nothing of it on Developer > Car).

## Tests (container `mrlivi-builder:0.1`, `--offline`, `--network none`, `--memory 7g`, aarch64 host build)

| Suite | Result |
| --- | --- |
| `cargo test -p livi-ui-model` | 151 ok |
| `cargo test -p livi-ui --example openp2000_simulator --no-default-features` | 47 ok |
| simulator `--check` 1280x480: no `OPENP2000_PROFILE`, `=p2000`, `=full` | pass / pass / pass |
| `cargo test -p livi-ui --bins -j2` | 9 ok |

Screens looked at (p2000 run): `../screens-openp2000/7-all-car-settings/`. Six rows fit under the
title; the seventh (Reverse radar) scrolls into view when the knob reaches it. After a choice the
page is back at the top with the focus on Back, as other pages.

Not run: the armv7 musl build, qemu-arm `--check`, rustfmt (the tree is not rustfmt-clean at the
base), the unit.
