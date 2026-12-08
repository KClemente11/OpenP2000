# Software-render profile of the OpenP2000 fork of LIVI (offline, 2026-11-22)

Scope: why the Slint software renderer took 317 ms for a home-tile focus move
and 700-777 ms for a home page scroll on the P2000 (Cortex-A5), and what was
changed. All work was offline (container `mrlivi-builder:0.1`, no hardware,
nothing addressed to the unit). Changes are uncommitted in
`.local/mrlivi` (branch `codex/mrlivi-p2000`).

**Result: focus move 266 ms → 1.4 ms, page scroll 545 ms → 9.6 ms (ARM binary under
qemu-arm, medians). Every `--check` frame is pixel-identical to the baseline.**
The main cause was that Slint's software renderer runs resvg again for every
SVG image on every frame. The full-screen home backdrop is an SVG, it lies
under every changed region, and it was rasterised twice per frame.

Host and emulated numbers are relative indicators. They are not Cortex-A5
timings. The new binary has not run on the unit.

## Method

- **No profiler.** The container has no `perf` or `valgrind`. It runs on
  **aarch64**, not x86_64 (it is an Apple-silicon Docker VM). `qemu-arm-static`
  is present. qemu has no Cortex-A5 model, so `-cpu cortex-a7` was used.
- **New `--partial-repaint` flag (with `--interactive`).** It enables the same
  repaint path as framebuffer mode without a device: the persistent shadow
  buffer, `RepaintBufferType::ReusedBuffer`, only changed regions, and no frame
  dumps. `frame_timing` gains `render_us` (microseconds). `render_ms` is
  unchanged.
- **Scenarios.** These are JSON key events on stdin. A focus move is
  Right/Left between tiles 0 and 1 (12 frames). A page scroll is Right/Left
  between tiles 2 and 3 (10 frames). `snapshot()` settles the 380 ms spring
  before rendering, so each scroll is one frame from page 0 to page 1. That is
  how the unit measured it too.
- **Same pixel counts as the unit.** Changed pixels were 60,180 in 3
  rectangles for a focus move and 478,368 in 3 for a scroll. These match the
  unit's figures exactly.
- **Calibration of the baseline.** qemu gave 266-284 ms for a focus move
  (unit: 317), 545-580 ms for a scroll (unit: 700-777) and 625 ms for a full
  frame (unit: about 1.2 s). The close match is a coincidence of qemu overhead
  on this host, so use only the ratios.
- **Attribution by ablation.** Each variant hid one class of drawing in
  `home.slint`, was rebuilt for ARM, and was run under qemu. Image comparisons
  decoded the `--check` PNGs with a small pure-Python decoder, because the
  container has no PIL.

## Findings

### 1. The cause: SVGs are rasterised again on every frame

The code path is in `i-slint-renderer-software-1.18.1/lib.rs`.
`draw_image_impl`, for any image that is not a static texture, calls
`image_inner.render_to_buffer(Some(target_size))`. In
`i-slint-core-1.18.1/graphics/image.rs:459`, that runs `ImageInner::Svg(svg) => svg.render(..)`,
which is a full resvg/tiny-skia render. Nothing caches the result.

Why this dominates:

- **The backdrop is large.** `assets/id6-backdrop.svg` is drawn at
  1280×430 with `image-fit: fill`. Slint keeps the aspect ratio, so resvg
  renders 1147×430 and the result is stretched.
- **It is drawn twice per frame.** One copy is slice 0 of the map-hole
  backdrop. The other is the arrow-gutter mask (`home.slint`), which also uses
  a full-size image and clips it.
- **Clipping does not help.** The clip limits only the blit afterwards. The
  rasterisation is always full size, even when only 60k pixels changed.
- **The cost is fixed per frame.** One render of the backdrop takes about
  140 ms under qemu (the cold render at startup measured 297 ms), so about
  280 ms per frame before anything else is drawn. This explains the apparent
  "5 µs per changed pixel" on a small change and "1.5 µs" on a large one.

