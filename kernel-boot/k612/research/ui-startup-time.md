# OpenP2000 UI start-up time (offline, 2026-11-22)

Scope: where the 2.7 s from process start to first frame goes in
`openp2000_simulator` (artifact `openp2000-ui-armv7`) on the P2000, and what was
removed. All work was offline in `.local/mrlivi` (branch `codex/mrlivi-p2000`,
base 08062d99, **uncommitted**), container `mrlivi-builder:0.1`, qemu-arm-static
`-cpu cortex-a7`. No hardware, no ssh, nothing addressed to the unit. The new
binary has **not run on the unit**.

**Result (emulated, medians of 7 runs, `main` entry to first frame written to
the framebuffer): 668 ms -> 119 ms (5.6x).** Counted in guest ARM instructions
(exact, independent of emulator timing noise) the whole start-up, including the
post-frame work, went from 827.5 M to 54.4 M instructions (15.2x). The unit
needed 2.7 s for the old 827 M instructions (3.3 ns each; its measured 124 ms
first full frame is 41.7 M instructions here, 3.0 ns each, so the ratio holds).
At that rate the new pre-first-frame CPU work is about 0.15 s, of which 124 ms
is the first full frame itself. The remaining unknown is page-in of the binary
from flash, which the new trace will show on the unit (`pre_main_ms` and the
`draw_if_needed` phase).

## 1. Where the time went (emulated, before)

Instrumented HEAD (`--startup-trace`, nothing else changed), 7 runs, median ms.
`d` is the phase, `t` is since `main` entry. First frame on screen is the
framebuffer write, t = 667.8.

| phase | d (ms) | % of 668 |
|---|---:|---:|
| main entry, args, framebuffer | 3.3 | 0.5 |
| platform + window creation | 4.7 | 0.7 |
| **`AppWindow::new`** (eagerly decodes the 3 full-size PNG defaults of `Art`, ~19 MB of pixels, parses the SVG defaults, registers the 4 embedded Roboto files) | **251.8** | **37.7** |
| `use_prescaled_art` (3 PNG decodes + premultiply: 6.5 + 2.4 + 3.0) | 12.0 | 1.8 |
| window size, plain properties, 5 nav SVG icons parsed | 1.4 | 0.2 |
| `Controller::new` (settings schema built, not needed for Home) | 15.0 | 2.2 |
| callbacks, `controller.home`, `show` | 1.9 | 0.3 |
| **`prerender_art`: backdrop SVG 282.1, note 11.0, roundel 11.4, Bluetooth 0.4, 6 glyphs 5.9** | **311.0** | **46.6** |
| snapshot setup (settle, 2.4 MB buffer) | 1.0 | 0.1 |
| **first render (`draw_if_needed`)** | **64.1** | **9.6** |
| framebuffer write | 0.3 | 0.0 |
| *after the frame is visible:* fingerprint 5.5, ready JSON 1.3, warm re-render 11.0 (trace only) | | |

Reading it: 85% of the time before the first frame was two things the
previous work left behind: the full-size PNG decode inside `AppWindow::new`
and the run-time SVG rasterisation. Settings schema is 2%, the render itself
10% (and the unit's measured 124 ms render is the only part of its 2.7 s that
was already near its floor).

Finding that changes the earlier reports: the 3 PNG *originals* were still
decoded at start-up even after the pre-scaled PNGs were added. `Art`'s
defaults are constants, and Slint builds a constant default when the global
is created: the generated `InnerArt::init` calls `load_image_from_embedded_data`
for every default, which decodes PNGs eagerly and parses SVGs
(`graphics/image/cache.rs`, `image.rs:load_from_data_with_cache_key`). This is
why `AppWindow::new` was 252 ms and peak memory was 21.5 MB above steady state.

### Where the first render goes (guest instructions, qemu `-d in_asm,exec`)

Symbolised build, tool in the session scratchpad, 41.7 M instructions in the
first render, 35.5 M in a warm re-render of the same frame: 64% texture blits and
gradient/rectangle fills (the backdrop is drawn twice per frame; the generic
per-pixel loops cost about 18 instructions per pixel), and ~15% one-time glyph
work (swash/zeno rasteriser 3%, skrifa outline load, read-fonts table access,
hashing). `AppWindow::new` is only **0.39 M** instructions once the eager
decode is gone, the nav icon parse 0.45 M, zeroing the 2.4 MB shadow buffer
0.54 M, and the post-frame fingerprint fold 11.1 M.

