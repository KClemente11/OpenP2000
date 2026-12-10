// SPDX-License-Identifier: GPL-2.0
/*
 * ArkMicro ARK1668 MUSB glue, host mode only (P2000 Linux 6.12 spike).
 *
 * Ported from ArkMicro's 4.19 drivers/usb/musb/musb_ark.c
 * (github.com/yogihybo/linux-arkmicro fee2b89e, "ARKMICRO MUSB Glue Layer",
 * itself based on TI's DSPS glue): the same controller soft reset through the
 * system register block, interrupt handling and VBUS power cycle on entering
 * host mode. Peripheral/OTG mode, the OTG poll timer and CPPI DMA are left out;
 * VBUS and ID are GPIO descriptors from the device tree (pwr-gpios, id-gpios)
 * instead of global GPIO numbers, and the transceiver is the "phys" phandle.
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * drivers/usb/musb/musb_ark.c):
 *
 *   Texas Instruments DSPS platforms "glue layer"
 *
 *   Copyright (C) 2012, by Texas Instruments
 *
 *   Based on the am35x "glue layer" code.
 *
 *   This file is part of the Inventra Controller Driver for Linux.
 *
 *   The Inventra Controller Driver for Linux is free software; you
 *   can redistribute it and/or modify it under the terms of the GNU
 *   General Public License version 2 as published by the Free Software
 *   Foundation.
 *
 *   MODULE_DESCRIPTION("ARKMICRO MUSB Glue Layer"); MODULE_AUTHOR("Arkmicro");
 *   MODULE_LICENSE("GPL v2")
 *
 * Ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026.
 */
#include <linux/delay.h>
#include <linux/dma-mapping.h>
#include <linux/gpio/consumer.h>
#include <linux/io.h>
#include <linux/irq.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/usb/of.h>
#include <linux/usb/otg.h>
#include <linux/usb/usb_phy_generic.h>

#include "musb_core.h"

struct ark_glue {
	struct device		*dev;
	struct platform_device	*musb_pdev;
	void __iomem		*sys_base;
	u32			softreset_reg;
	u32			softreset_bit;
	struct gpio_desc	*gpio_pwr;
	struct gpio_desc	*gpio_id;
	struct usb_phy		*phy;
};

static void ark_musb_enable(struct musb *musb)
{
	musb_writeb(musb->mregs, MUSB_INTRRXE, BIT(1) | BIT(2) | BIT(3) | BIT(4));
	musb_writeb(musb->mregs, MUSB_INTRTXE, BIT(1) | BIT(2) | BIT(3) | BIT(4));
	musb_writeb(musb->mregs, MUSB_INTRUSBE, 0xff & ~BIT(3));
	/* Reading clears any pending interrupt. */
	musb_readb(musb->mregs, MUSB_INTRRX);
	musb_readb(musb->mregs, MUSB_INTRTX);
	musb_readb(musb->mregs, MUSB_INTRUSB);
}

static void ark_musb_disable(struct musb *musb)
{
	musb_writeb(musb->mregs, MUSB_DEVCTL, 0);
}

static irqreturn_t ark_musb_interrupt(int irq, void *hci)
{
	struct musb *musb = hci;
	irqreturn_t ret = IRQ_NONE;
	unsigned long flags;

	spin_lock_irqsave(&musb->lock, flags);
	/* At most six endpoints: the 8-bit reads the 4.19 glue used suffice. */
	musb->int_rx = musb_readb(musb->mregs, MUSB_INTRRX);
	musb->int_tx = musb_readb(musb->mregs, MUSB_INTRTX);
	musb->int_usb = musb_readb(musb->mregs, MUSB_INTRUSB);
	if (musb->int_tx || musb->int_rx || musb->int_usb)
		ret = musb_interrupt(musb);
	spin_unlock_irqrestore(&musb->lock, flags);
	return ret;
}

static int ark_musb_init(struct musb *musb)
{
	struct device *dev = musb->controller->parent;
	struct ark_glue *glue = dev_get_drvdata(dev);
	void __iomem *mregs = musb->mregs;
	u16 hwvers = musb_readw(mregs, MUSB_HWVERS);

	/*
	 * The transceiver and the GPIOs belong to the glue device and are
	 * taken once in musb_ark_probe(): taking them here (devm on the parent)
	 * made a second bind of musb-hdrc fail with -EBUSY on the GPIOs, which
	 * rules out the unbind/bind A/B tests (use_dma) on a running unit.
	 */
	musb->xceiv = glue->phy;

	/* Read-only identification, for the DMA alignment rule (RTL >= 1.800). */
	dev_info(dev, "MUSB RTL %d.%03d%s (HWVers %04x), ConfigData %02x, EPInfo %02x, RAMInfo %02x\n",
		 MUSB_HWVERS_MAJOR(hwvers), MUSB_HWVERS_MINOR(hwvers),
		 (hwvers & MUSB_HWVERS_RC) ? "RC" : "", hwvers,
		 musb_read_configdata(mregs), musb_readb(mregs, MUSB_EPINFO),
		 musb_readb(mregs, MUSB_RAMINFO));

	/* Set POWER.RESET (bus reset), exactly as the 4.19 glue does before host setup. */
	musb_writeb(mregs, MUSB_POWER, musb_readb(mregs, MUSB_POWER) | MUSB_POWER_RESET);
	msleep(5);
	musb->isr = ark_musb_interrupt;
	return 0;
}

