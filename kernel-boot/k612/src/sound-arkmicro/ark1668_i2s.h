/* SPDX-License-Identifier: GPL-2.0 */
/*
 * ArkMicro ARK1668 I2S blocks and the internal sigma-delta DAC/ADC: register
 * map and the one function the codec exports to the I2S driver.
 *
 * Register names and bits as in the ArkMicro 4.19 tree, P305 project copy (github.com/yogihybo/
 * linux-arkmicro fee2b89e, sound/soc/arkmicro/ark1668_i2s_sddac_regs.h,
 * ark_i2s.h), which only carries what the vendor drivers use. Where the two
 * vendor headers disagree on a bit's meaning the comment says so.
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * sound/soc/arkmicro/ark1668_i2s_sddac_regs.h and ark_i2s.h; neither carries a
 * copyright or author line, their whole headers are):
 *
 *   ark_i2s_sddac_regs.h
 *   ark_i2s.h
 *
 * Register map written for the Linux 6.12 port for OpenP2000 by Yoni Gozman,
 * 2026.
 */
#ifndef __ARK1668_I2S_H__
#define __ARK1668_I2S_H__

#include <linux/bits.h>

/* I2S block (0xE4000000: internal DAC, playback; 0xE8200000: capture) */
#define ARK_I2S_SACR0			0x00
#define ARK_I2S_SACR0_I2SEN		BIT(0)
#define ARK_I2S_SACR0_SYNCD		BIT(1)	/* frame sync direction, 1 = output */
#define ARK_I2S_SACR0_BCKD		BIT(2)	/* bit clock direction, 1 = output */
#define ARK_I2S_SACR0_TDMAENA		BIT(3)
#define ARK_I2S_SACR0_RESET		BIT(4)
#define ARK_I2S_SACR0_LOOPBACK		BIT(5)
#define ARK_I2S_SACR0_RDMAENA		BIT(6)
#define ARK_I2S_SACR0_DACCLK_EDGE	BIT(7)
#define ARK_I2S_SACR0_TFTH		(0xf << 8)	/* TX FIFO threshold field, all ones */
#define ARK_I2S_SACR0_RFTH		(0x10 << 16)	/* RX FIFO threshold 16 */
#define ARK_I2S_SACR0_VREF_PD		BIT(21)
#define ARK_I2S_SACR0_DAC_PD		BIT(22)
#define ARK_I2S_SACR0_SARADC_EN		BIT(23)	/* ark_i2s.h calls it "SARADC disable" */
#define ARK_I2S_SACR0_SARADC_DATA	BIT(24)	/* "select external i2s data or sdradc data" */
#define ARK_I2S_SACR0_SARADC_POW_EN	BIT(25)
#define ARK_I2S_SACR0_MIC_LINE_SEL	BIT(26)
#define ARK_I2S_SACR0_ADC_PGA_OP	BIT(27)
#define ARK_I2S_SACR0_SARADC_VREF	BIT(28)

#define ARK_I2S_SACR1			0x04
#define ARK_I2S_SACR1_DIS_REC		BIT(0)
#define ARK_I2S_SACR1_DIS_PLAY		BIT(1)

#define ARK_I2S_DACR0			0x08	/* DAC volume, owned by the codec driver */
#define ARK_I2S_DACR0_LVOL(x)		(((x) & 0x7f) << 0)
#define ARK_I2S_DACR0_LVOL_MASK		(0x7f << 0)
#define ARK_I2S_DACR0_RVOL(x)		(((x) & 0x7f) << 8)
#define ARK_I2S_DACR0_RVOL_MASK		(0x7f << 8)

#define ARK_I2S_SASR0			0x0c	/* status: FIFO levels, underrun/overrun */

#define ARK_I2S_DACR1			0x10
#define ARK_I2S_DACR1_LRSW		BIT(5)	/* swap left and right */

#define ARK_I2S_SAIMR			0x14	/* interrupt mask (no interrupt is used) */
#define ARK_I2S_SAIMR_TFS		BIT(3)
#define ARK_I2S_SAIMR_RFS		BIT(4)
#define ARK_I2S_SAIMR_TUR		BIT(5)
#define ARK_I2S_SAIMR_ROR		BIT(6)

#define ARK_I2S_SAICR			0x18	/* interrupt clear */
#define ARK_I2S_SAICR_TXCR		BIT(3)
#define ARK_I2S_SAICR_RXCR		BIT(4)
#define ARK_I2S_SAICR_TUR		BIT(5)
#define ARK_I2S_SAICR_ROR		BIT(6)

#define ARK_I2S_ADCR0			0x1c	/* SAR ADC gain, filter, mic enhance */
#define ARK_I2S_ADCR0_MIC_ENH		BIT(8)

#define ARK_I2S_SADR			0x80	/* TX/RX FIFO, the DMA address */

/* System register block (0xE4900000): pad mux words and the I2S clock mux */
#define ARK_SYS_I2S_CLK_SEL		0x6c	/* bit 0: I2S ADC clock, bit 2: DAC clock; 0 = clk240mhz */
#define ARK_SYS_PAD_CTRL06		0x1d8
#define ARK_SYS_I2S_DATA_DIR_OUT	BIT(31)
#define ARK_SYS_PAD_CTRL09		0x1e4
#define ARK_SYS_I2S2_BCLK		(3 << 28)
#define ARK_SYS_I2S2_SADATA		(3 << 26)
#define ARK_SYS_I2S2_SYNC		(3 << 24)
#define ARK_SYS_PAD_CTRL0A		0x1e8
#define ARK_SYS_PAD_CTRL0C		0x1f0
#define ARK_SYS_I2S_MCLK_AUX		BIT(10)

/* ark1668-sddac-codec.c: hardware DAC mute (DACR0 = 0) or restore volume */
void ark_audio_mute(int mute);

#endif