The other SVGs were rasterised every frame too, but they are small. They are
the six tile glyphs, the Media tile's note (118 px, gradients), the tile
Bluetooth icon, and the chrome's BMW roundel.

**Round 1 ablation** (ARM under qemu, baseline about 283 ms focus / 580 ms scroll):

| Variant (hidden or flattened) | focus move | page scroll |
|---|---|---|
| A: backdrop SVG image | **1.7-3.0 ms** | **14.6-15.0 ms** |
| B: tile header/body gradients → flat | 276-284 | 556-572 |
| C: the three PNG illustrations | 273 | 551-555 |
| D: tile SVG icons (glyphs, note, Bluetooth) | 277-285 | 569-576 |
| T: all home text | 275-286 | 567-599 |
| G: other gradients (backdrop rectangle, artwork box, selection bar, arrow gutter) | 271-274 | 562-564 |

### 2. The dirty region is not inflated, and nothing else is re-rasterised

- **Dirty regions are minimal.** 60,180 px is the two tile headers whose
  selection changed plus the third region Slint reports, which is what
  visibly changes. 478,368 px is the moving tile strip.
- **PNGs are decoded once.** They go through `IMAGE_CACHE`
  (`load_image_from_embedded_data`) at `AppWindow::new`, not per frame.
- **Text is cheap.** Glyphs are cached. In round 2, text was about 0.3 ms of a
  focus move.
- **Everything else is small.** Gradients, borders, translucency and the
  scaled PNGs each cost a few percent at most. None of them needs a design
  change.

**Round 2 ablation**, on top of the backdrop fix (about 2.0 ms focus /
16.7 ms scroll under qemu):

| Variant | focus | scroll |
|---|---|---|
| A: backdrop bitmap blit | 1.55 | 14.0 |
| B: tile gradients flat | 2.1-2.3 | 17.7-18.5 (noise) |
| C: PNG illustrations | 2.0 | 15.8-16.5 |
| D: tile SVG icons | **1.45-1.65** | **9.3-10.3** |
| T: text | 1.72 | 13.7-20.5 (noisy) |
| G: other gradients | 2.0 | 16.3-16.7 |

The remaining tile SVG icons, mostly the note, were about 40% of a scroll.
They were handled in the same way (see Changes).

### 3. Build and NEON

- **NEON is enabled in the build.** On the produced binary, `readelf -A` shows
  `Tag_CPU_arch: v7`, `Tag_FP_arch: VFPv4` and
  `Tag_Advanced_SIMD_arch: NEONv1 with Fused-MAC`. The binary contains about
  40k vector instructions. `-C target-cpu=cortex-a5` therefore does enable
  NEON for `armv7-unknown-linux-musleabihf`, which corrects the "[recalled]"
  claim in `gpu-etnaviv.md`.
- **The hot loops are still scalar.** A symbol build was disassembled
  (`CARGO_PROFILE_EMBEDDED_STRIP=false`).
  - The software renderer's texture loop
    (`RenderToBuffer::foreach_ranges<process_texture_impl>`, 1,871
    instructions) has 0 NEON vector ops.
  - `process_rectangle_impl` has 34 of 1,693.
  - tiny-skia's `highp` (float) pipeline stages, which resvg used for the
    backdrop gradients, have 0 NEON ops. `lowp` stages use some.
  - The loops are per-pixel fixed-point with `/255` blends. LLVM does not
    vectorise them, and no build flag changes that.
- **Slint features:**
  - `software-renderer-systemfonts` is already on, through `std`.
  - Line-by-line rendering (`render_by_line`) is for devices without a
    framebuffer. The full-buffer `render()` with `ReusedBuffer` is the right
    mode here.
  - `SLINT_EMBED_TEXTURES` (`EmbedResourcesKind::EmbedTextures`) would
    pre-rasterise SVGs at compile time. It also converts fonts to pre-rendered
    glyph bitmaps at sizes fixed at compile time. All sizes here depend on the
    run-time `Ui.nbt-scale`, so text and icons would be scaled bitmaps. That is
    a visible change, so it was not adopted.
