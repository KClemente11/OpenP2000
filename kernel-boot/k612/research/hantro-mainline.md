# Mainline Hantro (6.12) on the ARK1668 G1: implementation plan

Status: research and draft code, 2026-11-22. Nothing here has run on the unit.
The draft patch below **applies cleanly to pristine 6.12.118 and compiles**
(ARM, our `allnoconfig`-based option set, `VIDEO_HANTRO=m`, `W=1` warning-free
for the new file); that was checked in a throw-away container, not in our build.

Legend used throughout:

- **[read]** verified by reading the named source (6.12.118 tarball from the
  `p2000-k612-src` volume, Limcet 4.19 at `fee2b89e`, this repository, LIVI).
- **[built]** verified by building in a scratch container.
- **[inferred]** reasoning or memory, not checked against a source here.

Paths `verisilicon/...` mean `drivers/media/platform/verisilicon/...` in 6.12.118.

## Summary

1. The mainline G1 H.264 backend is the right code for this core. Every
   register field it programs for H.264 matches the vendor's own field table
   (`8170table.h`) bit for bit. The closest template is **SAMA5D4** (a G1-only
   decoder on a Cortex-A5 with one IRQ and one clock), trimmed to H.264 the way
   `imx8mm_vpu_g1_variant` drops the post-processor.
2. Three things differ from the other G1 SoCs and the variant handles them in
   its own file, without changing shared hantro code. There is no soft-reset
   register (`0x194` is past this 101-register core). There is no clock
   driver. The vendor library can leave the core busy, its interrupt pending,
   or the post-processor pipeline on.
3. Kconfig needs `ARCH_ARKMICRO` added to `VIDEO_HANTRO`'s platform list, plus
   five options. The media core adds 66.6 KB to the zImage and about 276 KB of
   modules [built].
4. The decoder outputs plain NV12 at `phys` and `phys + 1280*480`. That is
   exactly what the ARK video layer already shows from `libmfc` through
   `ARKFB_SET_FB_ADDR`. The least-effort display path is a LIVI sink that gets
   the dmabuf's physical address and calls that ioctl, with no copy. The
   long-term path is a DRM/KMS driver for the ARK LCD controller and `kmssink`.
5. Userspace needs GStreamer **≥ 1.24**: LIVI's `livi-video-player` builds
   gstreamer-rs with `v1_24`. The stack is gst core, plugins-base (app, video,
   allocators), plugins-bad (`v4l2codecs`, `videoparsersbad`, `libgstcodecs`,
   `libgstcodecparsers`), GLib and libgudev/libudev: about 9–11 MB unpacked,
   about 3.5–4.5 MB in an xz squashfs.

**Biggest risk:** the display and buffer-ownership path, not the decoder. The
vendor fbdev video layer has no dmabuf import and no "frame retired" signal.
LIVI must therefore keep each decoded GStreamer buffer alive until the layer
has latched the next one. If it does not, the decoder rewrites a frame that is
still on screen. Every later step depends on getting this right.

---

## 1. Does mainline G1 H.264 match this core? Which variant to copy?

### What the hardware is [read]

- `kernel-boot/k612/modules/hx170dec.c:58-73`: 60 decoder registers (swreg
  0–59) and 41 post-processor registers (swreg 60–100, PP interrupt register
  at `0xF0`). `swreg1` has IRQ_DIS = bit 4 (`0x10`), ABORT = bit 5 (`0x20`)
  and IRQ = bit 8 (`0x100`).
- The vendor field table, Limcet `linux/drivers/soc/arkmicro/hx170dec/8170table.h`
  (699 lines). It is the library-side register map for this "vdec6731" core.

### Mainline G1 layout vs the vendor table [read]

I compared `verisilicon/hantro_g1_regs.h` with `8170table.h` field by field
for everything `hantro_g1_h264_dec.c` writes:

| Field | Vendor `{swreg, width, lsb}` | Mainline macro | Match |
| --- | --- | --- | --- |
| DEC_IRQ / IRQ_DIS / DEC_E / RDY_INT | swreg1 bits 8 / 4 / 0 / 12 | `G1_REG_INTERRUPT` (0x004) bits 8/4/0/12 | yes |
| AXI_RD_ID, TIMEOUT_E, STRSWAP32, STRENDIAN, INSWAP32, OUTSWAP32, CLK_GATE, IN/OUT_ENDIAN, MAX_BURST | swreg2 (24,8) 23, 22, 21, 20, 19, 10, 9, 8, (0,5) | `G1_REG_CONFIG` (0x008) same bits | yes |
| DEC_MODE (28,4), WRITE_MVS_E 12, SEQ_MBAFF_E 10, PICORD_COUNT_E 9, AXI_WR_ID (0,8) | swreg3 | `G1_REG_DEC_CTRL0` (0x00c) | yes |
| PIC_MB_WIDTH (23,9), PIC_MB_HEIGHT_P (11,8), REF_FRAMES (0,5) | swreg4 | `G1_REG_DEC_CTRL1` | yes |
| START_CODE_E 31, INIT_QP (25,6), STREAM_LEN (0,24) | swreg6 | `G1_REG_DEC_CTRL3` (0x018) | yes |
| FRAMENUM_LEN (16,5), CABAC_E 31, BLACKWHITE_E 30 | swreg7 | `G1_REG_DEC_CTRL4` | yes |
| REFPIC_MK_LEN (17,11), IDR_PIC_ID (0,16) | swreg8 | `G1_REG_DEC_CTRL5` | yes |
| PPS_ID (24,8), REFIDX1_ACTIVE (19,5), POC_LENGTH (0,8) | swreg9 | `G1_REG_DEC_CTRL6` | yes |
| RLC/stream base, DEC_OUT_BASE, REFER0..15_BASE | swreg12, 13, 14–29 | `ADDR_STR` 0x030, `ADDR_DST` 0x034, `ADDR_REF(i)` 0x038+ | yes |
| REFER0_NBR… | swreg30–37 | `REF_PIC(i)` 0x078+ | yes |
| REFER_LTERM_E, REFER_VALID_E, QTABLE_BASE, DIR_MV_BASE | swreg38, 39, 40, 41 | `LT_REF` 0x098, `VALID_REF` 0x09c, `ADDR_QTABLE` 0x0a0, `ADDR_DIR_MV` 0x0a4 | yes |
| BINIT_RLIST_F0 (42: 0,5) … PINIT_RLIST_F3 (47: 25,5), BINIT_RLIST_F15 (47: 0,5) | swreg42–47 | `BD_REF_PIC(i)` 0x0a8+, `BD_P_REF_PIC` 0x0bc | yes |
| APF_THRESHOLD (0,14) | swreg55 | `REF_BUF_CTRL2` 0x0dc | yes |
| PP_PIPELINE_E bit 1, PP_IRQ bit 8, PP_IRQ_DIS bit 4 | swreg60 | `G1_REG_PP_INTERRUPT` = `G1_SWREG(60)` | yes |

