// SPDX-License-Identifier: GPL-2.0
/*
 * ArkMicro ARK1668 I2S controller (CPU DAI), P2000 Linux 6.12 port.
 *
 * Port of ArkMicro's 4.19 driver (github.com/yogihybo/linux-arkmicro
 * fee2b89e, sound/soc/arkmicro/ark1668_i2s.c) to the 6.12 ASoC API. The
 * register writes and their order in stream start-up, hw_params, trigger and
 * probe are the 4.19 driver's; every deviation is marked "P2000:". What
 * changed in structure:
 *
 * - PCM: the generic dmaengine PCM (devm_snd_dmaengine_pcm_register) on
 *   mainline dw_dmac with the ARK1668 variant (patches/0009), instead of the
 *   4.19 driver's own PCM ops on the vendor's private dw_dma_cyclic_* calls.
 *   The position is still read from the DMA's memory-side address register,
 *   as stock ark_pcm_pointer() did, now through the DMA residue.
 * - The system register block (pad mux, I2S clock mux) is the node's second
 *   "reg" entry, mapped once at probe and not requested (other drivers map
 *   the same page), instead of ioremap(0xE4900000) on every stream open.
 *   Which block is the external/capture one comes from the vendor binding's
 *   "external-i2s" property instead of comparing the base with 0xE8200000.
 * - Removed: the 4.19 probe's writes to physical 0xE4A00000 + 0x1D8..0x1F0
 *   (the timer block; a mistranslation of the stock pad-mux writes, which
 *   ark_i2s_startup() already does at the right address, k419 patch 0006).
 * - Every pad-mux and clock-mux write is a read-modify-write as in 4.19;
 *   the driver logs when one changes the register (the vendor system
 *   normally left these bits set already). pad_mux=0 skips them.
 *
 * No clock framework: the I2S clock is a fixed 240 MHz clock (clk240mhz, the
 * 24 MHz crystal times 10, which sys 0x6C bits 0/2 = 0 select) and the
 * driver programs the sample-rate NCO itself (sys 0x174 / 0x178, "nco-reg").
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * sound/soc/arkmicro/ark1668_i2s.c):
 *
 *   ark_i2s.c -- ALSA SoC Audio Layer
 *
 *   Jack Tang <jacktang@astri.org>
 *
 *   MODULE_AUTHOR("Jack Tang, jacktang@astri.org");
 *   MODULE_DESCRIPTION("ARK I2S SoC Interface"); MODULE_LICENSE("GPL")
 *
 * Ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026.
 */
#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/io.h>
#include <linux/jiffies.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/timer.h>
#include <sound/dmaengine_pcm.h>
#include <sound/pcm.h>
#include <sound/pcm_params.h>
#include <sound/soc.h>

#include "ark1668_i2s.h"

#define DRV_NAME	"ark1668-i2s"

static bool pad_mux = true;
module_param(pad_mux, bool, 0444);
MODULE_PARM_DESC(pad_mux, "Write the I2S pad-mux bits at stream start as the vendor driver does (default 1)");

static int adcr0 = 0x1ff;
module_param(adcr0, int, 0644);
MODULE_PARM_DESC(adcr0, "ADCR0 value written at capture start (4.19: 0x1ff, max gain + mic enhance; -1: leave it, as stock 3.4). Writable at run time, read at each capture start");

struct ark_i2s_dev {
	struct device *dev;
	void __iomem *base;
	void __iomem *sys;
	void __iomem *nco;
	struct clk *clk;
	bool external;		/* the 0xE8200000 block ("external-i2s") */
	struct snd_dmaengine_dai_dma_data capture_dma_data;
	struct snd_dmaengine_dai_dma_data playback_dma_data;
	int master;
	u32 fmt;
	struct timer_list unmute_timer;
};

static void ark_rmw(void __iomem *reg, u32 clear, u32 set)
{
	writel((readl(reg) & ~clear) | set, reg);
}

