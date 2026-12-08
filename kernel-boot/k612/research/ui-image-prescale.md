# OpenP2000 fork of LIVI: pre-scaled globe / gear / M3 artwork (offline, 2026-11-22)

All work offline in `.local/mrlivi` (branch codex/mrlivi-p2000, base f0498dca), uncommitted.
No hardware touched. Timings are qemu-arm emulation (`-cpu cortex-a7`, aarch64 Docker VM), not Cortex-A5.

## What changed
- `ui/theme.slint`: `Art` gains `globe`, `gear`, `vehicle` (defaults = the original `@image-url` PNGs).
- `ui/home.slint` (3 tiles) and `ui/settings/view.slint` (settings preview gear) read `Art.globe/vehicle/gear`.
  The settings gear had to go through `Art` too, otherwise the full-size gear is still decoded there.
- `examples/openp2000_simulator.rs`: `use_prescaled_art()` right after `AppWindow::new()` sets the three
  properties from `include_bytes!` PNGs (decoded with the `image` crate already linked, premultiplied like Slint's loader).
- New `examples/p2000-art/`: the three PNGs plus `prescale.py` (pure Python 3, Lanczos-3, premultiplied alpha so no
  edge fringes, deterministic, pins the source sha256 and aborts if a source changes; `--check` verifies the
  committed PNGs). Re-run: `python3 native/crates/livi-ui/examples/p2000-art/prescale.py`.
- Build-time scaling, so no run-time resize. Desktop LIVI never calls `use_prescaled_art`.

## 1. Sizes
Geometry at 1280x480: Ui.nbt-scale 0.8, home page 1280x430, tile 339.2 x 394.8 px.

| image | source (sha256) | original | used in | largest drawn | new | 
|---|---|---|---|---|---|
| id6-globe.png | 2b8c8613...bf81 | 1254x1254, 2,151,770 B | home.slint Id6Tile tile 2 (nav, no map) and 4: `width: min(tile.w*0.79, ...)` | 268x268 | 268x268, 126,431 B (1.0x) |
| id6-gear.png | fa3dfb58...2406 | 1254x1254, 1,433,610 B | home.slint tile 5 (`min(w*0.62,...)`); settings/view.slint preview (`0.56*0.20*1280`) | 210x210 (settings: 143x143) | 210x210, 52,859 B (1.0x) |
| e90-m3.png | a7e257ef...da7c | 1774x887, 1,584,518 B | home.slint tile 3, `image-fit: contain` in 323.2 x 278.8 | 323x162 | 324x162, 72,463 B (1.0x, aspect exact 2:1) |

I used 1.0x rather than a 1.25x margin on purpose: the renderer samples these without filtering, so any
extra size is aliased again; an exact size is drawn 1:1 on the home page. The settings gear (143 px)
is downscaled 1.47x by the renderer. Decoded RGBA: 19.0 MB before, 0.67 MB after.

## 2. Start-up and memory (qemu-arm, 5 runs x 2 rounds, `--interactive --partial-repaint`, JSON quit on stdin)
Same method as ui-render-profile.md (wall time, process start to quit). RSS = peak RSS of the qemu process
(includes qemu's own ~50 MB, constant between builds; the difference is the guest).

| scenario | before | after |
|---|---|---|
| first frame then quit | 0.725-0.759 s, 67.3 MB | 0.670-0.724 s, 53.5 MB |
| visit all tiles (Right x5) then quit | 0.824-0.860 s, 75.0 MB | 0.778-0.805 s, 54.0 MB |

Saving about 50 ms at start-up and about 14 MB RSS (21 MB once the gear page is visited). This is far less than the
245 ms in the earlier profile, which was an ablation figure (PNGs hidden) that also removed their draw cost; the
real decode saving measured here is roughly 50-80 ms in emulation. Decoding is lazy
(on first draw of a tile), so before the change the gear decode also stalled the first scroll to page two;
that stall is now small. Binary: 17,043,100 -> 17,305,244 B (the originals are still embedded as the Art
defaults, plus 252 KB for the new PNGs). Unused originals could be dropped from the example binary if flash space matters.

## 3. Visual check (`--check`, 8 snapshots, before vs after, 1280x480)
| snapshot | differing px | max per-channel diff |
|---|---|---|
| home | 44,336 | 251 |
| dpad-right | 44,336 | 251 |
| home-page-two | 93,846 | 251 |
| settings | 9,925 | 165 |
| settings-nested | 9,925 | 165 |
| home-final | 44,336 | 251 |
| projection-disconnected | 0 | 0 |
| media-disconnected | 0 | 0 |

Differences are confined to the artwork rectangles (e.g. home bbox x884-1279, y147-379). Large max
differences are at hard edges, where the old nearest-neighbour 4.7x downscale was sparkly/aliased and the new
Lanczos result is smooth. I viewed side-by-side crops of the globe, the M3 and the settings gear: same
position and size, no halo or fringe on the transparent edges, and visibly cleaner (the old globe
and gear had speckle and jagged rim edges). No image looks worse. The tile with the gear on home page two was
inside the home-page-two comparison. The check result is `{"check":"pass",...}` for the new ARM binary.

## 4. Desktop path and tests
Desktop keeps the originals: `theme.slint` defaults
`in property <image> globe: @image-url("assets/id6-globe.png");`, `gear: ...id6-gear.png`,
`vehicle: ...e90-m3.png`; the shared files in `ui/assets` are untouched and only the example calls the setters.
`sh platform/p2000/build.sh tests`: all pass (19 + 3 + 2). `prescale.py --check`: ok. The desktop LIVI
binary still could not be compile-checked offline (as before), but no Rust API it uses changed.

## 5. Artifact
`.local/mrlivi-build/artifacts/openp2000-ui-armv7`, 17,305,244 bytes,
sha256 `16804c15afd110c5e0db5c5296cd591b4ac3a363d7852ce76600a8bb8f144135`
(previous: `2a1402943dfd2f7003478379294a388674b03085a293f6bb740c94bd36e181ba`). Not run on the unit.

## Owner decisions
- Sizes are fixed for 1280x480 at scale 0.8; a different screen would need `prescale.py` JOBS edited.
- Drop the embedded originals from the example binary (saves ~5 MB of flash) by giving the example its own defaults.
- Real saving is about 50-80 ms plus 14-21 MB; hardware timing is unmeasured.
