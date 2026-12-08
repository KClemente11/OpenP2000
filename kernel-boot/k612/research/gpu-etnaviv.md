# Vivante GPU on the ARK1668 and etnaviv on 6.12: findings and plan

Offline research, 2026-11-22. No unit was touched. Each claim is marked
**[verified]** (seen in a file or binary named here), **[inferred]** (reasoned
from verified facts) or **[recalled]** (general knowledge, not checked in this
session).

## Summary

- **Core:** a Vivante core used as a **2D-only engine** by everything the
  vendor ships for the ARK1668. Exact model (GC300, GC320, GC350 or similar)
  is not settled offline. Confidence that the vendor stack uses no 3D: high
  (verified). Confidence that the silicon has no 3D pipe: about 85 %
  (inferred).
- **etnaviv:** the 6.12 kernel driver would bind and drive a 2D-only core
  (its command parser knows the 2D states), but **Mesa's etnaviv driver needs
  the 3D pipe**, so there is no OpenGL ES and Slint's femtovg and Skia
  renderers cannot use it. 2D acceleration through etnaviv would need our own
  command-stream code plus buffer sharing with the display, and would be hard
  to combine with the CPU-drawn text. It is not worth doing now.
- **Recommendation:** make the software renderer fast first. Most of the
  1.2 s is probably not rasterisation at all. Use partial repaint, a cached
  shadow buffer in the display's own pixel format, copying only the changed
  rectangles, and `opt-level = 3` for the renderer crates instead of `"z"`.
  In parallel, run one read-only check on the stock system to settle the core
  model. Only a 3D pipe in that result would bring etnaviv/Mesa back into
  consideration.

## 1. Which core is it

### Evidence