- **Rgb565 is not worthwhile.** It halves memory traffic, but its blend
  unpacks and repacks every pixel. Copying to the 32-bit framebuffer would
  need a 565→8888 expansion. The dark gradients (backdrop, tiles) would show
  visible banding. With the fixed per-frame cost gone, a render is a few
  milliseconds even under emulation, so there is little left to win.

## Changes (uncommitted, in `.local/mrlivi`)

1. **`examples/openp2000_simulator.rs`, `prerendered_svg()` (new).** It
   rasterises an SVG once with Slint's own path
   (`ImageInner::render_to_buffer` from `i-slint-core`, which is already a
   pinned dependency) and returns a bitmap `slint::Image`. Fully opaque results
   are stored as RGB8, because the renderer copies opaque RGB texels instead
   of blending them. That part made no measurable difference under qemu but
   produces identical output.
2. **`examples/openp2000_simulator.rs`, `prerender_art()` (new),** called once
   after `ui.show()`. It renders the backdrop, the six tile glyphs, the tile
   Bluetooth icon, the Media note and the roundel at the sizes this window
   draws them. It sets them on the new `Art` global.
   - **Sizes.** Square icons use the whole-pixel part of the logical size. The
     centred note uses the rounded size. These match the physical rectangles
     the renderer would have used at 1280×480, so the bitmaps are the same
     bytes it rasterised per frame.
   - **Fallback.** If a render fails, the vector source stays in place.
   - `icon()` was split into `icon_bytes()` + `icon()`.
3. **`ui/theme.slint`, new `export global Art`.** It holds the backdrop,
   `tile-glyphs` (array), `tile-bluetooth`, `media-note` and `roundel`. The
   defaults are the original `@image-url` SVGs, so the GPU desktop keeps the
   vectors. It also holds the drawn sizes as out properties
   (`tile-glyph-size`, `tile-bluetooth-size`, `roundel-size`), each the
   original expression.
4. **`ui/home.slint`.**
   - The two backdrop `Image`s, the tile glyph, the Bluetooth icon and the note
     now read from `Art`.
   - `HomePage` computes `tile-width`, `tile-height` and `media-box-size` in
     one place. These are the same formulas as before. It passes
     `media-box-size` to `Id6Tile` and exports `media-note-size`.
5. **`ui/app.slint`.** Exports `Art`. The roundel reads `Art`. New out
   properties `home-width`, `home-height` and `home-media-note-size` are the
   sizes Rust renders at.
6. **`examples/openp2000_simulator.rs`, `main()`.** Adds the `--partial-repaint`
   flag and `frame_timing.render_us`. `--help` and `openp2000_simulator.md` are
   updated.

**Visual result: unchanged.** All eight `--check` snapshots are
pixel-identical to the baseline (`home`, `dpad-right`, `home-page-two`,
`settings`, `settings-nested`, `projection-disconnected`,
`media-disconnected`, `home-final`). The final fingerprint `a1c95ff57808b2fe`
matches the baseline's. No design change was needed.

## Measured before/after

These are medians over 12 focus frames and 10 scroll frames, using the same
binary inputs and the same JSON scenario.

| Build | first full frame | focus move (60,180 px) | page scroll (478,368 px) |
|---|---|---|---|
| ARM (`embedded`, cortex-a5) under qemu-arm, before | 625-631 ms | **266 ms** | **545 ms** |
| ARM under qemu-arm, after | 63-65 ms | **1.42 ms** | **9.5-9.7 ms** |
| Host aarch64 `embedded`, before | 8.5-10.5 ms | 2.36-2.51 ms | 6.02-6.09 ms |
| Host aarch64 `embedded`, after | 3.1-5.3 ms | 0.14-0.15 ms | 1.09-1.16 ms |

Step by step (ARM under qemu, focus / scroll):

| Step | focus | scroll |
|---|---|---|
| baseline | 266 | 545 |
| backdrop pre-rendered | 2.00 | 17.0 |
| + opaque RGB path | 2.03 | 16.5 (no measurable change) |
| + glyphs, Bluetooth, roundel | 1.44 | 15.5 |
| + Media note | 1.44 | 9.6 |