/* P2000: read-modify-write of a system register, logged when it changes */
static void ark_sys_rmw(struct ark_i2s_dev *i2s, u32 off, u32 clear, u32 set)
{
	u32 old = readl(i2s->sys + off);
	u32 val = (old & ~clear) | set;

	writel(val, i2s->sys + off);
	if (val != old)
		dev_info(i2s->dev, "sys 0x%03x: 0x%08x -> 0x%08x\n", off, old, val);
}

static void i2s_poweron(struct ark_i2s_dev *i2s)
{
	ark_rmw(i2s->base + ARK_I2S_SACR0,
		ARK_I2S_SACR0_VREF_PD | ARK_I2S_SACR0_DAC_PD,
		ARK_I2S_SACR0_SARADC_POW_EN | ARK_I2S_SACR0_BCKD);	/* bit clock output */
}

static int ark_i2s_startup(struct snd_pcm_substream *substream,
			   struct snd_soc_dai *dai)
{
	struct ark_i2s_dev *i2s = snd_soc_dai_get_drvdata(dai);
	bool playback = substream->stream == SNDRV_PCM_STREAM_PLAYBACK;
	void __iomem *base = i2s->base;

	if (pad_mux) {
		if (i2s->external) {
			/* External I2S (I2S2/ADC block) pin mux */
			ark_sys_rmw(i2s, ARK_SYS_PAD_CTRL09, 0,
				    ARK_SYS_I2S2_BCLK | ARK_SYS_I2S2_SADATA | ARK_SYS_I2S2_SYNC);
			ark_sys_rmw(i2s, ARK_SYS_PAD_CTRL0A, 0, 7 << 8);
			ark_sys_rmw(i2s, ARK_SYS_PAD_CTRL0C, 0, ARK_SYS_I2S_MCLK_AUX);
			if (playback)	/* output mode for an external DAC */
				ark_sys_rmw(i2s, ARK_SYS_PAD_CTRL06, 0, ARK_SYS_I2S_DATA_DIR_OUT);
			else		/* input mode for an external ADC */
				ark_sys_rmw(i2s, ARK_SYS_PAD_CTRL06, ARK_SYS_I2S_DATA_DIR_OUT, 0);
		} else if (playback) {
			/* Internal I2S (I2S1/DAC block) */
			ark_sys_rmw(i2s, ARK_SYS_PAD_CTRL0C, 0, ARK_SYS_I2S_MCLK_AUX);
		}
	}

	if (playback) {
		/* enable, TX FIFO threshold, data select; DAC and VREF on */
		ark_rmw(base + ARK_I2S_SACR0,
			ARK_I2S_SACR0_DAC_PD | ARK_I2S_SACR0_VREF_PD,
			ARK_I2S_SACR0_I2SEN | ARK_I2S_SACR0_TFTH | ARK_I2S_SACR0_SARADC_DATA);
		ark_rmw(base + ARK_I2S_SAIMR, ARK_I2S_SAIMR_TFS | ARK_I2S_SAIMR_TUR, 0);
		ark_rmw(base + ARK_I2S_SAICR, 0, ARK_I2S_SAICR_TXCR | ARK_I2S_SAICR_TUR);
		ark_rmw(base + ARK_I2S_SAICR, ARK_I2S_SAICR_TXCR | ARK_I2S_SAICR_TUR, 0);
		ark_rmw(base + ARK_I2S_SACR0, 0, ARK_I2S_SACR0_TDMAENA);	/* TX DMA request */
		ark_rmw(base + ARK_I2S_SACR1, ARK_I2S_SACR1_DIS_PLAY, 0);	/* enable play */
		ark_rmw(base + ARK_I2S_DACR1, 0, ARK_I2S_DACR1_LRSW);	/* L/R channel switch */
	} else {
		ark_rmw(base + ARK_I2S_SACR0,
			ARK_I2S_SACR0_SARADC_VREF | ARK_I2S_SACR0_SARADC_DATA |
			ARK_I2S_SACR0_DACCLK_EDGE | ARK_I2S_SACR0_RDMAENA |
			ARK_I2S_SACR0_LOOPBACK | ARK_I2S_SACR0_BCKD | ARK_I2S_SACR0_SYNCD,
			ARK_I2S_SACR0_MIC_LINE_SEL | ARK_I2S_SACR0_SARADC_POW_EN |
			ARK_I2S_SACR0_SARADC_EN | ARK_I2S_SACR0_DAC_PD |
			ARK_I2S_SACR0_VREF_PD | ARK_I2S_SACR0_RFTH | ARK_I2S_SACR0_I2SEN);
		/*
		 * 4.19 settle time for the SAR ADC reference before RX DMA
		 * starts (a guess there, not from a datasheet). P2000: sleep
		 * instead of mdelay(); stream start-up may sleep.
		 */
		usleep_range(3000, 3500);
		ark_rmw(base + ARK_I2S_SAIMR, ARK_I2S_SAIMR_RFS | ARK_I2S_SAIMR_ROR, 0);
		ark_rmw(base + ARK_I2S_SAICR, 0, ARK_I2S_SAICR_RXCR | ARK_I2S_SAICR_ROR);
		ark_rmw(base + ARK_I2S_SAICR, ARK_I2S_SAICR_RXCR | ARK_I2S_SAICR_ROR, 0);
		ark_rmw(base + ARK_I2S_SACR0, 0, ARK_I2S_SACR0_RDMAENA);	/* RX DMA request */
		/* SAR ADC gain and mic enhance: 4.19 only, stock never wrote it */
		if (adcr0 >= 0)
			writel(adcr0, base + ARK_I2S_ADCR0);
		ark_rmw(base + ARK_I2S_SACR1, ARK_I2S_SACR1_DIS_REC, 0);	/* enable record */
	}

