// SPDX-License-Identifier: GPL-2.0
/*
 * ArkMicro ARK1668 internal sigma-delta DAC (codec), P2000 Linux 6.12 port.
 *
 * Port of ArkMicro's 4.19 driver (github.com/yogihybo/linux-arkmicro
 * fee2b89e, sound/soc/arkmicro/ark1668-sddac-codec.c). The DAC has no
 * registers of its own: its volume is DACR0 of the I2S block at 0xE4000000,
 * which this driver maps without requesting (the I2S driver owns the
 * region). Controls "Left Playback Volume" and "Right Playback Volume",
 * 0..127, the stock names. ark_audio_mute() writes DACR0 = 0 (mute) or the
 * cached volumes; the I2S driver calls it around stream start and stop.
 *
 * P2000 changes: the controls' put() returns whether the value changed (6.12
 * sends change events from that); the per-access printk(KERN_INFO) of 4.19
 * is dev_dbg; the no-op digital_mute callback is gone (6.12 has none; it was
 * a no-op in stock and 4.19); ioremap failure is checked against NULL.
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * sound/soc/arkmicro/ark1668-sddac-codec.c):
 *
 *   ARKDAC - ark digital-to-analog converter
 *
 *   MODULE_DESCRIPTION("ARK dac codec driver"); MODULE_AUTHOR("Sim");
 *   MODULE_LICENSE("GPL v2")
 *
 * Ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026.
 */
#include <linux/io.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <sound/soc.h>

#include "ark1668_i2s.h"

#define ARKDAC_RATES \
	(SNDRV_PCM_RATE_11025 | SNDRV_PCM_RATE_16000 | SNDRV_PCM_RATE_22050 | \
	SNDRV_PCM_RATE_32000 | SNDRV_PCM_RATE_44100 | SNDRV_PCM_RATE_48000 | \
	SNDRV_PCM_RATE_64000 | SNDRV_PCM_RATE_88200 | SNDRV_PCM_RATE_96000 | \
	SNDRV_PCM_RATE_176400 | SNDRV_PCM_RATE_192000 | SNDRV_PCM_RATE_8000)

struct ark_sddac {
	struct device *dev;
	void __iomem *base;
	unsigned int vol_l;
	unsigned int vol_r;
};

/* The one DAC instance, for ark_audio_mute() (stock exports the same) */
static struct ark_sddac *g_ark_sddac;

static int ark_sddac_get_l_playback_volume(struct snd_kcontrol *kcontrol,
					   struct snd_ctl_elem_value *ucontrol)
{
	struct snd_soc_component *component = snd_soc_kcontrol_component(kcontrol);
	struct ark_sddac *dac = snd_soc_component_get_drvdata(component);

	ucontrol->value.integer.value[0] = dac->vol_l & 0x7f;
	return 0;
}

static int ark_sddac_set_l_playback_volume(struct snd_kcontrol *kcontrol,
					   struct snd_ctl_elem_value *ucontrol)
{
	struct snd_soc_component *component = snd_soc_kcontrol_component(kcontrol);
	struct ark_sddac *dac = snd_soc_component_get_drvdata(component);
	unsigned int val = readl(dac->base + ARK_I2S_DACR0);
	unsigned int old = dac->vol_l;

	dac->vol_l = ucontrol->value.integer.value[0] & 0x7f;
	val &= ~ARK_I2S_DACR0_LVOL_MASK;
	val |= ARK_I2S_DACR0_LVOL(dac->vol_l);
	writel(val, dac->base + ARK_I2S_DACR0);

	dev_dbg(dac->dev, "left volume %u (DACR0 0x%x)\n", dac->vol_l, val);
	return dac->vol_l != old;
}

static int ark_sddac_get_r_playback_volume(struct snd_kcontrol *kcontrol,
					   struct snd_ctl_elem_value *ucontrol)
{
	struct snd_soc_component *component = snd_soc_kcontrol_component(kcontrol);
	struct ark_sddac *dac = snd_soc_component_get_drvdata(component);

	ucontrol->value.integer.value[0] = dac->vol_r & 0x7f;
	return 0;
}

static int ark_sddac_set_r_playback_volume(struct snd_kcontrol *kcontrol,
					   struct snd_ctl_elem_value *ucontrol)
{
	struct snd_soc_component *component = snd_soc_kcontrol_component(kcontrol);
	struct ark_sddac *dac = snd_soc_component_get_drvdata(component);
	unsigned int val = readl(dac->base + ARK_I2S_DACR0);
	unsigned int old = dac->vol_r;

	dac->vol_r = ucontrol->value.integer.value[0] & 0x7f;
	val &= ~ARK_I2S_DACR0_RVOL_MASK;
	val |= ARK_I2S_DACR0_RVOL(dac->vol_r);
	writel(val, dac->base + ARK_I2S_DACR0);

	dev_dbg(dac->dev, "right volume %u (DACR0 0x%x)\n", dac->vol_r, val);
	return dac->vol_r != old;
}

