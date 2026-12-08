// SPDX-License-Identifier: GPL-2.0
// Copyright (C) 2026 Yoni Gozman
/*
 * p2000_latency: how late the CPU serves the 100 Hz tick, without ftrace.
 *
 * The ARK1668 tick is timer 0, a 24-bit down counter at 81 MHz in periodic
 * mode: it counts from TMOD (810000 at HZ 100) to 0, raises its interrupt
 * and reloads. So TMOD - TCNT, read anywhere, is the time since the last
 * tick expiry, to 12 ns. Two samplers read it:
 *
 *  hard  an hrtimer in hard-interrupt mode. Without high-resolution
 *        timers the kernel runs those from the tick interrupt itself
 *        (run_local_timers -> hrtimer_run_queues), so the reading is the
 *        tick's interrupt latency: interrupts disabled anywhere, another
 *        hard interrupt handler running (no nesting), plus the fixed path
 *        to the callback (the minimum shows it).
 *  soft  a timer_list, run from the timer softirq raised by the tick: the
 *        above plus higher-priority softirq work (tasklet_hi, e.g. the DMA
 *        driver's) before it.
 *
 * For each: count, min, mean, max, how many samples were later than 50,
 * 100, 200, 500, 1000 and 5000 us, the largest interval between two
 * samples (catches delays longer than one period, where TMOD - TCNT wraps),
 * and for "hard" the eight worst samples with the interrupted PC: where
 * interrupts were enabled again (the end of the interrupts-off section) or,
 * when another handler delayed the tick, the code that handler interrupted.
 *
 * Limits: only windows that cover a tick expiry are seen; a window of length
 * L covers one with probability L / 10 ms, and is then seen as a lateness
 * uniformly between 0 and L. So the counts estimate how often the CPU is
 * held off at a random instant, and the maximum approaches the longest
 * window only with enough samples. The timer is VIC low 7, served before
 * most sources (the Bluetooth UART is 28), so time spent by the UART
 * waiting behind the tick handler is not seen. No NMI: a CPU that never
 * enables interrupts again is not seen at all. The probe adds a few
 * microseconds to every tick.
 *
 * Results: cat /proc/p2000_latency; any write clears them. Loaded by hand
 * only (module group "latency"), never at boot.
 */
#include <linux/hrtimer.h>
#include <linux/io.h>
#include <linux/jiffies.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/proc_fs.h>
#include <linux/sched/clock.h>
#include <linux/seq_file.h>
#include <linux/spinlock.h>
#include <linux/timer.h>
#include <asm/irq_regs.h>
#include <asm/ptrace.h>

#define TIMER0_TCTL	0x00
#define TIMER0_TMOD	0x20
#define TIMER0_TCNT	0x30
#define TIMER_TSTA	0x40
#define TIMER_CNT_MASK	0xffffff
#define TICK_NS		((u32)(NSEC_PER_SEC / HZ))
#define NWORST		8

static const unsigned int thr_us[] = { 50, 100, 200, 500, 1000, 5000 };
#define NTHR ARRAY_SIZE(thr_us)

struct lat_worst {
	u32 ns;
	u64 when;		/* local_clock() */
	unsigned long pc;
	bool user;
};

struct lat_stats {
	u64 samples, sum_ns, last;
	u32 min_ns, max_ns, max_gap_ns;
	u64 over[NTHR];
	u64 long_gaps;		/* intervals longer than 1.5 tick periods */
	u64 pending;		/* another expiry already pending (TSTA bit 0) */
	struct lat_worst worst[NWORST];
};

static void __iomem *tbase;
static u32 reload;
static u64 started;
static struct lat_stats hard, soft;
static DEFINE_RAW_SPINLOCK(lat_lock);
static struct hrtimer hard_timer;
static struct timer_list soft_timer;
static bool stopping;