static int ark_musb_exit(struct musb *musb)
{
	return 0;
}

static int ark_musb_set_mode(struct musb *musb, u8 mode)
{
	struct ark_glue *glue = dev_get_drvdata(musb->controller->parent);
	void __iomem *rst = glue->sys_base + glue->softreset_reg;

	if (mode != MUSB_HOST) {
		dev_err(glue->dev, "mode %u not supported (host only)\n", mode);
		return -EINVAL;
	}

	/*
	 * Soft-reset the controller and power-cycle VBUS, as the 4.19 glue does
	 * for host mode: a device that has been attached and powered since before
	 * this kernel (the stick, the soldered Wi-Fi chip) otherwise never
	 * produces the connect event enumeration needs.
	 */
	musb_set_state(musb, OTG_STATE_A_HOST);
	writel(readl(rst) & ~BIT(glue->softreset_bit), rst);
	mdelay(1);
	writel(readl(rst) | BIT(glue->softreset_bit), rst);
	mdelay(1);
	musb_writeb(musb->mregs, MUSB_INTRUSBE, 0xf4);
	musb_writeb(musb->mregs, MUSB_DEVCTL, 0x99);
	if (glue->gpio_pwr) {
		gpiod_set_value(glue->gpio_pwr, 0);
		mdelay(10);
		gpiod_set_value(glue->gpio_pwr, 1);
		mdelay(300);	/* let the device power back up */
	}
	dev_info(glue->dev, "host mode (controller reset%s)\n",
		 glue->gpio_pwr ? ", VBUS power-cycled" : "");
	return 0;
}

static void ark_musb_set_vbus(struct musb *musb, int is_on)
{
	u8 devctl = musb_readb(musb->mregs, MUSB_DEVCTL);

	if (is_on) {
		musb->is_active = 1;
		musb->xceiv->otg->default_a = 1;
		musb_set_state(musb, OTG_STATE_A_WAIT_VRISE);
		devctl |= MUSB_DEVCTL_SESSION;
		MUSB_HST_MODE(musb);
	} else {
		musb->is_active = 0;
		musb->xceiv->otg->default_a = 0;
		musb_set_state(musb, OTG_STATE_B_IDLE);
		devctl &= ~MUSB_DEVCTL_SESSION;
		MUSB_DEV_MODE(musb);
	}
	musb_writeb(musb->mregs, MUSB_DEVCTL, devctl);
}

/*
 * Mentor's own (Inventra) DMA engine, as in the P305 project's 4.19 build, which ran the
 * stick and the Wi-Fi chip on this unit. PIO-only was tried first on 6.12
 * (2026-11-22): devices enumerated and single-sector writes reached the stick,
 * but larger writes never did and rtw88 failed its chip setup with -16.
 *
 * The P305 project's 4.19 core did not run the Inventra engine as mainline does: 4
 * channels of at most 1 KiB, host TX one FIFO load per DMA, TXCSR kept on the
 * PIO path, RX DMA clamped with a PIO fallback. patches/0006 and 0007 carry
 * that into the 6.12 core behind the MUSB_ARK_VENDOR_XFERS quirk, which a
 * controller gets only with the device-tree property "arkmicro,vendor-transfers"
 * (research/musb-storage-hang.md). Without it the core runs as mainline: the
 * stick (usb0) needs the vendor behaviour, rtw88 (usb1) works with mainline's.
 */
#define MUSB_ARK_OPS(q)						\
	.quirks		= MUSB_INDEXED_EP | MUSB_DMA_INVENTRA | (q),	\
	.dma_init	= musbhs_dma_controller_create,			\
	.dma_exit	= musbhs_dma_controller_destroy,		\
	.fifo_mode	= 2,						\
	.init		= ark_musb_init,				\
	.exit		= ark_musb_exit,				\
	.enable		= ark_musb_enable,				\
	.disable	= ark_musb_disable,				\
	.set_mode	= ark_musb_set_mode,				\
	.set_vbus	= ark_musb_set_vbus

static const struct musb_platform_ops musb_ark_ops = {
	MUSB_ARK_OPS(0),
};

static const struct musb_platform_ops musb_ark_vendor_ops = {
	MUSB_ARK_OPS(MUSB_ARK_VENDOR_XFERS),
};