	return 0;
}

static int ark_i2s_hw_params(struct snd_pcm_substream *substream,
			     struct snd_pcm_hw_params *params,
			     struct snd_soc_dai *dai)
{
	struct ark_i2s_dev *i2s = snd_soc_dai_get_drvdata(dai);
	u32 rate = params_rate(params);
	u32 step = 256 * 2, modulo;

	dev_dbg(i2s->dev, "hw_params stream=%d rate=%u period_size=%u periods=%u format=%d\n",
		substream->stream, rate, params_period_size(params),
		params_periods(params), params_format(params));

	if (!i2s->nco)
		return 0;

	/* mclk = rate * 256, mclk = freq * step / (2 * modulo) */
	modulo = clk_get_rate(i2s->clk) / rate;
	writel((step << 16) | modulo, i2s->nco);

	return 0;
}

static void ark_i2s_unmute_timer_cb(struct timer_list *t)
{
	ark_audio_mute(0);
}

static int ark_i2s_trigger(struct snd_pcm_substream *substream, int cmd,
			   struct snd_soc_dai *dai)
{
	struct ark_i2s_dev *i2s = snd_soc_dai_get_drvdata(dai);
	bool playback = substream->stream == SNDRV_PCM_STREAM_PLAYBACK;

	switch (cmd) {
	case SNDRV_PCM_TRIGGER_START:
	case SNDRV_PCM_TRIGGER_RESUME:
	case SNDRV_PCM_TRIGGER_PAUSE_RELEASE:
		/* mute, DMA starts, unmute 3 ms later (stock: 2.5 ms delay) */
		if (playback) {
			ark_audio_mute(1);
			mod_timer(&i2s->unmute_timer, jiffies + msecs_to_jiffies(3));
		}
		break;
	case SNDRV_PCM_TRIGGER_STOP:
	case SNDRV_PCM_TRIGGER_SUSPEND:
	case SNDRV_PCM_TRIGGER_PAUSE_PUSH:
		if (playback) {
			timer_delete(&i2s->unmute_timer);
			ark_audio_mute(1);
		}
		break;
	default:
		return -EINVAL;
	}

	return 0;
}