The bus and endianness settings agree too. Mainline writes OUT_ENDIAN,
STRENDIAN, IN/OUT/STRSWAP32 and burst 16 (`hantro_g1_h264_dec.c:270-280`); the
vendor build config `deccfg.h` uses little-endian output and stream, all three
swap32 enables set, big-endian input data (IN_ENDIAN = 0) and burst 16. The
APF threshold also agrees: 8 in mainline, `REFBU_NONSEQ/REFBU_SEQ` = 8/1 in the
vendor config. There are two differences. Mainline sets AXI read and write
IDs to `0xff` where the vendor uses 0; that is harmless unless the
interconnect routes by ID [inferred]. And mainline writes only the registers
it uses, while the vendor library rewrites all 60 every picture.

**Mismatch: soft reset.** `hantro_g1_reset()` (`hantro_g1.c:32-39`) writes 1 to
`G1_REG_SOFT_RESET` = `0x194` (`hantro_g1_regs.h:303`), which is swreg101. Our
core ends at swreg100, and the vendor table has no such register. For G1 codecs it is
called only from the 2 s watchdog (`hantro_drv.c:119-133`; no other caller
of `codec_ops->reset` in the G1 paths). A write there probably does nothing, but it is an undocumented
offset. The variant replaces it with the vendor's abort (IRQ_DIS | ABORT in
swreg1).

**Product ID.** Mainline never reads the ID register (a grep for the ID and
`0x6731` in `verisilicon/` finds nothing) [read]. Whether the i.MX8MQ,
RK3288 and SAMA5D4 G1s also report `0x6731` is unverified. It does not
matter: compatibility follows from the register map above, and the variant
checks the ID itself.

**Capability.** The stock system decodes real CarPlay H.264 on this core, so
the profile and level CarPlay uses are within the hardware's synthesis
configuration. The variant logs swreg50 (synthesis config; vendor
`dwl_linux.c:291` reads the maximum width from bits 10:0) and swreg57 (fuses),
so the first probe records the actual limits.

### Variant comparison [read]

| Variant | File | Fit |
| --- | --- | --- |
| `sama5d4_vdec_variant` | `sama5d4_vdec_hw.c:115-128` | **Closest.** G1 decoder only, `dec_offset` 0, one IRQ, one clock, `hantro_g1_irq`, G1 H.264/MPEG-2/VP8, G1 post-processor (YUYV). Max size `FMT_HD` (1280x720). |
| `imx8mm_vpu_g1_variant` | `imx8m_vpu_hw.c:402-412` | Same decoder ops without a post-processor. That is the right model for "no PP". It uses i.MX block-control `.init` and three clocks. |
| `imx8mq_vpu_g1_variant` | `imx8m_vpu_hw.c:370-384` | Adds a post-processor and shared devices (with G2). Not needed. |
| `rk3288_vpu_variant` | `rockchip_vpu_hw.c:689-707` | Combined encoder and decoder, `dec_offset = 0x400`, two IRQs. Wrong shape. |
| `stm32mp25_vdec_variant` | `stm32mp25_vpu_hw.c` | Same idea as SAMA5D4 on a newer SoC. |

### What `arkmicro,ark1668-vdec` needs

| Field | Value | Why |
| --- | --- | --- |
| `dec_fmts` | NV12 (`HANTRO_MODE_NONE`) + `V4L2_PIX_FMT_H264_SLICE` (`max_depth = 2`) | H.264 is all CarPlay needs. MPEG-2 and VP8 can be added later with the G1 ops, if the fuse register allows. |
| frmsize | 48..1920 x 48..1088, step 16 (`FMT_FHD`) | 1280x480 = 80x30 MBs. 1080p is the usual G1 limit. Check swreg50 on first probe and drop to `FMT_HD` if it says 1280. |
| `postproc_*` | none | The ARK video layer reads NV12 directly. Without PP, hantro allocates no extra intermediate buffers (`hantro_postproc.c:185-250`), and the disable path is guarded by `postproc_ops` (`hantro_postproc.c:318,326`). |
| `codec` | `HANTRO_H264_DECODER` | |
| `codec_ops[H264]` | `hantro_g1_h264_dec_run`, `hantro_h264_dec_init/exit`, **own `.reset`** | See the soft-reset mismatch above. |
| `irqs` | one entry, **own handler** wrapping `hantro_g1_irq` | `num_irqs == 1`, so probe uses `platform_get_irq(pdev, 0)` and ignores the name (`hantro_drv.c:1173-1183`). The IRQ is requested **before** `.init` runs and before `vpu->m2m_dev` exists (`hantro_drv.c:1166-1203` vs `1228`). If the vendor library left a pending interrupt unmasked, `hantro_g1_irq` → `hantro_irq_done` → `v4l2_m2m_get_curr_priv(NULL)` would dereference NULL. The wrapper masks such a leftover and returns. |
| `clk_names`/`num_clocks` | 1 (`"vdec"`) | With one clock, probe calls `devm_clk_get(dev, NULL)`, so the DT must have a `clocks` property (`hantro_drv.c:1124-1132`). `num_clocks = 0` would make `devm_kcalloc` return `ZERO_SIZE_PTR` and the `clocks[0]` write would fault, so a clock is mandatory. |
| resets | none | `devm_reset_control_array_get_optional_exclusive` returns NULL with no `resets` property (`hantro_drv.c:1134`); `RESET_CONTROLLER` is off in our config. |
| `.init` | clock-gate check, product-ID check, log synth/fuse, mask decoder and PP, PP pipeline off | Same safety rules as our `hx170dec`. It is needed because mainline never writes PP registers when the variant has no PP, so a PP pipeline bit left on by `libmfc` would otherwise persist. |
| `reg_names`/`num_regs` | none | Probe maps resource 0 only (`hantro_drv.c:1144-1147`). The optional second `reg` (system block, shared with the MUSB glue) is mapped by `.init` with `of_iomap` (no region claim), read and unmapped. |

