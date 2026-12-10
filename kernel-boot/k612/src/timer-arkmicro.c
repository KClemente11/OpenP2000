// SPDX-License-Identifier: GPL-2.0
/*
 * ArkMicro ARK1668 timer: clock events on timer 0, free-running clocksource
 * and sched_clock on timer 1. 24-bit down counters clocked from the APB clock.
 *
 * Ported to Linux 6.12 for the P2000 spike from the ArkMicro 4.19 tree (P305 project copy)
 * (github.com/yogihybo/linux-arkmicro fee2b89e, drivers/clocksource/
 * timer-arkmicro.c, Copyright 2018-2019 Arkmicro, Inc.): ARK1668 only,
 * request_irq() instead of the removed setup_irq().
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * drivers/clocksource/timer-arkmicro.c):
 *
 *   Copyright 2018-2019 Arkmicro, Inc.
 *
 *   This program is free software; you can redistribute it and/or modify it
 *   under the terms and conditions of the GNU General Public License,
 *   version 2, as published by the Free Software Foundation.
 *
 *   MODULE_AUTHOR("Sim"); MODULE_LICENSE("GPL v2")
 *
 * Ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026.
 */
#include <linux/clk.h>
#include <linux/clockchips.h>
#include <linux/clocksource.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/irq.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/of_irq.h>
#include <linux/sched_clock.h>

#define TIMER1_BASE		0x04

#define TIMER_TCTL		0x00
#define TIMER_TPRS		0x10
#define TIMER_TMOD		0x20
#define TIMER_TCNT		0x30
#define TIMER_TSTA		0x40
#define TIMER_CNT_VAL		0xffffff
#define TIMER_CNT_BITS		24

#define TIMER_CTRL_IE		(1 << 2)
#define TIMER_CTRL_PERIODIC	(1 << 1)
#define TIMER_CTRL_ENABLE	(1 << 0)

static void __iomem *sched_clock_base;
static void __iomem *clkevt_base;
static unsigned long clkevt_reload;

static u64 notrace ark_read_sched_clock(void)
{
	/* Down counter: invert, keeping the 24 valid bits. */
	return ~readl_relaxed(sched_clock_base + TIMER_TCNT) & TIMER_CNT_VAL;
}

static irqreturn_t ark_timer_interrupt(int irq, void *dev_id)
{
	struct clock_event_device *evt = dev_id;

	writel(readl(clkevt_base + TIMER_TSTA) & ~1, clkevt_base + TIMER_TSTA);
	/*
	 * One shot: stop the counter so it cannot run on and interrupt again
	 * before the next event is programmed (what it does at zero without
	 * the periodic bit is not documented).
	 */
	if (clockevent_state_oneshot(evt))
		writel(0, clkevt_base + TIMER_TCTL);
	evt->event_handler(evt);
	return IRQ_HANDLED;
}

static int ark_shutdown(struct clock_event_device *evt)
{
	writel(0, clkevt_base + TIMER_TCTL);
	return 0;
}

static int ark_set_periodic(struct clock_event_device *evt)
{
	writel(0, clkevt_base + TIMER_TCTL);
	writel(1 << 1, clkevt_base + TIMER_TSTA);
	writel(clkevt_reload, clkevt_base + TIMER_TMOD);
	writel(TIMER_CTRL_IE | TIMER_CTRL_PERIODIC | TIMER_CTRL_ENABLE,
	       clkevt_base + TIMER_TCTL);
	return 0;
}

/* One shot, as the 4.19 driver programs it: load the count, run without reload. */
static int ark_set_next_event(unsigned long next, struct clock_event_device *evt)
{
	writel(0, clkevt_base + TIMER_TCTL);
	writel(1 << 1, clkevt_base + TIMER_TSTA);
	writel(next, clkevt_base + TIMER_TMOD);
	writel(TIMER_CTRL_IE | TIMER_CTRL_ENABLE, clkevt_base + TIMER_TCTL);
	return 0;
}

static struct clock_event_device ark_clockevent = {
	/*
	 * One shot is needed for high-resolution timers: with a periodic-only
	 * device every user-space timer was rounded to the 10 ms tick, and
	 * PipeWire's 21.3 ms cycle then ran at about 38 ms, so the capture
	 * buffer overran every 1.5 s (measured on the unit, 2026-11-23). The
	 * tick itself stays periodic (CONFIG_HZ_PERIODIC, emulated by an
	 * hrtimer), so the 24-bit clocksource, which wraps every 207 ms at
	 * 81 MHz, is still read every 10 ms.
	 */
	.features		= CLOCK_EVT_FEAT_PERIODIC | CLOCK_EVT_FEAT_ONESHOT,
	.set_state_shutdown	= ark_shutdown,
	.set_state_periodic	= ark_set_periodic,
	.set_state_oneshot	= ark_shutdown,
	.set_next_event		= ark_set_next_event,
	.tick_resume		= ark_shutdown,
	.rating			= 300,
};

static int __init ark_timer_init(struct device_node *np)
{
	struct clock_event_device *evt = &ark_clockevent;
	void __iomem *base;
	unsigned long rate;
	struct clk *clk;
	int irq, ret;

	base = of_iomap(np, 0);
	if (!base)
		return -ENXIO;

	/* Stop both timers the previous kernel may have left running. */
	writel(0, base + TIMER_TCTL);
	writel(0, base + TIMER1_BASE + TIMER_TCTL);
	writel(0, base + TIMER_TPRS);
	writel(0, base + TIMER1_BASE + TIMER_TPRS);

	clk = of_clk_get(np, 0);
	if (IS_ERR(clk)) {
		ret = PTR_ERR(clk);
		goto err;
	}
	ret = clk_prepare_enable(clk);
	if (ret)
		goto err;
	rate = clk_get_rate(clk);
	if (!rate) {
		ret = -EINVAL;
		goto err;
	}

	irq = irq_of_parse_and_map(np, 0);
	if (irq <= 0) {
		ret = -EINVAL;
		goto err;
	}

	/* Timer 1: free-running clocksource and sched_clock. */
	writel(TIMER_CNT_VAL, base + TIMER1_BASE + TIMER_TMOD);
	writel(TIMER_CTRL_ENABLE | TIMER_CTRL_PERIODIC, base + TIMER1_BASE + TIMER_TCTL);
	ret = clocksource_mmio_init(base + TIMER1_BASE + TIMER_TCNT, "ark-timer", rate,
				    300, TIMER_CNT_BITS, clocksource_mmio_readl_down);
	if (ret)
		goto err;
	sched_clock_base = base + TIMER1_BASE;
	sched_clock_register(ark_read_sched_clock, TIMER_CNT_BITS, rate);

	/* Timer 0: clock events. */
	clkevt_base = base;
	clkevt_reload = DIV_ROUND_CLOSEST(rate, HZ);
	evt->name = "ark-timer";
	evt->irq = irq;
	evt->cpumask = cpu_possible_mask;
	ret = request_irq(irq, ark_timer_interrupt, IRQF_TIMER | IRQF_IRQPOLL,
			  "ark-timer", evt);
	if (ret)
		goto err;
	clockevents_config_and_register(evt, rate, 0xf, TIMER_CNT_VAL);

	pr_info("ark-timer: %lu Hz, 24-bit clock events and clocksource\n", rate);
	return 0;
err:
	iounmap(base);
	return ret;
}
TIMER_OF_DECLARE(arkmicro_timer, "arkmicro,ark-timer", ark_timer_init);