/* ns since the last expiry of timer 0, and whether another one is pending */
static u32 lateness_ns(bool *pending)
{
	u32 cnt = readl_relaxed(tbase + TIMER0_TCNT) & TIMER_CNT_MASK;
	u32 elapsed = cnt <= reload ? reload - cnt : 0;

	/* The timer driver clears bit 0 first thing in the tick handler */
	*pending = readl_relaxed(tbase + TIMER_TSTA) & 1;
	return div_u64((u64)elapsed * TICK_NS, reload);
}

static void lat_reset(struct lat_stats *s)
{
	memset(s, 0, sizeof(*s));
	s->min_ns = U32_MAX;
}

static void lat_record(struct lat_stats *s, u32 ns, bool pending,
		       struct pt_regs *regs)
{
	u64 now = local_clock();
	unsigned long flags;
	unsigned int i;

	raw_spin_lock_irqsave(&lat_lock, flags);
	if (s->last) {
		u64 gap = now - s->last;

		if (gap > s->max_gap_ns)
			s->max_gap_ns = min_t(u64, gap, U32_MAX);
		if (gap > TICK_NS + TICK_NS / 2)
			s->long_gaps++;
	}
	s->last = now;
	s->samples++;
	s->sum_ns += ns;
	s->min_ns = min(s->min_ns, ns);
	s->max_ns = max(s->max_ns, ns);
	if (pending)
		s->pending++;
	for (i = 0; i < NTHR; i++)
		if (ns > thr_us[i] * 1000U)
			s->over[i]++;

	/* Keep the worst samples, largest first (hard sampler only) */
	if (regs && ns > s->worst[NWORST - 1].ns) {
		for (i = NWORST - 1; i > 0 && ns > s->worst[i - 1].ns; i--)
			s->worst[i] = s->worst[i - 1];
		s->worst[i].ns = ns;
		s->worst[i].when = now;
		s->worst[i].user = user_mode(regs);
		s->worst[i].pc = instruction_pointer(regs);
	}
	raw_spin_unlock_irqrestore(&lat_lock, flags);
}

static enum hrtimer_restart hard_fn(struct hrtimer *t)
{
	bool pending;
	u32 ns = lateness_ns(&pending);

	lat_record(&hard, ns, pending, get_irq_regs());
	/* Due before the next tick, so it runs at every tick */
	hrtimer_forward_now(t, ns_to_ktime(NSEC_PER_MSEC));
	return HRTIMER_RESTART;
}

static void soft_fn(struct timer_list *t)
{
	bool pending;
	u32 ns = lateness_ns(&pending);

	lat_record(&soft, ns, pending, NULL);
	if (!READ_ONCE(stopping))
		mod_timer(&soft_timer, jiffies + 1);
}

static void lat_show_one(struct seq_file *m, const char *name,
			 const struct lat_stats *s)
{
	unsigned int i;

	seq_printf(m, "%s: samples %llu", name, s->samples);
	if (!s->samples) {
		seq_puts(m, "\n");
		return;
	}
	seq_printf(m, " min %u us mean %llu us max %u us\n", s->min_ns / 1000,
		   div_u64(div64_u64(s->sum_ns, s->samples), 1000), s->max_ns / 1000);
	seq_printf(m, "%s: later than", name);
	for (i = 0; i < NTHR; i++)
		seq_printf(m, " %uus:%llu", thr_us[i], s->over[i]);
	seq_puts(m, "\n");
	seq_printf(m, "%s: max interval %u us (nominal %u), intervals > %u us: %llu, expiry pending at sample: %llu\n",
		   name, s->max_gap_ns / 1000, TICK_NS / 1000,
		   (TICK_NS + TICK_NS / 2) / 1000, s->long_gaps, s->pending);
	for (i = 0; i < NWORST && s->worst[i].ns; i++) {
		u32 rem;
		u64 sec = div_u64_rem(s->worst[i].when, NSEC_PER_SEC, &rem);

		if (s->worst[i].user)
			seq_printf(m, "%s: worst %u us at %llu.%03u s, interrupted user mode\n",
				   name, s->worst[i].ns / 1000, sec, rem / 1000000);
		else
			seq_printf(m, "%s: worst %u us at %llu.%03u s, interrupted %pS\n",
				   name, s->worst[i].ns / 1000, sec, rem / 1000000,
				   (void *)s->worst[i].pc);
	}
}