Other probe paths I checked [read]. The 32-bit DMA mask
(`hantro_drv.c:1159`) is fine: CMA is at `0x04000000`. With `CONFIG_PM`
off (it is off in our `.config`), runtime PM is a stub and the driver builds
[built]. Queues use `vb2_dma_contig` with requests enabled
(`hantro_drv.c:204-253`). Decode mode is frame-based only, Annex-B start
codes only (`hantro_drv.c:485-498`). Profiles are Baseline to High, excluding
Extended (`hantro_drv.c:501-508`).

## 2. Kconfig from `allnoconfig`

### Dependency chain [read]

- `MEDIA_SUPPORT` (`drivers/media/Kconfig:12`, needs `HAS_IOMEM`). With
  `EXPERT=n`, `MEDIA_SUPPORT_FILTER` defaults to `y` (line 25-27). Then
  `MEDIA_PLATFORM_SUPPORT` is **not** on by default (line 125-128) and must be
  enabled.
- `VIDEO_DEV` defaults on from `MEDIA_PLATFORM_SUPPORT` (line 160-165).
  `MEDIA_CONTROLLER` likewise (line 170-172), and hantro also selects it.
- `MEDIA_SUBDRV_AUTOSELECT` defaults on with the filter and **selects I2C and
  I2C_MUX** (line 40-45). Disable it unless I2C is wanted anyway.
- `MEDIA_PLATFORM_DRIVERS` (default y) → `V4L_MEM2MEM_DRIVERS` (no default;
  `platform/Kconfig:31`) → `VIDEO_HANTRO` (`verisilicon/Kconfig:5-16`). That
  needs one of `ARCH_MXC/ROCKCHIP/AT91/SUNXI/STM32` or `COMPILE_TEST`, so **a
  hook for `ARCH_ARKMICRO` is required** (in the patch). `VIDEO_HANTRO`
  selects `MEDIA_CONTROLLER`, `VIDEOBUF2_DMA_CONTIG`, `VIDEOBUF2_VMALLOC`,
  `V4L2_MEM2MEM_DEV`, `V4L2_H264`, `V4L2_JPEG_HELPER` and `V4L2_VP9`.
  `VIDEOBUF2_*` selects `DMA_SHARED_BUFFER` (`common/videobuf2/Kconfig`).
- The request API is no longer a separate option; it comes with
  `MEDIA_CONTROLLER` (`mc/Kconfig` has only `MEDIA_CONTROLLER_DVB`).
- Already on in our image: `CMA`, `DMA_CMA`, `COMMON_CLK` (for `fixed-clock`),
  `OF`, `MODULES` (`kernel-boot/build/k612/config`).

### Lines for `inner.sh` (proposed, not applied)

```sh
# after the existing 0002 git apply:
(cd "$S" && git apply /k612/patches/0003-media-hantro-ark1668-g1-h264.patch) || { echo "0003 does not apply" >&2; exit 1; }
# with the other --enable options:
for s in MEDIA_SUPPORT MEDIA_PLATFORM_SUPPORT MEDIA_PLATFORM_DRIVERS V4L_MEM2MEM_DRIVERS; do $C --enable "$s"; done
$C --disable MEDIA_SUBDRV_AUTOSELECT
$C --module VIDEO_HANTRO     # VIDEO_HANTRO_ARKMICRO defaults to y
```

Result of exactly this on top of a reduced copy of our option list, after
`olddefconfig` [built]:

```text
CONFIG_MEDIA_SUPPORT=y  CONFIG_MEDIA_SUPPORT_FILTER=y  CONFIG_MEDIA_PLATFORM_SUPPORT=y
CONFIG_VIDEO_DEV=y  CONFIG_MEDIA_CONTROLLER=y  CONFIG_MEDIA_PLATFORM_DRIVERS=y
CONFIG_V4L_MEM2MEM_DRIVERS=y  CONFIG_VIDEO_HANTRO=m  CONFIG_VIDEO_HANTRO_ARKMICRO=y
CONFIG_V4L2_MEM2MEM_DEV=m  CONFIG_V4L2_H264=m  CONFIG_V4L2_VP9=m  CONFIG_V4L2_JPEG_HELPER=m
CONFIG_VIDEOBUF2_CORE=m  CONFIG_VIDEOBUF2_V4L2=m  CONFIG_VIDEOBUF2_MEMOPS=m
CONFIG_VIDEOBUF2_DMA_CONTIG=m  CONFIG_VIDEOBUF2_VMALLOC=m  CONFIG_DMA_SHARED_BUFFER=y
# CONFIG_I2C is not set   # CONFIG_MEDIA_SUBDRV_AUTOSELECT is not set
```

Sizes [built]. The zImage is 1,121,848 bytes with media vs 1,055,256 without,
**+66.6 KB** (xz) for built-in videodev and mc. The modules, unstripped,
total 276 KB: `hantro-vpu.ko` 116 KB, `videobuf2-common` 47 KB,
`v4l2-mem2mem` 30 KB, `videobuf2-v4l2` 26 KB, `v4l2-vp9` 14 KB,
`videobuf2-dma-contig` 13 KB, `v4l2-jpeg` 10 KB, `videobuf2-vmalloc` 9 KB,
`v4l2-h264` 7 KB and `videobuf2-memops` 5 KB. Load order: vb2-common,
vb2-v4l2, vb2-memops, vb2-dma-contig, vb2-vmalloc, v4l2-mem2mem, v4l2-h264,
v4l2-vp9, v4l2-jpeg, hantro-vpu. The module alias is
`of:N*T*Carkmicro,ark1668-vdec` [built].

Keep `VIDEO_HANTRO=m`. A built-in hantro binds the node at boot, and
`hx170dec` (the known-good vendor path) could then never bind for A/B tests.
`MEDIA_SUPPORT=m` would also work if the zImage must not grow [inferred].

`verify.sh` needs updating (not done). It checks that the DT contains nothing
beyond the listed compatibles and the list of built modules.