static int ark_i2s_set_fmt(struct snd_soc_dai *dai, unsigned int fmt)
{
	struct ark_i2s_dev *i2s = snd_soc_dai_get_drvdata(dai);

	/* Recorded only, as in 4.19; nothing in the hardware depends on it. */
	if ((fmt & SND_SOC_DAIFMT_FORMAT_MASK) == SND_SOC_DAIFMT_I2S)
		i2s->fmt = 0;

	/* P2000: 6.12 hands a CPU DAI the provider bits from its own side */
	switch (fmt & SND_SOC_DAIFMT_CLOCK_PROVIDER_MASK) {
	case SND_SOC_DAIFMT_BP_FP:
		i2s->master = 1;
		break;
	case SND_SOC_DAIFMT_BC_FP:
		i2s->master = 0;
		break;
	default:
		break;
	}

	return 0;
}

static int ark_i2s_dai_probe(struct snd_soc_dai *dai)
{
	struct ark_i2s_dev *i2s = snd_soc_dai_get_drvdata(dai);

	snd_soc_dai_init_dma_data(dai, &i2s->playback_dma_data,
				  &i2s->capture_dma_data);
	return 0;
}

static int ark_i2s_dai_remove(struct snd_soc_dai *dai)
{
	struct ark_i2s_dev *i2s = snd_soc_dai_get_drvdata(dai);

	timer_delete_sync(&i2s->unmute_timer);
	return 0;
}

#define ARK_I2S_RATES \
	(SNDRV_PCM_RATE_11025 | SNDRV_PCM_RATE_16000 | SNDRV_PCM_RATE_22050 | \
	SNDRV_PCM_RATE_32000 | SNDRV_PCM_RATE_44100 | SNDRV_PCM_RATE_48000 | \
	SNDRV_PCM_RATE_64000 | SNDRV_PCM_RATE_88200 | SNDRV_PCM_RATE_96000 | \
	SNDRV_PCM_RATE_176400 | SNDRV_PCM_RATE_192000 | SNDRV_PCM_RATE_8000)

static const struct snd_soc_dai_ops ark_i2s_dai_ops = {
	.probe		= ark_i2s_dai_probe,
	.remove		= ark_i2s_dai_remove,
	.startup	= ark_i2s_startup,
	.trigger	= ark_i2s_trigger,
	.hw_params	= ark_i2s_hw_params,
	.set_fmt	= ark_i2s_set_fmt,
};

/*
 * P2000: S16_LE stereo only. 4.19 advertised S24/S32 and mono on the DAI but
 * its PCM accepted S16_LE only, and the FIFO takes one 32-bit word per
 * frame (DMA width 4 bytes), so 16-bit mono would play two samples per
 * frame. Mono and other formats are converted in userspace (plug, PipeWire).
 */
static struct snd_soc_dai_driver ark_i2s_dai = {
	.playback = {
		.channels_min	= 2,
		.channels_max	= 2,
		.rates		= ARK_I2S_RATES,
		.formats	= SNDRV_PCM_FMTBIT_S16_LE,
	},
	.capture = {
		.channels_min	= 2,
		.channels_max	= 2,
		.rates		= ARK_I2S_RATES,
		.formats	= SNDRV_PCM_FMTBIT_S16_LE,
	},
	.ops = &ark_i2s_dai_ops,
	.symmetric_rate = 1,
};

/* The 4.19 driver's ark1668_pcm_hardware (channels: see above) */
static const struct snd_pcm_hardware ark1668_pcm_hardware = {
	.info			= SNDRV_PCM_INFO_MMAP | SNDRV_PCM_INFO_MMAP_VALID |
				  SNDRV_PCM_INFO_PAUSE | SNDRV_PCM_INFO_RESUME |
				  SNDRV_PCM_INFO_INTERLEAVED | SNDRV_PCM_INFO_BLOCK_TRANSFER,
	.formats		= SNDRV_PCM_FMTBIT_S16_LE,
	.rates			= ARK_I2S_RATES,
	.rate_min		= 8000,
	.rate_max		= 192000,
	.channels_min		= 2,
	.channels_max		= 2,
	.buffer_bytes_max	= 64 * 4096,
	.period_bytes_min	= 64,
	.period_bytes_max	= 4096,
	.periods_min		= 1,
	.periods_max		= 64,
};