static int lat_show(struct seq_file *m, void *v)
{
	struct lat_stats h, s;
	unsigned long flags;
	u64 since;

	raw_spin_lock_irqsave(&lat_lock, flags);
	h = hard;
	s = soft;
	since = started;
	raw_spin_unlock_irqrestore(&lat_lock, flags);

	seq_printf(m, "p2000_latency: tick %d Hz, timer 0 reload %u, sampling for %llu s\n",
		   HZ, reload, div_u64(local_clock() - since, NSEC_PER_SEC));
	lat_show_one(m, "hard", &h);
	lat_show_one(m, "soft", &s);
	return 0;
}

static int lat_open(struct inode *inode, struct file *file)
{
	return single_open(file, lat_show, NULL);
}

static ssize_t lat_write(struct file *file, const char __user *buf,
			 size_t count, loff_t *ppos)
{
	unsigned long flags;

	raw_spin_lock_irqsave(&lat_lock, flags);
	lat_reset(&hard);
	lat_reset(&soft);
	started = local_clock();
	raw_spin_unlock_irqrestore(&lat_lock, flags);
	return count;
}

static const struct proc_ops lat_proc_ops = {
	.proc_open	= lat_open,
	.proc_read	= seq_read,
	.proc_lseek	= seq_lseek,
	.proc_release	= single_release,
	.proc_write	= lat_write,
};

static int __init lat_init(void)
{
	struct device_node *np;
	u32 tctl;

	np = of_find_compatible_node(NULL, NULL, "arkmicro,ark-timer");
	if (!np)
		return -ENODEV;
	/* Read-only use of the registers the timer driver owns */
	tbase = of_iomap(np, 0);
	of_node_put(np);
	if (!tbase)
		return -ENOMEM;

	reload = readl(tbase + TIMER0_TMOD) & TIMER_CNT_MASK;
	tctl = readl(tbase + TIMER0_TCTL);
	/* enabled + periodic, as the timer driver programs the tick */
	if (!reload || (tctl & 3) != 3) {
		pr_err("p2000_latency: timer 0 not a periodic tick (TCTL %#x TMOD %u)\n",
		       tctl, reload);
		iounmap(tbase);
		return -ENODEV;
	}

	lat_reset(&hard);
	lat_reset(&soft);
	started = local_clock();

	if (!proc_create("p2000_latency", 0600, NULL, &lat_proc_ops)) {
		iounmap(tbase);
		return -ENOMEM;
	}

	hrtimer_init(&hard_timer, CLOCK_MONOTONIC, HRTIMER_MODE_REL_HARD);
	hard_timer.function = hard_fn;
	hrtimer_start(&hard_timer, ns_to_ktime(NSEC_PER_MSEC), HRTIMER_MODE_REL_HARD);
	timer_setup(&soft_timer, soft_fn, 0);
	mod_timer(&soft_timer, jiffies + 1);

	pr_info("p2000_latency: sampling the tick (timer 0 reload %u); results in /proc/p2000_latency\n",
		reload);
	return 0;
}

static void __exit lat_exit(void)
{
	WRITE_ONCE(stopping, true);
	del_timer_sync(&soft_timer);
	hrtimer_cancel(&hard_timer);
	remove_proc_entry("p2000_latency", NULL);
	iounmap(tbase);
}

module_init(lat_init);
module_exit(lat_exit);
MODULE_DESCRIPTION("P2000: tick interrupt and timer softirq latency, sampled from the ARK1668 timer");
MODULE_LICENSE("GPL");
