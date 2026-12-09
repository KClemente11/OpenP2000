// SPDX-License-Identifier: GPL-2.0
/*
 * ark-restart: restart the ARK1668 through its watchdog timer (P2000, 6.12).
 *
 * Only the restart path of ArkMicro's 4.19 drivers/watchdog/ark_wdt.c
 * (ark_wdt_restart, ARK1668 branch): nothing here runs the watchdog as a
 * watchdog. Probing maps the registers, reads WTCON once for the log and
 * registers a restart handler; no register is written until the kernel
 * restarts. Register sequence and sources: research/mcu-ready-and-restart.md.
 *
 * The SoC watchdog resets the SoC only. The vehicle MCU keeps running, so its
 * key-report ready flag stays as it was (set or not) across this restart.
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * drivers/watchdog/ark_wdt.c):
 *
 *   Arkmicro watchdog driver
 *
 *   Licensed under GPLv2 or later.
 *
 *   MODULE_AUTHOR("Sim"); MODULE_LICENSE("GPL v2")
 *
 * Restart path ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026.
 */
#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/mod_devicetable.h>
#include <linux/platform_device.h>
#include <linux/reboot.h>

#define ARK_WTCON		0x00	/* control */
#define ARK_WTPSR		0x04	/* prescaler */
#define ARK_WTCNT		0x08	/* count */
#define ARK_WTRCR		0x14	/* written 1 by the stock 3.4 restart; meaning unknown */

#define ARK_WTCON_ENABLE	BIT(0)
#define ARK_WTCON_RSTEN		BIT(1)
#define ARK_WTCON_DIV128	(3 << 4)

#define ARK_WTCNT_MAXCNT	0xffff
#define ARK_RESTART_MS		100	/* 4.19: ark_wdt_set_timeout(wdd, 100) */

/* Used when the node has no clock: the stock 3.4 kernel's fixed values. */
#define STOCK_WTPSR		0x80
#define STOCK_WTCNT		0x25

struct ark_restart {
	void __iomem *base;
	u32 psr;
	u32 cnt;
};

static int ark_restart(struct sys_off_data *data)
{
	struct ark_restart *ar = data->cb_data;

	/* 4.19 ark_wdt_restart: "disable watchdog, to be safe" */
	writel(0, ar->base + ARK_WTCON);
	/* 4.19 ark_wdt_set_timeout: prescaler, then count */
	writel(ar->psr, ar->base + ARK_WTPSR);
	writel(ar->cnt, ar->base + ARK_WTCNT);
	/* stock 3.4 ark_wdt_reboot writes this before enabling; 4.19 does not */
	writel(1, ar->base + ARK_WTRCR);
	/* 4.19: enable, divide by 128, reset on expiry (no interrupt) */
	writel(ARK_WTCON_ENABLE | ARK_WTCON_DIV128 | ARK_WTCON_RSTEN, ar->base + ARK_WTCON);
	/* 4.19: "wait for reset to assert..." */
	mdelay(3000);
	pr_emerg("ark-restart: watchdog reset did not happen\n");
	return NOTIFY_DONE;
}

static int ark_restart_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct ark_restart *ar;
	struct clk *clk;
	unsigned long rate = 0;
	int ret;

	ar = devm_kzalloc(dev, sizeof(*ar), GFP_KERNEL);
	if (!ar)
		return -ENOMEM;
	ar->base = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(ar->base))
		return PTR_ERR(ar->base);

	clk = devm_clk_get_optional(dev, NULL);
	if (IS_ERR(clk))
		return PTR_ERR(clk);
	if (clk)
		rate = clk_get_rate(clk);
	if (rate) {
		/* 4.19 ark_wdt_set_timeout(): count = ms * ceil(ceil(rate / 128) / 1000) */
		unsigned long freq = DIV_ROUND_UP(rate, 128);
		u32 count = ARK_RESTART_MS * DIV_ROUND_UP(freq, 1000);
		u32 div = 1;

		if (count > ARK_WTCNT_MAXCNT)
			div = DIV_ROUND_UP(count, ARK_WTCNT_MAXCNT);
		ar->psr = div;
		ar->cnt = DIV_ROUND_UP(count, div);
	} else {
		ar->psr = STOCK_WTPSR;
		ar->cnt = STOCK_WTCNT;
	}

	ret = devm_register_sys_off_handler(dev, SYS_OFF_MODE_RESTART, 128, ark_restart, ar);
	if (ret)
		return dev_err_probe(dev, ret, "cannot register the restart handler\n");

	dev_info(dev, "restart handler ready (WTCON now %#x; restart writes WTPSR %u, WTCNT %u, pclk %lu Hz)\n",
		 readl(ar->base + ARK_WTCON), ar->psr, ar->cnt, rate);
	return 0;
}

static const struct of_device_id ark_restart_of_match[] = {
	{ .compatible = "arkmicro,ark-wdt" },
	{ }
};
MODULE_DEVICE_TABLE(of, ark_restart_of_match);

static struct platform_driver ark_restart_driver = {
	.probe = ark_restart_probe,
	.driver = {
		.name = "ark-restart",
		.of_match_table = ark_restart_of_match,
		.suppress_bind_attrs = true,
	},
};
module_platform_driver(ark_restart_driver);

MODULE_DESCRIPTION("ARK1668 restart through the watchdog timer (restart path of the vendor ark_wdt)");
MODULE_LICENSE("GPL");