## 3. Draft patch and device-tree node

### `kernel-boot/k612/patches/0003-media-hantro-ark1668-g1-h264.patch` (proposed)

It applies with `git apply` in `$S` exactly like 0002, and was checked with
`git apply --verbose` against the pristine tarball [built].

```diff
diff --git a/drivers/media/platform/verisilicon/Kconfig b/drivers/media/platform/verisilicon/Kconfig
--- a/drivers/media/platform/verisilicon/Kconfig
+++ b/drivers/media/platform/verisilicon/Kconfig
@@ -4,7 +4,7 @@
 
 config VIDEO_HANTRO
 	tristate "Hantro VPU driver"
-	depends on ARCH_MXC || ARCH_ROCKCHIP || ARCH_AT91 || ARCH_SUNXI || ARCH_STM32 || COMPILE_TEST
+	depends on ARCH_MXC || ARCH_ROCKCHIP || ARCH_AT91 || ARCH_SUNXI || ARCH_STM32 || ARCH_ARKMICRO || COMPILE_TEST
 	depends on V4L_MEM2MEM_DRIVERS
 	depends on VIDEO_DEV
 	select MEDIA_CONTROLLER
@@ -68,3 +68,11 @@
 	default y
 	help
 	  Enable support for STM32MP25 SoCs.
+
+config VIDEO_HANTRO_ARKMICRO
+	bool "Hantro G1 ArkMicro ARK1668 support"
+	depends on VIDEO_HANTRO
+	depends on ARCH_ARKMICRO || COMPILE_TEST
+	default y
+	help
+	  Enable support for the H.264 decoder of the ArkMicro ARK1668.
diff --git a/drivers/media/platform/verisilicon/Makefile b/drivers/media/platform/verisilicon/Makefile
--- a/drivers/media/platform/verisilicon/Makefile
+++ b/drivers/media/platform/verisilicon/Makefile
@@ -42,3 +42,6 @@
 
 hantro-vpu-$(CONFIG_VIDEO_HANTRO_STM32MP25) += \
 		stm32mp25_vpu_hw.o
+
+hantro-vpu-$(CONFIG_VIDEO_HANTRO_ARKMICRO) += \
+		ark1668_vdec_hw.o
diff --git a/drivers/media/platform/verisilicon/ark1668_vdec_hw.c b/drivers/media/platform/verisilicon/ark1668_vdec_hw.c
new file mode 100644
--- /dev/null
+++ b/drivers/media/platform/verisilicon/ark1668_vdec_hw.c
@@ -0,0 +1,168 @@
+// SPDX-License-Identifier: GPL-2.0
+/*
+ * Hantro G1 decoder of the ArkMicro ARK1668 (P2000 head unit)
+ *
+ * Product ID 0x6731, 60 decoder and 41 post-processor registers in the layout
+ * of hantro_g1_regs.h. H.264 only; the post-processor is not used, the
+ * decoder writes NV12 directly.
+ *
+ * Differences from the other G1 variants:
+ * - no soft-reset register (G1_REG_SOFT_RESET, 0x194, lies past the last
+ *   register of this core), so a hung job is aborted through the interrupt
+ *   register as the vendor hx170dec driver does;
+ * - no clock driver: the clock is a fixed-clock node and the three gate bits
+ *   in the shared system register block (second "reg" entry, optional) are
+ *   checked, never written, before the decoder is touched;
+ * - the vendor library may have left the decoder busy, its interrupt pending
+ *   or the post-processor pipeline enabled, so probe stops and masks both
+ *   units, and the interrupt handler ignores the line until the m2m device
+ *   exists.
+ */
+
+#include <linux/io.h>
+#include <linux/of_address.h>
+
+#include "hantro.h"
+#include "hantro_g1_regs.h"
+
+#define ARK1668_VDEC_PRODUCT_ID		0x6731
+#define G1_REG_ID			0x000
+#define G1_REG_INTERRUPT_DEC_ABORT	BIT(5)
+#define G1_REG_SYNTH_CFG		G1_SWREG(50)
+#define G1_REG_FUSE_CFG			G1_SWREG(57)
+
+/* Decoder clock gates ("mfcclk" in the vendor 4.19 device tree). */
+static const struct {
+	u16 reg;
+	u8 bit;
+} ark1668_vdec_gates[] = {
+	{ 0x44, 9 }, { 0x4c, 3 }, { 0x50, 22 },
+};
+
+static const struct hantro_fmt ark1668_vdec_fmts[] = {
+	{
+		.fourcc = V4L2_PIX_FMT_NV12,
+		.codec_mode = HANTRO_MODE_NONE,
+		.frmsize = {
+			.min_width = FMT_MIN_WIDTH,
+			.max_width = FMT_FHD_WIDTH,
+			.step_width = MB_DIM,
+			.min_height = FMT_MIN_HEIGHT,
+			.max_height = FMT_FHD_HEIGHT,
+			.step_height = MB_DIM,
+		},
+	},
+	{
+		.fourcc = V4L2_PIX_FMT_H264_SLICE,
+		.codec_mode = HANTRO_MODE_H264_DEC,
+		.max_depth = 2,
+		.frmsize = {
+			.min_width = FMT_MIN_WIDTH,
+			.max_width = FMT_FHD_WIDTH,
+			.step_width = MB_DIM,
+			.min_height = FMT_MIN_HEIGHT,
+			.max_height = FMT_FHD_HEIGHT,
+			.step_height = MB_DIM,
+		},
+	},
+};
+
+static void ark1668_vdec_reset(struct hantro_ctx *ctx)
+{
+	struct hantro_dev *vpu = ctx->dev;
+
+	vdpu_write(vpu, G1_REG_INTERRUPT_DEC_IRQ_DIS | G1_REG_INTERRUPT_DEC_ABORT,
+		   G1_REG_INTERRUPT);
+	vdpu_write(vpu, G1_REG_CONFIG_DEC_CLK_GATE_E, G1_REG_CONFIG);
+}
+
+static irqreturn_t ark1668_vdec_irq(int irq, void *dev_id)
+{
+	struct hantro_dev *vpu = dev_id;
+	u32 status = vdpu_read(vpu, G1_REG_INTERRUPT);
+
+	if (!(status & G1_REG_INTERRUPT_DEC_IRQ)) {
+		/* Not ours unless the (unused) post-processor raised it. */
+		if (!(vdpu_read(vpu, G1_REG_PP_INTERRUPT) & G1_REG_PP_IRQ))
+			return IRQ_NONE;
+		vdpu_write(vpu, G1_REG_PP_IRQ_DIS, G1_REG_PP_INTERRUPT);
+		return IRQ_HANDLED;
+	}
+
+	/* Left over from the vendor library, before the m2m device exists. */
+	if (IS_ERR_OR_NULL(READ_ONCE(vpu->m2m_dev))) {
+		vdpu_write(vpu, G1_REG_INTERRUPT_DEC_IRQ_DIS, G1_REG_INTERRUPT);
+		return IRQ_HANDLED;
+	}
+
+	return hantro_g1_irq(irq, dev_id);
+}
+
+static int ark1668_vdec_hw_init(struct hantro_dev *vpu)
+{
+	void __iomem *sys;
+	u32 id, missing = 0;
+	int i;
+
+	/* Shared with the USB glue, so mapped without claiming the region. */
+	sys = of_iomap(vpu->dev->of_node, 1);
+	if (sys) {
+		for (i = 0; i < ARRAY_SIZE(ark1668_vdec_gates); i++)
+			if (!(readl(sys + ark1668_vdec_gates[i].reg) &
+			      BIT(ark1668_vdec_gates[i].bit)))
+				missing |= BIT(i);
+		iounmap(sys);
+		if (missing)
+			return dev_err_probe(vpu->dev, -ENODEV,
+					     "decoder clock gated (mask %#x)\n",
+					     missing);
+	} else {
+		dev_warn(vpu->dev, "no system registers, clock gates not checked\n");
+	}
+
+	id = vdpu_read(vpu, G1_REG_ID);
+	if (id >> 16 != ARK1668_VDEC_PRODUCT_ID)
+		return dev_err_probe(vpu->dev, -ENODEV,
+				     "product ID %#x, expected %#x\n",
+				     id >> 16, ARK1668_VDEC_PRODUCT_ID);
+
+	dev_info(vpu->dev,
+		 "Hantro G1 %#x rev %u.%u.%u, synthesis %08x, fuse %08x\n",
+		 id >> 16, (id >> 12) & 0xf, (id >> 4) & 0xff, id & 0xf,
+		 vdpu_read(vpu, G1_REG_SYNTH_CFG),
+		 vdpu_read(vpu, G1_REG_FUSE_CFG));
+
+	/* Stop the decoder, mask both interrupts, post-processor pipeline off. */
+	vdpu_write(vpu, G1_REG_INTERRUPT_DEC_IRQ_DIS | G1_REG_INTERRUPT_DEC_ABORT,
+		   G1_REG_INTERRUPT);
+	vdpu_write(vpu, G1_REG_PP_IRQ_DIS, G1_REG_PP_INTERRUPT);
+
+	return 0;
+}
+
+static const struct hantro_codec_ops ark1668_vdec_codec_ops[] = {
+	[HANTRO_MODE_H264_DEC] = {
+		.run = hantro_g1_h264_dec_run,
+		.reset = ark1668_vdec_reset,
+		.init = hantro_h264_dec_init,
+		.exit = hantro_h264_dec_exit,
+	},
+};
+
+static const struct hantro_irq ark1668_vdec_irqs[] = {
+	{ "vdec", ark1668_vdec_irq },
+};
+
+static const char * const ark1668_vdec_clk_names[] = { "vdec" };
+
+const struct hantro_variant ark1668_vdec_variant = {
+	.dec_fmts = ark1668_vdec_fmts,
+	.num_dec_fmts = ARRAY_SIZE(ark1668_vdec_fmts),
+	.codec = HANTRO_H264_DECODER,
+	.codec_ops = ark1668_vdec_codec_ops,
+	.init = ark1668_vdec_hw_init,
+	.irqs = ark1668_vdec_irqs,
+	.num_irqs = ARRAY_SIZE(ark1668_vdec_irqs),
+	.clk_names = ark1668_vdec_clk_names,
+	.num_clocks = ARRAY_SIZE(ark1668_vdec_clk_names),
+};
diff --git a/drivers/media/platform/verisilicon/hantro_drv.c b/drivers/media/platform/verisilicon/hantro_drv.c
--- a/drivers/media/platform/verisilicon/hantro_drv.c
+++ b/drivers/media/platform/verisilicon/hantro_drv.c
@@ -742,6 +742,9 @@
 	{ .compatible = "st,stm32mp25-vdec", .data = &stm32mp25_vdec_variant, },
 	{ .compatible = "st,stm32mp25-venc", .data = &stm32mp25_venc_variant, },
 #endif
+#ifdef CONFIG_VIDEO_HANTRO_ARKMICRO
+	{ .compatible = "arkmicro,ark1668-vdec", .data = &ark1668_vdec_variant, },
+#endif
 	{ /* sentinel */ }
 };
 MODULE_DEVICE_TABLE(of, of_hantro_match);
diff --git a/drivers/media/platform/verisilicon/hantro_hw.h b/drivers/media/platform/verisilicon/hantro_hw.h
--- a/drivers/media/platform/verisilicon/hantro_hw.h
+++ b/drivers/media/platform/verisilicon/hantro_hw.h
@@ -402,6 +402,7 @@
 	ROCKCHIP_VPU_ENC_FMT_UYVY422 = 3,
 };
 
+extern const struct hantro_variant ark1668_vdec_variant;
 extern const struct hantro_variant imx8mm_vpu_g1_variant;
 extern const struct hantro_variant imx8mq_vpu_g1_variant;
 extern const struct hantro_variant imx8mq_vpu_g2_variant;
```