static const struct snd_kcontrol_new ark_sddac_snd_controls[] = {
	SOC_SINGLE_EXT("Left Playback Volume", 0, 0, 127, 0,
		       ark_sddac_get_l_playback_volume, ark_sddac_set_l_playback_volume),
	SOC_SINGLE_EXT("Right Playback Volume", 0, 0, 127, 0,
		       ark_sddac_get_r_playback_volume, ark_sddac_set_r_playback_volume),
};

static const struct snd_soc_dapm_widget ark_sddac_dapm_widgets[] = {
	SND_SOC_DAPM_OUTPUT("LOUT"),
	SND_SOC_DAPM_OUTPUT("ROUT"),
};

void ark_audio_mute(int mute)
{
	struct ark_sddac *dac = READ_ONCE(g_ark_sddac);

	if (!dac)
		return;

	if (mute)
		writel(0, dac->base + ARK_I2S_DACR0);
	else
		writel(ARK_I2S_DACR0_RVOL(dac->vol_r) | ARK_I2S_DACR0_LVOL(dac->vol_l),
		       dac->base + ARK_I2S_DACR0);
}
EXPORT_SYMBOL_GPL(ark_audio_mute);

/* Stock and 4.19: startup, shutdown, hw_params, sysclk, fmt do nothing */
static const struct snd_soc_dai_ops ark_sddac_dai_ops = {
};

static struct snd_soc_dai_driver ark_sddac_dai = {
	.name		= "ark-sddac-codec",
	.playback	= {
		.stream_name	= "Playback",
		.channels_min	= 1,
		.channels_max	= 2,
		.rates		= ARKDAC_RATES,
		.formats	= SNDRV_PCM_FMTBIT_S16_LE,
	},
	.ops		= &ark_sddac_dai_ops,
};

static int ark_sddac_codec_probe(struct snd_soc_component *component)
{
	struct ark_sddac *dac = snd_soc_component_get_drvdata(component);

	/* 4.19 writes the initial volume here (stock 3.4 did not) */
	writel(ARK_I2S_DACR0_RVOL(dac->vol_r) | ARK_I2S_DACR0_LVOL(dac->vol_l),
	       dac->base + ARK_I2S_DACR0);
	WRITE_ONCE(g_ark_sddac, dac);
	return 0;
}

static void ark_sddac_codec_remove(struct snd_soc_component *component)
{
	WRITE_ONCE(g_ark_sddac, NULL);
}

static const struct snd_soc_component_driver ark_sddac_component_driver = {
	.probe			= ark_sddac_codec_probe,
	.remove			= ark_sddac_codec_remove,
	.controls		= ark_sddac_snd_controls,
	.num_controls		= ARRAY_SIZE(ark_sddac_snd_controls),
	.dapm_widgets		= ark_sddac_dapm_widgets,
	.num_dapm_widgets	= ARRAY_SIZE(ark_sddac_dapm_widgets),
};

static int ark_sddac_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct ark_sddac *dac;
	struct resource *res;
	int ret;

	dac = devm_kzalloc(dev, sizeof(*dac), GFP_KERNEL);
	if (!dac)
		return -ENOMEM;
	dac->dev = dev;

	if (of_property_read_u32(dev->of_node, "left-volume", &dac->vol_l))
		dac->vol_l = 100;
	if (of_property_read_u32(dev->of_node, "right-volume", &dac->vol_r))
		dac->vol_r = 100;
	dac->vol_l &= 0x7f;
	dac->vol_r &= 0x7f;

	platform_set_drvdata(pdev, dac);

	res = platform_get_resource(pdev, IORESOURCE_MEM, 0);
	if (!res)
		return -EINVAL;
	dac->base = devm_ioremap(dev, res->start, resource_size(res));
	if (!dac->base)
		return -ENOMEM;

	ret = devm_snd_soc_register_component(dev, &ark_sddac_component_driver,
					      &ark_sddac_dai, 1);
	if (ret)
		return dev_err_probe(dev, ret, "failed to register codec\n");

	dev_info(dev, "volume %u/%u (DACR0 now 0x%08x)\n", dac->vol_l, dac->vol_r,
		 readl(dac->base + ARK_I2S_DACR0));
	return 0;
}

static const struct of_device_id ark_sddac_match[] = {
	{ .compatible = "arkmicro,ark1668-sddac", },
	{ }
};
MODULE_DEVICE_TABLE(of, ark_sddac_match);

static struct platform_driver ark_sddac_driver = {
	.driver = {
		.name		= "ark1668-sddac",
		.of_match_table	= ark_sddac_match,
	},
	.probe	= ark_sddac_probe,
};
module_platform_driver(ark_sddac_driver);

MODULE_DESCRIPTION("ArkMicro ARK1668 internal DAC (P2000 Linux 6.12 port)");
MODULE_AUTHOR("Sim");
MODULE_LICENSE("GPL");