Caution about the emulated milliseconds: qemu translates code the first time it
runs, so cold, run-once code (the 6 MB of generated component init, `show`,
nav icon parse) takes 10-30 ms of emulated time for under 0.5 M instructions.
Those milliseconds are not unit costs. The unit's cost for them is about 1-2 ms
of CPU plus page-in of the code. The instruction counts, not the milliseconds,
are the reliable per-phase figure.

## 2. Changes

All for the P2000 build only. The desktop build keeps the vector and PNG
defaults, see section 6.

1. **`ui/theme.slint`, `Art` global.** Every default is now a binding (a
   ternary on a new `in property <bool> sources: true`) instead of a constant.
   A constant is built at global creation; a binding is evaluated only when
   read. The P2000 build replaces every property before anything reads it, so
   the originals are never decoded or parsed. This single change took
   `AppWindow::new` from 252 ms to 26 ms (emulated; 0.39 M instructions) and
   cut the peak resident set under qemu from 54.9 to 39.7 MB by itself (measured
   with only this change applied).
   Shared file, +10 lines, behaviour with `sources` left true is identical.
2. **Build-time pixels for the home SVGs** (`examples/openp2000_simulator.rs`:
   `rasterise_svg`, `art_jobs`, `art_image`, `bake_art`, `omart_bytes`;
   `platform/p2000/build.sh` new modes `art` and `art-check`;
   `examples/p2000-art/svg-*.omart`, `svg-sources.sha256`). Ten files, one per
   SVG at its drawn size: backdrop (1147x430 inside a 1280x430 box, opaque RGB,
   1,479,694 B), media note 118 px, roundel 36 px, Bluetooth 22 px, six tile
   glyphs 27 px. The baker is the example itself (`--bake-art DIR`), so the
   pixels come from exactly the code that rendered them at run time (same
   Slint `render_to_buffer`, resvg underneath, same sizes). `build.sh art`
   builds the ARM example, verifies the pinned SVG source hashes
   (`sha256sum -c`), and runs the baker under qemu-arm-static, so the bytes are
   those the ARM runtime would produce. `build.sh art-check` re-bakes into a
   scratch directory and `cmp`s every committed file (all 10 ok).
   Measured: the 311 ms `prerender_art` phase became 3.2 ms (the zero-copy wrap
   of 10 images, mostly the first `get_*` of the layout sizes); in instructions
   it is now negligible. At any other `--width/--height` the box size in the
   file does not match and the example falls back to rasterising at start-up
   (checked at 1024x600: identical output to the old binary).
3. **Raw premultiplied pixels instead of PNG for globe, gear and vehicle**
   (`p2000-art/prescale.py` writes `*.omart` next to the PNGs; the example's
   `use_prescaled_art` wraps them). Same bytes the old PNG decode plus
   premultiply `(c*a+127)/255` produced (the 3 PNGs are unchanged byte for byte;
   `prescale.py --check` verifies both). 12.0 ms emulated -> 0.4 ms. Uncompressed
   RGBA: 287,360 + 176,464 + 210,016 B against 251,753 B of PNG.
4. **Zero-copy images** (`baked_image`, `omart!`). Slint 1.18 has no public
   "wrap a static slice" constructor on `Image`, but `ImageInner::StaticTextures`
   (what `SLINT_EMBED_TEXTURES` generates) is public in `i-slint-core`, already
   a dependency of the example, and `slint::Image: From<ImageInner>`. A leaked
   `StaticTextures` with one `StaticTexture` points at the `include_bytes!` data
   (RGB or premultiplied RGBA, 64-byte header, pixels from offset 64). The
   renderer draws it with its static-texture path: no per-pixel pass, no copy,
   no heap, and pages only come in from the executable when drawn. The data is
   page aligned (`#[repr(align(4096))]`) so that it can be prefetched. Checked
   pixel-identical against the `SharedPixelBuffer` path (all snapshots,
   including the backdrop, which the renderer stretches from 1147 to 1280 px),
   and equal in executed instructions (section 5).
5. **`prefetch_baked_art`**: `madvise(MADV_WILLNEED)` on the 13 baked ranges at
   the top of `main`. Asynchronous readahead hint so the first render does not
   take a random-order page fault per few pages out of the mapped executable on
   flash (about 2.2 MB drawn from the file). **Unmeasured**: qemu-user has no
   flash, it is 0.2 ms and returns 0. If the unit trace shows it makes no
   difference it can be deleted (one function and one call).