static const struct snd_dmaengine_pcm_config ark_i2s_pcm_config = {
	.prepare_slave_config	= snd_dmaengine_pcm_prepare_slave_config,
	.pcm_hardware		= &ark1668_pcm_hardware,
	.prealloc_buffer_size	= 64 * 4096,
};

static const struct snd_soc_component_driver ark1668_i2s_component = {
	.name			= DRV_NAME,
	.legacy_dai_naming	= 1,
};

static int ark1668_i2s_drv_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct ark_i2s_dev *i2s;
	struct resource *mem, *sys;
	u32 val;
	int ret;

	i2s = devm_kzalloc(dev, sizeof(*i2s), GFP_KERNEL);
	if (!i2s)
		return -ENOMEM;

	i2s->dev = dev;
	timer_setup(&i2s->unmute_timer, ark_i2s_unmute_timer_cb, 0);
	i2s->external = of_property_read_bool(dev->of_node, "external-i2s");

	i2s->base = devm_platform_get_and_ioremap_resource(pdev, 0, &mem);
	if (IS_ERR(i2s->base))
		return PTR_ERR(i2s->base);

	/* Shared with other drivers: map, do not request */
	sys = platform_get_resource(pdev, IORESOURCE_MEM, 1);
	if (!sys)
		return dev_err_probe(dev, -EINVAL, "no system register block (second reg)\n");
	i2s->sys = devm_ioremap(dev, sys->start, resource_size(sys));
	if (!i2s->sys)
		return -ENOMEM;

	/* I2S clock mux to clk240mhz (4.19 comment: "release soft reset") */
	ark_sys_rmw(i2s, ARK_SYS_I2S_CLK_SEL, i2s->external ? BIT(0) : BIT(2), 0);

	if (!of_property_read_u32(dev->of_node, "nco-reg", &val)) {
		i2s->nco = devm_ioremap(dev, val, 4);
		if (!i2s->nco)
			return -ENOMEM;
	}

	i2s->clk = devm_clk_get_enabled(dev, NULL);
	if (IS_ERR(i2s->clk))
		return dev_err_probe(dev, PTR_ERR(i2s->clk), "no i2s clock\n");

	i2s->playback_dma_data.addr = mem->start + ARK_I2S_SADR;
	i2s->playback_dma_data.addr_width = DMA_SLAVE_BUSWIDTH_4_BYTES;
	i2s->playback_dma_data.maxburst = 16;
	i2s->capture_dma_data.addr = mem->start + ARK_I2S_SADR;
	i2s->capture_dma_data.addr_width = DMA_SLAVE_BUSWIDTH_4_BYTES;
	i2s->capture_dma_data.maxburst = 16;

	dev_set_drvdata(dev, i2s);

	ret = devm_snd_soc_register_component(dev, &ark1668_i2s_component,
					      &ark_i2s_dai, 1);
	if (ret)
		return dev_err_probe(dev, ret, "could not register DAI\n");

	ret = devm_snd_dmaengine_pcm_register(dev, &ark_i2s_pcm_config, 0);
	if (ret)
		return dev_err_probe(dev, ret, "could not register dmaengine PCM\n");

	i2s_poweron(i2s);

	dev_info(dev, "%s block at %pR, NCO %s, SACR0 0x%08x\n",
		 i2s->external ? "capture (external)" : "DAC", mem,
		 i2s->nco ? "set per stream" : "not set",
		 readl(i2s->base + ARK_I2S_SACR0));
	return 0;
}

static const struct of_device_id ark1668_i2s_match[] = {
	{ .compatible = "arkmicro,ark1668-i2s", },
	{ }
};
MODULE_DEVICE_TABLE(of, ark1668_i2s_match);

static struct platform_driver ark1668_i2s_driver = {
	.probe	= ark1668_i2s_drv_probe,
	.driver	= {
		.name		= DRV_NAME,
		.of_match_table	= ark1668_i2s_match,
	},
};
module_platform_driver(ark1668_i2s_driver);

MODULE_AUTHOR("Jack Tang <jacktang@astri.org>");
MODULE_DESCRIPTION("ArkMicro ARK1668 I2S (P2000 Linux 6.12 port)");
MODULE_LICENSE("GPL");