| Source | Finding | Status |
| --- | --- | --- |
| Stock rootfs `usr/lib/` | The only GPU libraries are `libGAL.so` and an identical `libGAL.fb.so` (359 344 bytes, sha256 `9c20173b…`). There is **no** `libEGL`, `libGLESv1_CM`, `libGLESv2`, `libOpenVG`, `libGLSLC`, `libVSC`, `libCLC` or `libVDK` anywhere in the rootfs. | verified |
| `libGAL.so` exported names | 78 `gco2D_*`, 62 `gcoSURF*`, 67 `gcoHAL_*`, 39 `gcoVG_*`. It has **zero** `gco3D_*`, `gcoSHADER`/`gcSHADER`, `gcoTEXTURE`, `gcoINDEX`, `gcoVERTEX`, `gcoSTREAM` or `gcoBUFOBJ`. In the Vivante 5.x HAL, the 3D objects are not compiled into the HAL at all (the build's 3D option is off). A full 3D-capable 5.x `libGAL` is several times larger. | names verified; build-option reading inferred |
| Users of `libGAL` | `libarkcmn.so` imports only `gco2D_FilterBlitEx2`, `gco2D_SetClipping`, `gco2D_SetKernelSize`, `gco2D_Flush`, `gcoHAL_Get2DEngine`, `gcoHAL_Commit`/`Construct`/`Destroy` and `gcoOS_*` (video scaling and colour conversion). DirectFB's `gfxdrivers/libdirectfb_gal.so` ("Vivante GC 2D Accelerator Driver") is built on `gco2D_*`. Qt 4.7.4 QWS uses DirectFB. | verified |
| `libdirectfb_gal.so` strings | It contains a generic name table `GC300 GC400 GC410 GC450 GC500 GC530 GC600 GC700 GC800 GC1000` and logs `chipModel/chipRevision/chipFeatures` at run time. The table is only used for printing, so it says nothing about this chip. | verified |
| `/etc/profile` | `insmod galcore.ko registerMemBase=0xE0F00000 irqLine=32 contiguousSize=0x800000 physSize=0x80000000 powerManagement=0`: one core in the "major" slot, 8 MiB contiguous pool, power management off (galcore never gates the GPU clock). | verified |
| `galcore.ko` (3.4, 5.0.11.p5.28018, sha256 `1835b368…`) | A generic kernel HAL (contains `gckCONTEXT_*` and `_IdentifyHardware`, plus `irqLine2D`/`registerMemBase2D` parameters). It has no chip-specific table. Its debugfs file `gc/info` prints `model : %4x` / `revision : %4x`, and the 5.0.11 source in Limcet's tree (`gpu/vivante-5.0.11.p8.6/…/gc_hal_kernel_device.c:81`, `gc_info_show`) confirms this. | verified |
| Limcet 4.19 DT `ark1668.dtsi:770` | `gpu@e0f00000 { compatible = "arkmicro,vivante-hal"; reg = <0xe0f00000 0x1000>; interrupt-parent = <&vich>; interrupts = <0>; clocks = <&gpuclk>; }`. `gpuclk` is `sregs 0xE4900000 + 0x17C`, source select bits 11:8 (forced to 1 = `syspll`) and divider bits 14:12. It has **no** `enable-reg`/`enable-offset`, so the vendor clock driver knows no gate bit for the GPU. | verified |
| Limcet `ark1668e.dtsi:1026` | The sister ARK1668**E** has an **ARM Mali-400** (`arm,mali-400`) as its GPU. ArkMicro added a separate 3D GPU to the follow-on chip. | verified (DT); meaning inferred |
| Limcet buildroot | All eight ArkMicro board overlays (`ark1668-ft`, `ark1668_aofan`, `ark168`, `ark169`, …) and the `libgal` package ship only `libGAL.so`/`libGAL.fb.so`/`galcore.ko`. No vendor BSP for this SoC ships GLES. | verified |
| Our 4.19 stage 1 log (`validation/k419-stage1-run1-20261119/stage1-run1.txt`) | galcore printed only "GPU[0] hang, automatic recovery". The dump that would show `ChipModel=` did not appear. | verified |

### Conclusion

The core is used purely as a 2D blitter: fills, stretch and filter blits,
alpha blending and YUV conversion. Every piece of software in the vendor
ecosystem, the userspace HAL build, and the separate Mali GPU on the ARK1668E
all point the same way: the ARK1668 core has no usable 3D pipe. Probable
models are a GC300 or a GC320/GC350-class composition core (inferred, low
confidence on the exact number). A 3D core whose vendor never shipped GLES
cannot be ruled out offline. One read on the unit settles it.

### How to settle it on the unit (read-only, needs the user's go-ahead)

**Preferred: on the stock system.** galcore is loaded with
`powerManagement=0` and the UI is actively using the GPU, so its clocks are on.

```sh
# 1. No register access at all, if the stock 3.4 kernel has DEBUG_FS:
mount -t debugfs none /sys/kernel/debug 2>/dev/null; cat /sys/kernel/debug/gc/info
# 2. Otherwise BusyBox devmem (present: /sbin/devmem -> busybox), model and rev first:
devmem 0xE0F00020 32; devmem 0xE0F00024 32
```

**Full identity set**, as `etnaviv_hw_identify()` reads it (6.12
`etnaviv_gpu.c:334`, offsets from `state_hi.xml.h`, relative to
`0xE0F00000`):

| Offset | Register | Use |
| --- | --- | --- |
| `0x18` | `HI_CHIP_IDENTITY` | family in bits 31:24; family `0x01` means an old GC500 |
| `0x1C` | `HI_CHIP_FEATURE` | **bit 2 (`0x4`) PIPE_3D**, bit 9 (`0x200`) PIPE_2D (GC300 leaves it clear), bit 26 PIPE_VG |
| `0x20` / `0x24` | `HI_CHIP_MODEL` / `HI_CHIP_REV` | e.g. `0x320` / `0x5007` |
| `0x28` / `0x2C` | `HI_CHIP_DATE` / `HI_CHIP_TIME` | ECO quirks |
| `0x30` | `HI_CHIP_CUSTOMER_ID` | |
| `0x34` | `HI_CHIP_MINOR_FEATURE_0` | not present on GC300 rev < 0x2000 |
| `0x74`, `0x84`, `0x88`, `0x94`, `0xA0` | `MINOR_FEATURE_1..5` | read only if MINOR_FEATURE_0 has MORE_MINOR_FEATURES set |
| `0x48`, `0x80`, `0x8C`, `0x9C` | `HI_CHIP_SPECS`, `_2`, `_3`, `_4` | stream, register and shader counts (3D cores) |
| `0xA8` / `0xE8` | `HI_CHIP_PRODUCT_ID` / `HI_CHIP_ECO_ID` | **skip if model is `0x600` and rev is `0x19`**: etnaviv notes an external abort there |
| `0x00` / `0x04` | `HI_CLOCK_CONTROL` / `HI_IDLE_STATE` | state check only |

Also read `devmem 0xE490017C 32` (the GPU clock mux and divider) to get the
core clock rate for the DT's fixed clock.

**Clock gate:** no GPU gate bit is identified. The vendor `gpuclk` node has no
enable bit, and under 6.12 the module-gate registers `sregs 0x44/0x4C/0x50`
read `0xffffffff` (all on) during the decoder step
(`kernel-boot/k612/README.md`). On 6.12 after kboot, the GPU is in the state
the stock system left it in, clocked (inferred). Reading the identity
registers has no side effects. Doing it on the stock system avoids any doubt.

**Decision rule:** if `FEATURE & 0x4` is 0, the core is 2D-only and the 3D
path is closed for good. If it is set, see section 3.

## 2. etnaviv and Mesa support

- **Kernel (6.12, verified in source):** etnaviv binds any `"vivante,gc"`
  node (`etnaviv_gpu.c:1849`). It identifies the core from the registers
  above. Only GC400 (`0x400`), GC520, GC7000 and GC8000 variants have HWDB
  entries (`etnaviv_hwdb.c`). GC300/GC320 take their features from the
  registers, as on i.MX6 (whose GC320 `gpu_2d` etnaviv drives today
  [recalled]). The driver handles 2D-only cores explicitly:
  - `etnaviv_buffer.c:188/198` selects the 3D or 2D pipe by `PIPE_3D` /
    `PIPE_2D`.
  - `etnaviv_gpu.c:422–425` forces `PIPE_2D` for GC300, whose register lacks
    the bit.
  - `etnaviv_gpu.c:864` gives non-3D cores the simple linear-window path.
  - `etnaviv_gem_submit.c:443` accepts `ETNA_PIPE_2D` submits.
  - `etnaviv_cmd_parser.c` validates the 2D drawing-engine address states
    (`0x1200…0x1318`, `0x12800…`).
  - Cores with VG and FE2.0 are refused (`etnaviv_gpu.c:815`).

  It needs a `core` clock (`devm_clk_get`, not optional;
  `etnaviv_gpu.c:1896`), so a fixed-clock node is enough. It uses MMUv1 for
  old cores: a 2 MiB page table (`etnaviv_iommu.c:16`) plus a 512 KiB command
  suballocation (`etnaviv_cmdbuf.c:16`), both `dma_alloc_wc`, which fits the
  existing 64 MiB CMA pool.
- **Mesa (recalled, not checked here):** the gallium etnaviv driver refuses
  cores without the 3D pipe at screen creation. It only provides GLES on
  GC400/GC600/GC880/GC1000/GC2000/GC3000/GC7000-class cores. **No 3D pipe
  means no EGL/GLES**, so femtovg, Skia-GL and Slint's `backend-linuxkms` GL
  path are all out.
- **2D-only userspace on etnaviv** is limited to libdrm's `etnaviv` command
  streams written by hand. The precedent is xf86-video-armada's etnaviv 2D
  backend for the i.MX6 GC320 [recalled]. Mesa does not do 2D.

## 3. If the read shows a 3D pipe (unlikely): the full chain

| Piece | Work | Size and memory |
| --- | --- | --- |
| Kernel config from our allnoconfig base | `DRM`, `DRM_ETNAVIV`, `DRM_ETNAVIV_THERMAL=n`. Enabling `DRM` selects `I2C`, `HDMI`, `VIDEO`, `DMA_SHARED_BUFFER`, `SYNC_FILE` and `KCMP`. etnaviv selects `SHMEM`, `TMPFS`, `DRM_SCHED` and CMA (CMA and `DMA_CMA` are already on). `DRM_GEM_DMA_HELPER`/`DRM_KMS_HELPER` come with a display driver. | about +0.5–0.8 MB kernel image [inferred] |
| DT node | `gpu@e0f00000 { compatible = "vivante,gc"; reg = <0xe0f00000 0x1000>; interrupt-parent = <&vich>; interrupts = <0>; clocks = <&gpuclk_fixed>; clock-names = "core"; };`. `0x1000` matches the vendor DT. Every register etnaviv touches on a pre-MMUv2 core is below `0x700` (verified list: HI `0x00–0xE8`, PM `0x100–0x10C`, MC `0x400–0x480`, FE `0x654–0x66C`). | – |
| Display | etnaviv is render-only. The ARK LCD is fbdev, and rendered buffers must reach it. Option A: a small DRM/KMS driver for one ARK OSD layer (`drm_simple_display_pipe` or atomic helpers with GEM DMA, fixed mode from the existing DT timings). The vendor fbdev driver then cannot also own that layer (video layer `fb4` stays a problem). About 2–4 weeks. Option B: offscreen. Mesa surfaceless EGL on the etnaviv render node, then copy each frame (glReadPixels into a cached buffer, then memcpy dirty rows to `fb0`), or export the BO and teach the ARK driver to scan out a dma-buf by physical address (a contiguous dma-heap buffer is needed, since etnaviv shmem BOs are not contiguous). About 1–2 weeks, with a readback cost per frame. | – |
| Mesa | Cross-build with meson: `-Dgallium-drivers=etnaviv` (plus `kmsro` for option A), `-Dvulkan-drivers=`, `-Dllvm=disabled`, `-Dglx=disabled`, `-Dplatforms=` (surfaceless/GBM only). Needs a dynamic libc and a stick root filesystem (step 4 of `docs/KERNEL_612.md`); the current initramfs and static musl binary are not enough. | libgallium plus EGL/GLES/GBM about 8–15 MB on disk, RSS about 15–30 MB [inferred] |
| Slint | `backend-linuxkms` with `renderer-femtovg` (needs DRM/KMS, GBM, input through libinput or our own MCU events), or our own `Platform` using `slint::platform::femtovg_renderer::FemtoVGRenderer` with an `OpenGLInterface` on surfaceless EGL (option B). | femtovg glyph atlas and textures a few MB |

**Would it beat an optimised software renderer at 1280×480?** On a GC400-
or GC880-class core, it probably would for full-screen gradients and
animations, by perhaps 2–5× (inferred). It would not for small focus changes,
which partial software rendering already makes cheap. Total cost is about 4–8
weeks, about 30 MB of RAM out of 180 MiB, a dynamic userspace, and a DRM
display driver. It is worth it only if the software path, after the fixes in
section 4, still cannot hold about 10 fps for full-screen transitions.

**2D-only alternative (if FEATURE bit 2 is clear):** Slint 1.18 has the right
hook. `SoftwareRenderer::render_into_buffer(&mut impl TargetPixelBuffer)`
(feature `experimental` of `i-slint-renderer-software`) delegates
`fill_background`, `draw_rectangle` and `draw_texture` (scaled or rotated
images and alpha maps with `colorize`) to "hardware-provided 2D acceleration
units" (`target_pixel_buffer.rs`). A GC320-class engine could do solid fills,
image blits and stretches, and gradients (render a 1-pixel strip, then
stretch-blit it). The problems:

1. Text, paths and borders stay on the CPU, interleaved in painter's order, so
   each switch costs a submit and a wait.
2. The target must be both GPU- and CPU-visible and shared with the LCD. The
   fbdev mapping is `VM_PFNMAP`, so etnaviv userptr cannot import it. This
   needs a dma-buf path in the ARK driver or a DRM driver.
3. All the command-stream code is ours.

Estimate: 3–6 weeks for an uncertain gain. Defer. (The vendor `galcore` +
`libGAL` route could do the same blits but was set aside in
`docs/KERNEL_612.md`.)

## 4. The fast path: Slint's software renderer on this hardware

The unit's CPU is a Cortex-A5 at 690 MHz with NEON, a 128 KiB L2 and DDR at
426 MHz (`kernel-boot/README.md`, `docs/evidence/rnnoise-live-test.json`).
The panel is `fb0`, ARGB8888, stride 5120, at `0x0B400000`, outside Linux RAM.
The 6.12 driver maps it with `FB_IOMEM_HELPERS`, which makes the user mapping
write-combined, so reading it back is slow (inferred).

### What the current code does (`.local/mrlivi`, commit `d4ac9605`, `native/crates/livi-ui/examples/openp2000_simulator.rs`)

| Line(s) | Cost |
| --- | --- |
| 781 `MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer)` | Every frame repaints all 614 400 pixels. `NewBuffer` skips dirty tracking (`i-slint-renderer-software/lib.rs:1493`). |
| 548–552 | Allocates and zeroes a fresh 2.4 MB `Vec<PremultipliedRgbaColor>` per frame. Its 4-channel blend does an extra alpha calculation per pixel (`draw_functions.rs:874`). |
| 560–566 | 64-bit FNV hash over 1.8 M bytes on **every** frame. That is 32-bit ARM multiplies, even when nothing is dumped. |
| 1066–1101 `LinuxFramebuffer::write` | Per-pixel generic bit-field packing (3 scale operations per pixel), then **480 `pwrite` syscalls** of 5 KB into the device, for the whole screen, on every frame. |
| 542 `settle()` | Advances the clock up to 360×16 ms per command (cheap, but adds up with `state.json` written every command, line 605). |
| `platform/p2000/build.sh` `ui` | Profile `embedded` = `opt-level = "z"` + LTO (`native/Cargo.toml:84`). The pixel loops are size-optimised: no unrolling or vectorising, less inlining. `-C target-cpu=cortex-a5` without `+neon`: the `armv7-unknown-linux-musleabihf` target disables NEON by default [recalled]. |

The UI itself is heavy for a CPU rasteriser. It has 17 linear gradients,
including full-screen backdrops (`ui/app.slint:152`, `ui/theme.slint:21–23`
with 5–6 stops), plus 39 opacity, 48 border-radius, 78 `Text` and 40 `Image`
uses. `drop-shadow` (17 uses) is a no-op in the 1.18 software renderer
(`draw_box_shadow` is `// TODO`, `lib.rs:3059`), so it costs nothing and
shows nothing.

### Changes, in order of value per effort

1. **Measure first.** Wrap `draw_if_needed`/`render` and `fb.write` with
   `std::time::Instant` and put `render_ms`, `present_ms` and the returned
   `PhysicalRegion::bounding_box_size()` into the status JSON. Run once with
   `SLINT_DEBUG_PERFORMANCE=refresh_lazy,console`. This splits the 1.2 s
   between rendering, conversion and pwrite, hashing, and SSH/JSON overhead.
2. **Build profile.** Keep `"z"` for the binary but override the hot crates:
   `[profile.embedded.package.i-slint-renderer-software] opt-level = 3`, the
   same for `i-slint-core`, and add `-C target-feature=+neon` to the `ui`
   RUSTFLAGS. This is a one-line build change and probably a 2× or larger
   speedup of the rasteriser (inferred).
3. **Partial rendering with a persistent shadow buffer.**
   `RepaintBufferType::ReusedBuffer` at line 781. Keep one buffer for the
   program's lifetime (in `LinuxFramebuffer` or a `thread_local`, not a
   per-frame `vec!`). `r.render(&mut shadow, width)` returns the
   `PhysicalRegion` that changed; iterate `region.iter()` (up to 3 rectangles,
   `DirtyRegion::MAX_COUNT`) and copy only those rows and spans into the
   framebuffer. A focus move then repaints one or two tiles instead of the
   whole screen. Keep the shadow in cached RAM, never the write-combined
   mapping: Slint reads destination pixels to blend.
   (`RepaintBufferType::SwappedBuffers` is Slint's buffer-age mode. It is only
   needed when page-flipping `fb0`'s 1280×960 virtual area with
   `FBIOPAN_DISPLAY`, which the code deliberately does not do. `ReusedBuffer`
   plus a shadow is the equivalent of buffer age 1, as in Slint's own
   `linuxkms` `LinuxFBDisplay::map_back_buffer`, `swdisplay/linuxfb.rs`.)