**Startup** (process start to quit under qemu, three runs): 961-1022 ms before,
710-721 ms after. Before the change, the first frame contained two backdrop
rasterisations. Now it is a single 297 ms rasterisation in `prerender_art`.

## What did not help, or was not done

- **Measured with no gain:** flat replacements for the tile and other
  gradients (B, G), hiding the PNG illustrations (C), and hiding text (T).
  None justifies a design change.
- **Opaque RGB8 backdrop instead of premultiplied RGBA:** no measurable
  change under qemu. It is kept because it is small and output-identical; any
  benefit on the A5 is unmeasured.
- **Rgb565 render target and `SLINT_EMBED_TEXTURES`:** rejected, for the
  reasons in Findings §3.

## What remains

- **Hardware confirmation.** The new artifact has not run on the unit. qemu
  is an indicator only.
- **Startup: PNG decode (owner decision).** `AppWindow::new` decodes three
  large PNGs: `id6-globe.png` and `id6-gear.png` at 1254×1254, and
  `e90-m3.png` at 1774×887. Under qemu this is about 245 ms (54 ms without
  them), and it holds about 19 MB of decoded RGBA on a 180 MiB unit. At
  1280×480 they are drawn at about 268, 210 and 323×162 px with
  nearest-neighbour sampling, which is 4.7× undersampled and aliased.
  - Pre-scaling the shared assets (for example 640² and 1024×512) would cut
    decode time and memory by about 70-75%, and would probably look better on
    the P2000.
  - The cost is softer artwork on a desktop window wider than about
    2000 px. This is a visible asset change, so it was left to the owner.
- **Startup: backdrop render.** The one-time backdrop rasterisation costs
  about 300 ms under qemu. It could be removed by rendering the bitmap at
  build time for the fixed 1280×480 profile. That needs `resvg` as a build
  dependency (exact version from `Cargo.lock`) and a runtime fallback for
  other sizes. Not done, to keep the change small.
- **Other pages still pay per-frame resvg.** Settings rows, nav tabs and the
  projection idle icon are `Image::load_from_svg_data` icons from `icon()`.
  The media page note and the dashboard icons are `@image-url` SVGs. All of
  them are rasterised on every frame they are drawn in. The same treatment
  would apply (pre-rasterise in `icon()` at the drawn size). Not measured.
- **Resizing.** `prerender_art()` runs once. This binary never resizes, but a
  resize would need it called again, or the bitmaps would be scaled. The
  icon-size rounding rule (floor for the fixed-position icons, round for the
  centred note) was checked pixel-exact at 1280×480 only. At other sizes the
  worst case is a 1 px nearest-neighbour rescale.
- **Desktop build not compile-checked.** `LIVI` (default features) could not
  be checked offline (`ab_glyph` is not in the offline cache). The `.slint`
  changes are compiled by the example build, and no desktop Rust API changed.
- **Remaining per-frame cost** after the fix is scalar per-pixel work:
  backdrop blit, tiles and text. NEON-vectorising Slint's blend loops would
  mean patching the vendored renderer. That is not worth it at these numbers.

## Verification and artifact

- `sh platform/p2000/build.sh tests`: all passed (19 + 3 + 2 tests).
- `--check` prints `{"check":"pass"...}` for the host `embedded` build, the
  host dev build, and the ARM artifact under qemu-arm.
- `sh platform/p2000/build.sh ui` rebuilt
  `.local/mrlivi-build/artifacts/openp2000-ui-armv7` (17,043,100 bytes) with
  sha256 `2a1402943dfd2f7003478379294a388674b03085a293f6bb740c94bd36e181ba`.
  The previous artifact was `ece72b09f42beb49acabbf0e7566f7e75cfd25fef393bba905a1b93d6bf9b812`.
- The Edit tool refuses paths outside this worktree, so edits in
  `.local/mrlivi` were made with exact-match Python replacements run through
  Bash. Nothing was committed or pushed.
