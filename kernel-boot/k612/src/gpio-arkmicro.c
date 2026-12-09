// SPDX-License-Identifier: GPL-2.0
/*
 * ArkMicro ARK1668 GPIO banks: 32 lines per bank, a direction register
 * (GPIO_MOD, bit set = input) and a data register (GPIO_RDATA, read = level,
 * write = output value).
 *
 * Minimal port for the P2000 Linux 6.12 spike of ArkMicro's 4.19 driver
 * (github.com/yogihybo/linux-arkmicro fee2b89e, drivers/gpio/gpio-ark.c):
 * direction, get and set only. No interrupts, no debounce, and no pinctrl
 * range, so requesting a line never changes a pad's mux; only lines a device
 * tree node asks for are touched.
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * drivers/gpio/gpio-ark.c):
 *
 *   arkmicro gpio driver
 *
 *   Licensed under GPLv2 or later.
 *
 *   MODULE_AUTHOR("Sim"); MODULE_LICENSE("GPL v2")
 *
 * Ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026.
 */
#include <linux/gpio/driver.h>
#include <linux/io.h>
#include <linux/mod_devicetable.h>
#include <linux/platform_device.h>
#include <linux/spinlock.h>

#define GPIO_MOD	0x00
#define GPIO_RDATA	0x04

struct ark_gpio {
	struct gpio_chip gc;
	void __iomem *base;
	raw_spinlock_t lock;
};

static void ark_gpio_rmw(struct ark_gpio *p, unsigned int reg, u32 bit, bool set)
{
	unsigned long flags;
	u32 v;

	raw_spin_lock_irqsave(&p->lock, flags);
	v = readl(p->base + reg);
	writel(set ? v | bit : v & ~bit, p->base + reg);
	raw_spin_unlock_irqrestore(&p->lock, flags);
}

static int ark_gpio_get_direction(struct gpio_chip *gc, unsigned int off)
{
	struct ark_gpio *p = gpiochip_get_data(gc);

	return readl(p->base + GPIO_MOD) & BIT(off) ? GPIO_LINE_DIRECTION_IN :
						       GPIO_LINE_DIRECTION_OUT;
}

static int ark_gpio_direction_input(struct gpio_chip *gc, unsigned int off)
{
	ark_gpio_rmw(gpiochip_get_data(gc), GPIO_MOD, BIT(off), true);
	return 0;
}

static void ark_gpio_set(struct gpio_chip *gc, unsigned int off, int value)
{
	ark_gpio_rmw(gpiochip_get_data(gc), GPIO_RDATA, BIT(off), value);
}

static int ark_gpio_direction_output(struct gpio_chip *gc, unsigned int off, int value)
{
	/* As the 4.19 driver: switch to output, then drive the value. */
	ark_gpio_rmw(gpiochip_get_data(gc), GPIO_MOD, BIT(off), false);
	ark_gpio_set(gc, off, value);
	return 0;
}

static int ark_gpio_get(struct gpio_chip *gc, unsigned int off)
{
	struct ark_gpio *p = gpiochip_get_data(gc);

	return !!(readl(p->base + GPIO_RDATA) & BIT(off));
}

static int ark_gpio_probe(struct platform_device *pdev)
{
	struct ark_gpio *p;

	p = devm_kzalloc(&pdev->dev, sizeof(*p), GFP_KERNEL);
	if (!p)
		return -ENOMEM;
	p->base = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(p->base))
		return PTR_ERR(p->base);
	raw_spin_lock_init(&p->lock);

	p->gc.label = dev_name(&pdev->dev);
	p->gc.parent = &pdev->dev;
	p->gc.owner = THIS_MODULE;
	p->gc.base = -1;
	p->gc.ngpio = 32;
	p->gc.get_direction = ark_gpio_get_direction;
	p->gc.direction_input = ark_gpio_direction_input;
	p->gc.direction_output = ark_gpio_direction_output;
	p->gc.get = ark_gpio_get;
	p->gc.set = ark_gpio_set;
	return devm_gpiochip_add_data(&pdev->dev, &p->gc, p);
}

static const struct of_device_id ark_gpio_of_match[] = {
	{ .compatible = "arkmicro,ark-gpio" },
	{ }
};

static struct platform_driver ark_gpio_driver = {
	.probe	= ark_gpio_probe,
	.driver	= {
		.name		= "ark-gpio",
		.of_match_table	= ark_gpio_of_match,
	},
};
builtin_platform_driver(ark_gpio_driver);