### Device-tree change (proposed, for `ark1668-p2000-spike.dts`)

The existing `vdec@e0900000` node gains the new compatible first and keeps
`on2,ark-vdec` as a fallback, so the same node serves either driver. Only one
can be bound at a time; `devm_platform_ioremap_resource` claims the region, so
the second bind fails cleanly. `hantro_disable_multicore()` uses the first
compatible string to find its "main core" (`hantro_drv.c:1008-1040`), which is
this node. `hx170dec` finds its resources by name (`"vdec"`, `"sys"`), and
hantro by index (0 = decoder, 1 = system block), so both work.

```dts
	/*
	 * Decoder clock ("mfcclk": system register 0x64 source/divider, gates
	 * 0x44 bit 9, 0x4c bit 3, 0x50 bit 22). 6.12 has no ARK clock driver;
	 * the vendor system leaves the clock running and the drivers only check
	 * the gates. hantro needs a clock handle but never reads the rate, so
	 * this value is nominal (fill in from 0x64 once read on the unit).
	 */
	vdecclk: clock-vdec {
		compatible = "fixed-clock";
		#clock-cells = <0>;
		clock-frequency = <200000000>;
		clock-output-names = "vdecclk";
	};

	/*
	 * Hantro G1 video decoder. "arkmicro,ark1668-vdec" binds the mainline
	 * hantro V4L2 driver (patches/0003); "on2,ark-vdec" the vendor-interface
	 * hx170dec module. Load one of the two, never both.
	 */
	vdec@e0900000 {
		compatible = "arkmicro,ark1668-vdec", "on2,ark-vdec";
		reg = <0xe0900000 0x1000>, <0xe4900000 0x1000>;
		reg-names = "vdec", "sys";
		interrupt-parent = <&vicl>;
		interrupts = <24>;
		clocks = <&vdecclk>;
	};
```