6. **`Controller.settings` is lazy** (`OnceCell`, accessor `settings()`): the
   settings schema (`Settings::new(schema())`, 15.0 ms emulated) is built the
   first time Settings is opened, not at start-up.
7. **Nav tab and projection icons moved after the first frame**
   (`set_nav_icons`): five `Image::load_from_svg_data` calls (first one also
   initialises the SVG machinery, 11 ms emulated, 0.45 M instructions). Home
   draws none of them (checked: the first-frame image of a run without them is
   byte identical). They are set right after the first frame, before the
   interactive loop; under `--check` they are set before the checks.
8. **`--startup-trace` / `OPENP2000_STARTUP_TRACE`** (module `trace`): monotonic
   `t` (since `main`) and `d` (since previous mark) per phase on stderr, the
   process age at `main` from `/proc/self/stat` against `/proc/uptime`
   (`pre_main_ms`, 10 ms resolution, covers exec, loading, libc start), VmRSS
   and VmHWM after the first frame, and a warm full re-render (so first render
   minus warm render is the one-time work in it). Disabled cost: one relaxed
   atomic load per mark; the labels with a formatted name are only built when
   enabled.

Reduced first frame order, now: platform and window, `AppWindow::new`, install
13 baked images, `show`, render, framebuffer write; only then fingerprint, the
nav icons and the interactive loop.

## 3. Phase table after (emulated, 7 runs, median ms)

| phase | d (ms) | % of 118.6 |
|---|---:|---:|
| main entry, args, madvise | 3.7 | 3.1 |
| platform + window creation | 4.5 | 3.8 |
| `AppWindow::new` | 26.1 | 22.0 |
| 3 raster images (baked) | 0.4 | 0.3 |
| window size, plain properties, `Controller::new`, callbacks, home, `show` | 2.3 | 1.9 |
| 10 SVG images (baked) | 3.2 | 2.7 |
| snapshot setup | 1.1 | 0.9 |
| **first render** | **74.7** | **63.0** |
| framebuffer write | 0.3 | 0.3 |
| *after the frame:* fingerprint 5.7, ready 1.3, nav icons 10.4, warm re-render 13.1 | | |

Per run, first frame on screen (t at framebuffer write): before
684, 665, 668, 667, 662, 676, 700; after 119, 121, 121, 114, 111, 123, 115.
Process start to ready JSON, wall clock from outside including qemu's own start
(9 runs): 645 ms before (641-674), 115 ms after (109-116).

The first render is now 63% of the time and in emulation reads 75 ms against 64
before: it now pays the first-touch of 2.2 MB of read-only data and the cold
renderer code that the SVG rasteriser used to warm. In instructions it is the
same 41.7 M. Its floor on the unit is the measured 124 ms.

## 4. Snapshot comparison

`--check` on the old and the new ARM binary under qemu, 1280x480, all eight
snapshots decoded and compared channel by channel:

| snapshot | differing pixels | max channel diff | fingerprint |
|---|---:|---:|---|
| home | 0 | 0 | 1484eb0ed782c961 (same) |
| dpad-right | 0 | 0 | 8eaed8aae0823862 (same) |
| home-page-two | 0 | 0 | 649a86b728ba0e74 (same) |
| settings | 0 | 0 | ad080931eaa3a8e1 (same) |
| settings-nested | 0 | 0 | 891d051b8487f153 (same) |
| projection-disconnected | 0 | 0 | 953374a598a86a6b (same) |
| media-disconnected | 0 | 0 | d6072c521f9b68de (same) |
| home-final | 0 | 0 | 1484eb0ed782c961 (same) |

Also identical: the plain (non-interactive) first frame (`frame.rgb`), the
`--interactive --partial-repaint` ready fingerprint (9fee6a6a43f3527d), and a
1024x600 run (fallback path, rasterised at start-up). `--check` prints
`{"check":"pass",...}`. There is no rounding difference to quantify: the baked
pixels are the same bytes the run-time render produced. The pixel equality is
under qemu; the unit's hardware floating point could in principle round
resvg's output differently in the last bit, which cannot be seen offline.

## 5. Per-frame cost (must not regress)

`render_us`, same scenario as `ui-render-profile.md` (focus: Right/Left between
tiles 0 and 1, 12 frames of 60,180 px; scroll: tiles 2 and 3, 10 frames of
478,368 px), medians of per-run medians, 4 runs per binary:

| binary | focus | scroll |
|---|---:|---:|
| HEAD (before) | 1.39-1.44 ms | 9.5-9.9 ms |
| final | 1.49 ms | 11.7 ms |