static int musb_ark_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np = dev->of_node;
	struct musb_hdrc_platform_data pdata = { };
	struct musb_hdrc_config *config;
	struct platform_device *musb;
	struct ark_glue *glue;
	struct resource resources[3] = { };
	struct resource *res;
	u32 val;
	int irq, dma_irq, ret;

	glue = devm_kzalloc(dev, sizeof(*glue), GFP_KERNEL);
	config = devm_kzalloc(dev, sizeof(*config), GFP_KERNEL);
	if (!glue || !config)
		return -ENOMEM;
	glue->dev = dev;

	if (usb_get_dr_mode(dev) != USB_DR_MODE_HOST)
		return dev_err_probe(dev, -EINVAL, "only dr_mode = \"host\" is supported\n");
	if (of_property_read_u32(np, "sys-softreset-regoffset", &glue->softreset_reg) ||
	    of_property_read_u32(np, "usb-softreset-bitoffset", &glue->softreset_bit))
		return dev_err_probe(dev, -EINVAL, "soft-reset register missing\n");

	/* The system register block is shared by both controllers: map, don't claim. */
	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "control");
	if (!res)
		return -EINVAL;
	glue->sys_base = devm_ioremap(dev, res->start, resource_size(res));
	if (!glue->sys_base)
		return -ENOMEM;

	glue->phy = devm_usb_get_phy_by_phandle(dev, "phys", 0);
	if (IS_ERR(glue->phy))
		return dev_err_probe(dev, PTR_ERR(glue->phy), "no transceiver\n");
	glue->gpio_pwr = devm_gpiod_get_optional(dev, "pwr", GPIOD_OUT_HIGH);
	if (IS_ERR(glue->gpio_pwr))
		return dev_err_probe(dev, PTR_ERR(glue->gpio_pwr), "pwr gpio\n");
	glue->gpio_id = devm_gpiod_get_optional(dev, "id", GPIOD_OUT_LOW);
	if (IS_ERR(glue->gpio_id))
		return dev_err_probe(dev, PTR_ERR(glue->gpio_id), "id gpio\n");

	config->multipoint = of_property_read_bool(np, "multipoint");
	if (!of_property_read_u32(np, "num-eps", &val))
		config->num_eps = val;
	if (!of_property_read_u32(np, "ram-bits", &val))
		config->ram_bits = val;
	config->maximum_speed = USB_SPEED_HIGH;
	pdata.mode = MUSB_HOST;
	pdata.config = config;
	if (of_property_read_bool(np, "arkmicro,vendor-transfers")) {
		pdata.platform_ops = &musb_ark_vendor_ops;
		dev_info(dev, "vendor (ArkMicro 4.19) host transfer behaviour\n");
	} else {
		pdata.platform_ops = &musb_ark_ops;
	}

	musb = platform_device_alloc("musb-hdrc", PLATFORM_DEVID_AUTO);
	if (!musb)
		return -ENOMEM;
	musb->dev.parent = dev;
	musb->dev.dma_mask = &musb->dev.coherent_dma_mask;
	musb->dev.coherent_dma_mask = DMA_BIT_MASK(32);
	glue->musb_pdev = musb;
	platform_set_drvdata(pdev, glue);

	/*
	 * musb-hdrc maps resource 0 and looks its interrupt up as the resource
	 * named "mc". A device-tree platform device carries no interrupt
	 * resources (they are mapped on request from the node, which the child
	 * does not have), so the interrupt is resolved here and handed over, as
	 * musb_dsps does. Copying pdev->resource alone left the core without
	 * its interrupt ("IRQ mc not found", seen on the unit 2026-11-22).
	 */
	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "system");
	irq = platform_get_irq_byname(pdev, "mc");
	dma_irq = platform_get_irq_byname(pdev, "dma");
	if (!res || irq < 0 || dma_irq < 0) {
		platform_device_put(musb);
		return !res ? -EINVAL : irq < 0 ? irq : dma_irq;
	}
	resources[0] = *res;
	resources[1].start = irq;
	resources[1].end = irq;
	resources[1].flags = IORESOURCE_IRQ | irq_get_trigger_type(irq);
	resources[1].name = "mc";
	/* The Inventra DMA engine looks its interrupt up as "dma". */
	resources[2].start = dma_irq;
	resources[2].end = dma_irq;
	resources[2].flags = IORESOURCE_IRQ | irq_get_trigger_type(dma_irq);
	resources[2].name = "dma";
	ret = platform_device_add_resources(musb, resources, ARRAY_SIZE(resources));
	if (!ret)
		ret = platform_device_add_data(musb, &pdata, sizeof(pdata));
	if (!ret)
		ret = platform_device_add(musb);
	if (ret) {
		platform_device_put(musb);
		return ret;
	}
	return 0;
}

static void musb_ark_remove(struct platform_device *pdev)
{
	struct ark_glue *glue = platform_get_drvdata(pdev);

	platform_device_unregister(glue->musb_pdev);
}

static const struct of_device_id musb_ark_of_match[] = {
	{ .compatible = "arkmicro,ark-musb" },
	{ }
};
MODULE_DEVICE_TABLE(of, musb_ark_of_match);

static struct platform_driver musb_ark_driver = {
	.probe		= musb_ark_probe,
	.remove		= musb_ark_remove,
	.driver		= {
		.name		= "musb-ark",
		.of_match_table	= musb_ark_of_match,
	},
};
module_platform_driver(musb_ark_driver);

MODULE_DESCRIPTION("ArkMicro ARK1668 MUSB glue (host only)");
MODULE_LICENSE("GPL");