No `memory-region` is needed. hantro allocates through `dma_alloc_*`, which
uses the default CMA area: the existing `linux,cma` node is
`linux,cma-default` [read: DTS lines 52-63].

Alternatives considered for the clock:

- Optional clocks (`devm_clk_get_optional`) would mean changing shared
  `hantro_drv.c`, which is not worth it.
- A small gate-clock driver for the system block would be the "right" fix,
  but the clocks are on, and nobody else gates them on 6.12.

## 4. Getting frames onto the screen

### What the decoder hands out [read]

The CAPTURE format is single-plane NV12 from `v4l2_fill_pixfmt_mp`: bytesperline
1280, Y at offset 0, CbCr at 1280×480 = 921,600. hantro appends 64 bytes per
MB plus 32 bytes of motion vectors (`hantro_hw.h:486-509`,
`hantro_v4l2.c:336-342`), so each buffer is 1,075,232 bytes. Buffers come
from `vb2_dma_contig` (physically contiguous, from CMA) and are exported to
GStreamer as dmabufs.

The ARK video layer already shows exactly this layout from a physical address.
`kernel-boot/k419/tools/h264test.c:241,260-262` sets format `0x11` (NV12),
`y_addr = phys`, `cb_addr = phys + width*height`, then `ARKFB_SET_FB_ADDR`
(`_IOW('O', 42, …)`) on `fb4`. The vendor driver latches the new address in
its vsync interrupt (4.19 `ark1668_lcdfb.c:782-793`; ioctl at `:1714`), and
`ARKFB_WAITFORVSYNC` exists (`ark_lcdc_common.h:230`). That path has run on
6.12 at 30 fps (`kernel-boot/k612/README.md`, "Video layer").

### Least effort: zero-copy dmabuf → physical address → `ARKFB_SET_FB_ADDR`

LIVI builds `appsrc ! h264parse ! queue ! <decoder> ! queue max-size-buffers=2
leaky=downstream ! <sink>`. The decoder candidates start with
`v4l2slh264dec`, there is no `videoconvert` for hardware decoders, and the
sink is `waylandsink` unless overridden (`livi-video/src/codec.rs:52-91,
126-139, 141-157, 165-180`) [read]. So the P2000 needs a sink element (or an
appsink) and a sink override, with no other pipeline change.

1. **Sink.** Write `arkvideosink`, a small `GstVideoSink` subclass in Rust in
   LIVI, used via the existing `sink_override`. An `appsink` with a callback
   works for the prototype. Accept `video/x-raw,format=NV12`. In 1.24+,
   `v4l2codecs` may also offer `video/x-raw(memory:DMABuf),format=DMA_DRM`
   [inferred], so accept or ignore that explicitly.
2. **Physical address.** `gst_is_dmabuf_memory()` →
   `gst_dmabuf_memory_get_fd()` gives the dmabuf fd. Then either:
   - **(a) No kernel change, prototype only:** `mmap` the fd, read
     `/proc/self/pagemap` for the first page (needs root or `CAP_SYS_ADMIN`
     for PFNs), `phys = pfn << 12`. The buffer is contiguous, so the base is
     enough. Check that it lies in the CMA window `0x04000000-0x08000000`, as
     `h264test` does. Uncertain points [inferred]: a `remap_pfn_range` mapping
     still reports its PFN in pagemap, and the vb2 dmabuf `mmap` path works for
     buffers allocated with `DMA_ATTR_NO_KERNEL_MAPPING`.
   - **(b) Proper fix: a small kernel ioctl.** Add `ARKFB_SET_FB_DMABUF { int fd; u32 cb_offset; }` to
     the LCD driver (a new `patches/000x` on top of 0001). It does
     `dma_buf_get` → `dma_buf_attach(info->device)` →
     `dma_buf_map_attachment_unlocked(DMA_TO_DEVICE)`, requires
     `sgt->nents == 1`, and sets `y = sg_dma_address(sgl)` and
     `cb = y + cb_offset` through the existing `render_addr` latch. It keeps
     the attachment until the next latch and releases it from a workqueue, not
     from the vsync IRQ. With dma-direct and no IOMMU, the DMA address equals
     the physical address [inferred]. This also removes the need for root.
3. **Lifetime, the hard part.** Holding a dmabuf reference does **not** stop
   vb2 from reusing the buffer once GStreamer requeues it. The sink must
   therefore hold GstBuffer N until N+1 is on screen: set N+1, wait for one
   or two `ARKFB_WAITFORVSYNC`, then unref N. Whether the address takes effect
   at the latching vsync or the next frame is unverified, so wait two at first.
   The sink holds up to two buffers, so the CAPTURE pool must be DPB + 2
   (sink) + the leaky queue. Check v4l2codecs' pool sizing with
   `GST_DEBUG=v4l2codecs*:6`. Exhaustion shows as decoder stalls, not
   corruption [inferred].
4. **Layout check.** 480 is a multiple of 16, so the default `GstVideoInfo`
   NV12 layout (stride 1280, UV at 921,600) equals hantro's. v4l2codecs then
   has no reason to copy frames for a sink without `GstVideoMeta`. A size
   whose height is not a multiple of 16 would change that [inferred].