That looks like a regression and it is not one. The executed instruction count
for the identical scenario (first frame plus 5 key frames, `-d in_asm,exec`)
is the same to 0.01%: before 977,032,939 total of which 827,494,505 start-up,
so 149.54 M for the frames; final 203,947,965 of which 54,388,105 start-up, so
149.56 M for the frames. And three further builds of the same logic showed it
is emulator layout noise: a build with a different (but equivalent) body of
`baked_image` ran the scroll in 9.4-9.5 ms with an instruction count equal to
the slow build's (203,951,242 against 203,947,012), another with 12 KB of
extra rodata ran 11.0 ms. qemu-user's time depends on where the translated
blocks land (jump cache conflicts), which changes by build; the zero-copy and
copy variants of one binary measured 9.46 and 9.53 ms. The per-frame work did
not change. On the unit only a measurement can say, and the executed
instructions say it will be the same.

## 6. Memory and size

Peak resident set (qemu process, `ru_maxrss`; an `--help` run of the same
binary is 12.0 MB, which is qemu itself), first frame then quit:

| | peak | after first frame | peak above qemu base |
|---|---:|---:|---:|
| before | 54.8 MB | 45.0 MB (VmRSS) | 42.8 MB |
| after | 33.6 MB | 33.9 MB (VmRSS = VmHWM) | 21.6 MB |

Peak equals steady state now: nothing is decoded or rendered in a temporary
buffer. For the unit expect the 21.5 MB start-up transient to disappear (39 MB
peak against 17.5 MB steady); the steady figure may rise by the part of the
2.2 MB of baked pixels that gets touched, as shared file-backed pages. The
trace prints VmRSS and VmHWM after the first frame.

Binary: 17,305,244 -> 19,336,884 bytes (+2,031,640, +11.7%). Baked files total
2,234,422 B (backdrop 1,479,694; rasters 673,840; the nine small ones
80,888), uncompressed, minus the 251,753 B of PNGs that are no longer embedded,
plus up to 4 KB of alignment padding for each of 13. Compression was not
used: inflate is the very cost removed, and the flash cost of 2.2 MB is below
what the unit spends on one frame. **Not removed:** the full-size originals
(`id6-globe.png` 2.15 MB, `id6-gear.png` 1.43 MB, `e90-m3.png` 1.58 MB and the
SVGs) are still embedded because the `Art` bindings reference them; they are
never read now, so they cost flash and file size but no RAM or time. Dropping
them (about 5.2 MB) needs the example to carry its own copy of the `Art` defaults
or a separate `.slint` import and was left as an owner decision.

## 7. Desktop path

Desktop LIVI never calls `use_prescaled_art`, `prerender_art`, `set_nav_icons`
or the baker (all in the example), and `Art.sources` stays true, so every
property evaluates to the same `@image-url` as before when first read:

```
export global Art {
    in property <bool> sources: true;
    in property <image> backdrop: sources ? @image-url("assets/id6-backdrop.svg") : @image-url("assets/id6-backdrop.svg");
    in property <image> globe: sources ? @image-url("assets/id6-globe.png") : @image-url("assets/id6-globe.png");
    in property <image> gear: sources ? @image-url("assets/id6-gear.png") : @image-url("assets/id6-gear.png");
    in property <image> vehicle: sources ? @image-url("assets/e90-m3.png") : @image-url("assets/e90-m3.png");
    ... (media-note, roundel, tile-bluetooth the same; tile-glyphs `sources ? [ six images ] : []`)
```

The desktop Rust target still cannot be compile-checked offline (crates absent
from the cache, as before); the `.slint` is compiled by the example build for
the same `app.slint`. `home.slint`, `app.slint`, `settings/view.slint` are not
touched by this change. The binding evaluates lazily on the GPU path too, on
first draw, instead of at global creation; the result is the same image.

## 8. Tried and rejected

- **Pre-stretching the backdrop to 1280x430** (the renderer stretches 1147 to
  1280 per draw). Read `draw_texture_line`: the per-pixel loop is identical for any
  scale (fixed-point step), only a division per line differs, so nothing to gain.
- **Embedded or pre-rasterised fonts.** There is no font loading to remove: the
  four Roboto files are registered from memory (inside the 0.39 M instruction
  `AppWindow::new`), and a syscall trace of the start-up shows no font directory
  probing, no `open` other than the output file. The one-time glyph work (about 6 M instructions,
  ~15% of the first render, an estimated 20 ms on the unit) is raster work done
  by Slint's vector font path on first use. `SLINT_EMBED_TEXTURES` /
  embedded glyphs fix sizes at compile time, but sizes here come from the run-time
  `Ui.nbt-scale`, so they would scale bitmaps (the reason it was rejected before).
  Not separable for fonts only.
