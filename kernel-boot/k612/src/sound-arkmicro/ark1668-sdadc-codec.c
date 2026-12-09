// SPDX-License-Identifier: GPL-2.0
/*
 * ArkMicro ARK1668 capture codec stub, P2000 Linux 6.12 port.
 *
 * Port of ArkMicro's 4.19 driver (github.com/yogihybo/linux-arkmicro
 * fee2b89e, sound/soc/arkmicro/ark1668-sdadc-codec.c). No register access:
 * stock 3.4's equivalent ("cs4334", a name only) was all no-ops as well. The
 * capture set-up (SAR ADC power, mic/line select, RX DMA) is done by the I2S
 * driver for the 0xE8200000 block. This component only gives the capture
 * DAI link a codec with the stock DAPM inputs.
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * sound/soc/arkmicro/ark1668-sdadc-codec.c):
 *
 *   ARKADC - ark digital-to-analog converter
 *
 *   MODULE_DESCRIPTION("ARK adc codec driver"); MODULE_AUTHOR("Sim");
 *   MODULE_LICENSE("GPL v2")
 *
 * Ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026.
 */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <sound/soc.h>

#define ARKADC_RATES \
	(SNDRV_PCM_RATE_11025 | SNDRV_PCM_RATE_16000 | SNDRV_PCM_RATE_22050 | \
	SNDRV_PCM_RATE_32000 | SNDRV_PCM_RATE_44100 | SNDRV_PCM_RATE_48000 | \
	SNDRV_PCM_RATE_64000 | SNDRV_PCM_RATE_88200 | SNDRV_PCM_RATE_96000 | \
	SNDRV_PCM_RATE_176400 | SNDRV_PCM_RATE_192000 | SNDRV_PCM_RATE_8000)

static const struct snd_soc_dai_ops ark_sdadc_dai_ops = {
};

static struct snd_soc_dai_driver ark_sdadc_dai = {
	.name = "ark-sdadc-codec",
	.capture = {
		.stream_name	= "Capture",
		.channels_min	= 1,
		.channels_max	= 2,
		.rates		= ARKADC_RATES,
		.formats	= SNDRV_PCM_FMTBIT_S16_LE,
	},
	.ops = &ark_sdadc_dai_ops,
};

static const struct snd_soc_dapm_widget ark_sdadc_dapm_widgets[] = {
	SND_SOC_DAPM_INPUT("MICIN"),
	SND_SOC_DAPM_INPUT("RLINEIN"),
	SND_SOC_DAPM_INPUT("LLINEIN"),
};

static const struct snd_soc_component_driver ark_sdadc_component_driver = {
	.dapm_widgets		= ark_sdadc_dapm_widgets,
	.num_dapm_widgets	= ARRAY_SIZE(ark_sdadc_dapm_widgets),
};

static int ark_sdadc_probe(struct platform_device *pdev)
{
	int ret;

	ret = devm_snd_soc_register_component(&pdev->dev, &ark_sdadc_component_driver,
					      &ark_sdadc_dai, 1);
	if (ret)
		return dev_err_probe(&pdev->dev, ret, "failed to register codec\n");
	return 0;
}

static const struct of_device_id ark_sdadc_match[] = {
	{ .compatible = "arkmicro,ark1668-sdadc", },
	{ }
};
MODULE_DEVICE_TABLE(of, ark_sdadc_match);

static struct platform_driver ark_sdadc_driver = {
	.driver = {
		.name		= "ark1668-sdadc",
		.of_match_table	= ark_sdadc_match,
	},
	.probe	= ark_sdadc_probe,
};
module_platform_driver(ark_sdadc_driver);

MODULE_DESCRIPTION("ArkMicro ARK1668 capture codec stub (P2000 Linux 6.12 port)");
MODULE_AUTHOR("Sim");
MODULE_LICENSE("GPL");