Memory [inferred from `hantro_v4l2.c:358-366` and DPB rules]. Bitstream
buffers default to w·h·2 = 1.2 MB each. CAPTURE buffers are about 1.03 MiB
each; with a level-derived DPB of up to 13 at 1280x480, plus about 4–6
extra, that is about 20 MiB. With about 5 MB of bitstream buffers, the total
is roughly 25 MiB of the 64 MiB CMA pool.

**Copy path (not recommended).** Mapped dmabufs on this non-coherent ARM are
non-cacheable for the CPU: `CONFIG_ARM_DMA_MEM_BUFFERABLE=y` and
`DMA_NONCOHERENT_MMAP=y` are set [read]; the resulting page attributes are
[inferred]. Copying 27.6 MB/s of NV12 out of uncached memory into a
`memalloc`/`fb4` buffer would likely cost tens of percent of the single A5.
Use it only as a fallback.

### Cleaner long-term path

Write a DRM/KMS driver for the ARK LCD controller (GEM DMA helpers, PRIME
import). It would have a primary XRGB8888 plane (OSD) for the Slint UI and an
NV12 overlay plane (video layer). Then:

- Video goes `v4l2slh264dec ! kmssink plane-id=<video plane>` with zero-copy
  dmabuf import and atomic page flips. Out-fences give the "retired" signal
  that fbdev lacks.
- Slint renders through its linuxkms backend or DRM dumb buffers.
- Two processes cannot both be DRM master. Either the video sink lives in the
  UI process (kmssink takes an `fd` property in recent versions [inferred]) or
  a small compositor owns KMS. LIVI's default `waylandsink` path suggests the
  compositor route on bigger boards.

The same DRM driver is also the precondition for etnaviv
(`docs/KERNEL_612.md`, plan step 3).

## 5. Userspace: versions, plugins, footprint

What is needed:

| Piece | Provides | Notes |
| --- | --- | --- |
| gst-plugins-bad `v4l2codecs` plugin | `v4l2slh264dec` | Element names come from devices found when the registry is built. The first stateless H.264 device is `v4l2slh264dec` [inferred]. **Load hantro before GStreamer first scans its registry**, or delete `~/.cache/gstreamer-1.0/registry*.bin`. |
| gst-plugins-bad `videoparsersbad` | `h264parse` | Converts LIVI's byte-stream to `alignment=au`. |
| gst-plugins-bad libs `libgstcodecs-1.0`, `libgstcodecparsers-1.0` | H.264 decoder base class, SPS/PPS/slice parsing | |
| gst-plugins-base `app` plugin + `libgstapp`, `libgstvideo`, `libgstallocators` | `appsrc`/`appsink`, video info, dmabuf memory | Debian's `libgstallocators` links `libdrm` [read]. |
| gstreamer core + `coreelements` | `queue`, `fakesink`, `filesrc` | |
| GLib (`glib`, `gobject`, `gmodule`), `libffi`, `libpcre2-8`, `zlib`; `liborc` optional (Debian's libgstvideo links it [read]) | | `gio` is **not** needed by these libraries: their `NEEDED` lists were checked on Debian arm64 [read]. |
| `libgudev-1.0` + `libudev` | v4l2codecs device enumeration | From memory, not checked against `meson.build` [inferred]. In Buildroot, libudev means eudev; udevd itself need not run, since libudev enumerates sysfs [inferred]. |
| debug only: `debugutilsbad` (`checksumsink`), `gst-launch-1.0`, `gst-inspect-1.0`, `v4l2-ctl` | | |

Versions:

- The stable H.264 stateless uAPI (kernel ≥ 5.11) needs GStreamer ≥ 1.20.
  1.18's v4l2codecs used the pre-stable controls [inferred].
- **LIVI requires ≥ 1.24.** `livi-video-player/Cargo.toml:12-18` enables
  gstreamer-rs 0.25 feature `v1_24` [read], and `livi-gst-host` depends on it.
  So Debian bookworm (1.22) is too old, while Debian trixie (1.26.2, the
  version in our local arm64 LIVI images [read]) is fine. For Buildroot,
  choose a release that ships 1.24 or newer; I did not check which Buildroot
  release ships which GStreamer.

Footprint for armv7 hard-float. These are measured arm64 sizes of the same
1.26.2 libraries from the local `livi-core-pi5-verify` image [read], used as
a proxy; ARM-mode armv7 code is similar or somewhat smaller [inferred].

| Library | arm64 size |
| --- | --- |
| libgstreamer 1.58 MB, libgstbase 0.60, coreelements 0.47 | 2.65 MB |
| libgstvideo 0.92, libgstapp 0.13, libgstallocators 0.07 | 1.12 MB |
| libglib 1.51, libgobject 0.46, libgmodule 0.07, libpcre2-8 0.66, libffi 0.07, libz 0.13 | 2.90 MB |
| liborc 0.80 (optional), libudev 0.33, libgudev 0.07, libdrm (~0.1) | ~1.3 MB |
| codecparsers, codecs, v4l2codecs, videoparsersbad, app plugin (not installed locally; estimate) | ~1.5–2 MB |
| C library (glibc ~1.5–2 MB, musl ~0.7 MB) | ~1–2 MB |

That totals **about 9–11 MB unpacked, or about 3.5–4.5 MB as an xz squashfs**
for the GStreamer video path alone. LIVI's own binaries, audio plugins and
any CarPlay crypto libraries come on top. RAM use at run time (GStreamer
heap and threads plus about 25 MiB of CMA buffers) has not been measured.

## 6. Risks, unknowns and test plan

### Risks and unknowns

1. **Display ownership (biggest).** See section 4. fbdev gives no retire
   signal and no dmabuf import, the latch timing is unverified, and the
   pagemap shortcut depends on kernel behaviour that is inferred, not read.
2. **Leftover hardware state.** The vendor library (stock system before kboot,
   or `hx170dec` in the same boot) can leave PP pipeline, tiled mode or
   pending IRQs. `.init` and the IRQ wrapper cover the known cases, and
   mainline rewrites swreg2–55 every picture.
3. **Vendor read-before-write.** The 4.19 `hx170dec` reads each register
   before writing it (`hx170dec.c:106-111`, reason unknown); mainline does
   not. The CRC test will show whether that matters. If it does, the fix
   lands in shared `hantro.h` (`vdpu_write*`) and should be guarded per
   variant.
4. **Two drivers, one node.** Built-in hantro would block the known-good
   vendor path. Use modules and load one at a time.
5. **Unused soft-reset register.** It is only replaced in our variant; the
   abort semantics on a hung job are unverified until a timeout is provoked
   (corrupt stream test).
6. **Single Cortex-A5.** GStreamer, h264parse, slice-header parsing and LIVI's
   decryption share one core. 30 fps at 1280x480 is light for the parser, but
   no measurement exists.
7. **Registry and enumeration.** v4l2codecs needs `/dev/media*` and libudev
   at registry build time. A rootfs without libudev will silently lack the
   element.
8. **Max size, profiles and fuses.** The `FMT_FHD` limit is assumed until
   swreg50/57 are read. CarPlay's own stream already decodes on this core, so
   the hardware is capable; only the advertised V4L2 limits could be wrong.
9. **`fixed-clock` rate.** The rate is nominal. Nothing reads it today, but a
   future devfreq or debugfs user would see a fake rate.

### Ordered test plan (cheapest first)

Every on-unit step needs its own go-ahead, as usual.

0. **Build only.** Add 0003, the DT change and the config lines; update
   `verify.sh` (new compatible, clock node, `CONFIG_VIDEO_HANTRO=m`, module
   magic for the ten media modules). Run `W=1 -Werror` for
   `ark1668_vdec_hw.o`. No unit action.
1. **Probe.** After the jump, with `hx170dec` *not* loaded, insmod the ten
   modules in the order of section 2. Expect `Hantro G1 0x6731 rev 2.57.8,
   synthesis …, fuse …` in dmesg, then `/dev/video0` and `/dev/media0`.
   Record the synth/fuse words and set `max_width`/`max_height` from them.
2. **Formats.** Run `v4l2-ctl -d /dev/video0 --all --list-formats-out
   --list-formats-ext --list-ctrls`, or a 50-line static C tool built like
   `k419/tools`: `QUERYCAP`, `ENUM_FMT` on both queues, `QUERYCTRL` for
   `V4L2_CID_STATELESS_H264_*`. Expect OUTPUT `S264`, CAPTURE `NV12`, decode
   mode frame-based and start code Annex-B. `media-ctl -p` should show the
   proc entity.
3. **Bit-exact decode of the existing clip.** Run GStreamer from the stick
   squashfs: `filesrc location=clip.h264 ! h264parse ! v4l2slh264dec ! appsink`.
   Use a small `p2000-gsttest crc` program that maps each `GstVideoFrame` and
   prints `crc N xxxxxxxx` over Y and UV (1280·480·3/2 bytes, ignoring the MV
   tail), the same format as `p2000-h264test crc`, then
   `diff` it against `kernel-boot/build/k419/h264/clip.crc` (300 lines). The
   fallback is `filesink` to stdout, cutting fixed-size records to their first
   921,600 bytes. Pass when all 300 match, there is no `frame processing
   timed out`, and `/proc/interrupts` line 24 counts 300.
4. **Speed.** Same pipeline with `fakesink sync=false`: wall time for 300
   frames and `top` CPU. That gives the decoder-only fps without display
   pacing (still unmeasured on the vendor path too).
5. **CarPlay-like profiles.** Build High-profile clips the same way
   `k419/h264/build.sh` does: `-profile:v high`, CABAC, 8x8 transform, with
   and without B-frames, plus a reference-heavy one with `-refs 4`. Generate
   CRCs on the Mac and compare. Optionally replay a captured CarPlay
   elementary stream.
6. **Show it.** Run the `arkvideosink` prototype (pagemap address →
   `ARKFB_INIT_VIDEO_DISPLAY` format `0x11` → `ARKFB_SET_FB_ADDR`, holding
   the previous buffer across vsync) on `fb4` with the LCD driver started.
   Check by eye for tearing or stale frames; log latch and vsync timing.
7. **Robustness.** Feed a truncated or corrupted stream (expect a watchdog
   timeout → our abort → recovery), stop and start the stream repeatedly, run
   a 30-minute loop and watch CMA use (`/proc/meminfo` CmaFree), then
   `rmmod`/`insmod` hantro and A/B against `hx170dec` in the same boot.

## Appendix: references

- 6.12.118: `verisilicon/Kconfig:5-70`, `Makefile:1-44`, `hantro.h:82-106` (variant
  struct), `hantro.h:403-427` (`vdpu_*`), `hantro_drv.c:47-253, 485-508,
  716-747, 1008-1040, 1077-1281`, `hantro_g1.c:14-39`,
  `hantro_g1_h264_dec.c:22-284`, `hantro_g1_regs.h:12-354`,
  `hantro_hw.h:23-37, 405-437, 486-509`, `hantro_v4l2.c:294-370`,
  `hantro_postproc.c:39-52, 185-250, 318-327`, `sama5d4_vdec_hw.c`,
  `imx8m_vpu_hw.c:370-412`, `rockchip_vpu_hw.c:669-707`,
  `drivers/media/Kconfig:12-268`, `drivers/media/platform/Kconfig:6-48`,
  `drivers/media/common/videobuf2/Kconfig`.
- Limcet 4.19 `fee2b89e`: `linux/drivers/soc/arkmicro/hx170dec/{8170table.h,
  deccfg.h, dwl_linux.c, dwl_linux.h}`, `linux/arch/arm/boot/dts/ark1668.dtsi`
  (`mfcclk` at line 306, `vdec0` at line 788),
  `linux/drivers/video/fbdev/arkmicro/{ark1668_lcdfb.c, ark_lcdc_common.h}`.
- This repository: `kernel-boot/k612/{README.md, inner.sh,
  ark1668-p2000-spike.dts, modules/hx170dec.c}`,
  `kernel-boot/k419/{tools/h264test.c, h264/build.sh}`,
  `kernel-boot/build/k612/config`, `docs/KERNEL_612.md`.
- LIVI: `native/crates/livi-video/src/codec.rs`,
  `native/crates/livi-video-player/Cargo.toml`; the fork's `docs/VIDEO.md`.