4. **Render in the display's pixel format.** Add a `#[repr(transparent)]
   struct ArkXrgb(u32)` implementing `slint::platform::software_renderer::TargetPixel`.
   `from_rgb` sets `0xFF000000 | r<<16 | g<<8 | b`. `blend` does a 3-channel
   premultiplied blend that keeps the top byte `0xFF`, which also keeps the
   OSD alpha fix from `d4ac9605`. Copying dirty spans is then a plain
   `copy_from_slice` into an `mmap` of `/dev/fb0` (`libc::mmap`, opened
   once), with no per-pixel conversion and one memcpy per row. Check at
   start-up that the reported offsets are R16/G8/B0 (the stock
   `directfbrc` uses `pixelformat=ARGB`). Keep the current generic `write`
   as the fallback for any other layout.
5. **RGB565 (optional, needs the unit).** `Rgb565Pixel` is built into Slint
   (`draw_functions.rs:896`). It halves the bytes per pixel for rendering and
   copying, and its blend is cheaper. This needs the ARK OSD layer switched to
   16 bpp (`FBIOPUT_VSCREENINFO` on `fb0`, or the driver's default) and a
   check that the layer still shows with per-pixel alpha gone. Expect slight
   banding on the dark gradients. Measure after steps 2–4 before deciding.
6. **Line-by-line rendering** (`SoftwareRenderer::render_by_line` with a
   `LineBufferProvider`, `lib.rs:761`) saves memory, not time, and 2.4 MB is
   affordable. It is not recommended here except as an alternative to the
   shadow buffer if RAM gets tight.
7. **UI content.** Swap the full-screen multi-stop backdrop gradients for a
   solid colour or a pre-rendered 1280×480 image when running on the P2000
   (an `Image` blit is a copy, while a gradient is per-pixel interpolation).
   Avoid `opacity` on large containers and avoid animating large areas. Keep
   focus animations confined to the tile (the launcher already does this). In
   the simulator, drop the always-on frame fingerprint (compute it only when
   `--check` or a dump is requested) and write `state.json` only on request.

Expected outcome (inferred, to be confirmed by step 1): focus changes in the
tens of milliseconds, and full-screen page changes in a few hundred
milliseconds or less. That is likely enough for an iDrive-driven UI without
any GPU work.

## 5. Recommendation and next steps

**Do not start etnaviv work now.** Settle the core model with one read-only
look on the stock system, and put the effort into the software path.

1. **[offline]** Add timing to `openp2000_simulator.rs` (section 4, step 1) and
   the `opt-level = 3` + `+neon` build override (step 2).
2. **[offline]** Implement `ReusedBuffer` + persistent shadow + `ArkXrgb`
   pixel + mmap dirty-span copy (steps 3–4). Unit-test the pixel blend and
   span copy against the existing generic `write` on the host (the existing
   `framebuffer_tests` module is the place).
3. **[unit, read-only, needs go-ahead]** On the stock system:
   `cat /sys/kernel/debug/gc/info` (after mounting debugfs), or `devmem` on
   `0xE0F00020`, `0xE0F00024`, `0xE0F0001C`, `0xE0F00034`, and
   `0xE490017C`. Record the result in `docs/evidence/`.
4. **[unit, needs go-ahead]** Run the new build of the fork on 6.12 `fb0` and
   record `render_ms`/`present_ms` for a focus move and a page change.
5. **[offline]** Depending on 4: simplify gradients/opacity for the P2000
   theme (step 7). Try RGB565 (step 5) only if needed (it needs the unit for
   the layer format check).
6. **[decision]** If step 3 shows `FEATURE & 0x4` set and step 4 still falls
   short, plan the 3D chain in section 3: stick root filesystem first, then
   etnaviv + DT (offline build, unit load as a module), Mesa, and the
   display-path choice (A or B). If bit 2 is clear, close the etnaviv 3D
   question in `docs/KERNEL_612.md`. Revisit 2D acceleration through Slint's
   `TargetPixelBuffer` only if a specific operation (for example
   CarPlay-adjacent image scaling) dominates the profile.

## Main uncertainties

- Whether the silicon has a 3D pipe the vendor never used. All the evidence
  is indirect; step 3 settles it.
- Whether the stock 3.4 kernel has debugfs. If not, use the `devmem`
  fallback.
- The real breakdown of the 1.2 s. It includes SSH, JSON and file writes, and
  step 1 measures it before anything is optimised.
- The ARK OSD layer's behaviour in RGB565 and its reported channel offsets in
  32 bpp. Both need checking on the unit.