- **Compressing the baked pixels**: not worth it, section 6.
- **Copying the baked data into a `SharedPixelBuffer`** (the straight
  `from_rgba8_premultiplied` route): same instructions and time as zero-copy,
  costs the memory and a pass. Kept zero-copy.
- **Rgb565, partial first frame**: unchanged from the earlier report.

## 9. Verification

- `sh platform/p2000/build.sh tests`: 19 + 3 + 2 passed (final tree).
  `cargo test --offline -p livi-ui-model` in the same container: 90 passed.
- `sh platform/p2000/build.sh art-check`: 10 of 10 ok. `prescale.py --check`: ok.
- `--check`: pass (ARM under qemu). Snapshots section 4.
- `sh platform/p2000/build.sh ui` builds without warnings from the example.
- Artifact: `.local/mrlivi-build/artifacts/openp2000-ui-armv7`, 19,336,884 bytes,
  sha256 `071032743652a7468a587ce44068ceaa0f0ddad4132eea3c10761ed158502379`
  (before: 17,305,244 bytes, sha256
  `fc2c8295fe4d001185657c532cf78bd2d681505ddeea7f30e3e245445c29969b`, HEAD
  rebuilt).

## 10. Getting the trace on the unit

Not run by me. With the same arguments the launcher normally passes, add the
flag (or set the variable); the trace goes to stderr, JSON stays on stdout:

```sh
/path/to/openp2000-ui-armv7 --width 1280 --height 480 --output /tmp/openp2000-ui \
  --framebuffer /dev/fb0 --interactive --startup-trace 2> /tmp/startup-trace.txt
# or: OPENP2000_STARTUP_TRACE=1 <the launcher's usual command> 2> /tmp/startup-trace.txt
```

Read `pre_main_ms` (time between exec and `main`, 10 ms resolution, kernel
exec and page-in of the binary; this is the part no emulation can predict),
`t=` at `snapshot: framebuffer write` (first frame, since `main`), the
`snapshot: draw_if_needed (render)` phase (it now includes the first read of the
baked pixels from flash, so compare against the 124 ms measured before, and use
the `warm full re-render` line for the pure draw cost), the `madvise` line, the
`memory after first frame` line, and `AppWindow::new`. Add `pre_main_ms` to
the `t=` value for the user-visible figure. The warm re-render and the memory
read happen after the frame is visible, but only with the trace on.

## 11. What remains

- **Hardware numbers**, in particular the page-in of the executable. If
  `pre_main_ms` or the render phase are large on the unit, the next steps
  are `madvise` on the code (or prelinking order) and a smaller binary (the 5.2 MB of
  unread originals; `strip` is already on).
- **The first render itself** (about 124 ms on the unit, 63% of what is left):
  two backdrop draws, tile gradients, text. It could only shrink by changing
  the design (fewer overlapping layers) or patching the vendored software
  renderer's per-pixel loops (scalar, no NEON). Not attempted.
- **Post-frame work before input is accepted**: the framebuffer fingerprint
  fold is 11.1 M instructions (about 35 ms on the unit) and the nav icons
  0.45 M plus code page-in. They run after the frame is visible but before the
  first key is read. The fold could be skipped on the first frame, or done lazily
  when state is asked for (changes `frame_fingerprint` semantics, so left alone).
- **Other pages** still rasterise SVG per frame (settings rows, nav tabs,
  projection idle icon, media note, dashboard): same technique applies
  (bake at their drawn sizes), not measured here; they are not on the start-up
  path any more.
- **Sizes are fixed for 1280x480 at scale 0.8.** A different panel needs
  `build.sh art` with `--width/--height` set (the baker takes the same flags)
  and `prescale.py` JOBS edited; until then the example falls back correctly
  but slowly. The bake tool runs under qemu, and its bytes were verified only
  against the same qemu run-time render.
- **The 5.2 MB of unread originals** in the binary (section 6).
- Nothing committed or pushed; `git status` in `.local/mrlivi` shows 5 modified
  files (`openp2000_simulator.rs`, `openp2000_simulator.md`, `prescale.py`,
  `theme.slint`, `platform/p2000/build.sh`) and 14 new files in
  `examples/p2000-art/` (13 `.omart`, 1 `svg-sources.sha256`).
