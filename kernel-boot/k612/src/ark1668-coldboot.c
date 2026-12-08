// SPDX-License-Identifier: GPL-2.0
// Copyright (C) 2026 Yoni Gozman
/*
 * P2000 cold-boot fixups for the ArkMicro ARK1668 (Linux 6.12 install image).
 *
 * Until now this kernel was only started by kboot from the running vendor
 * Linux 3.4 and silently inherited its hardware state: clock gates, soft
 * resets, pad mux, the MCU UART's baud rate and the display layer the boot
 * console draws on. Started by the vendor U-Boot (bootz from NAND) it finds
 * U-Boot's state instead. This file brings the registers our drivers do not
 * program themselves to the values recorded on the unit after stock Linux,
 * before any driver probes, and logs what U-Boot had left, so that the first
 * cold boot documents itself on the screen and in the stick log.
 *
 * Everything is described in the device tree (ark1668-p2000-install.dts); with
 * no "p2000,ark1668-coldboot" node this file does nothing, so the same kernel
 * started with the spike device tree behaves as before. Analysis and sources:
 * kernel-boot/k612/research/cold-boot-contract.md.
 *
 *	coldboot {
 *		compatible = "p2000,ark1668-coldboot";
 *		p2000,dry-run;			// optional: log only, write nothing
 *		p2000,stripe = <phys bytes argb>; // optional: fill, after the blocks
 *		p2000,splash = <phys width height linebytes>; // optional, with:
 *		p2000,splash-image = [OMS1 data];	// the picture (branding/)
 *		p2000,splash-console = <phys osd1-address-register>;
 *		p2000,splash-timeout-ms = <ms>;	// 0: no deadline
 *		sys {				// one child per register block,
 *			p2000,base = <0xe4900000 0x200>; // handled in this order
 *			p2000,require = <phys mask val ...>; // optional: touch the
 *					// block only if every (readl(phys) & mask) == val:
 *					// its clock gate open, its reset released
 *			p2000,skip-if = <off mask val>;	// optional: leave the block
 *							// alone if (reg & mask) == val
 *			p2000,dump = <first last ...>;	// offsets logged before/after
 *			p2000,rmw = <off mask val ...>;	// reg = (reg & ~mask) | val
 *		};
 *	};
 *
 * Runs as a postcore initcall: after the timer and interrupt controller, before
 * the platform devices are created and before any of our drivers (GPIO, MUSB,
 * simplefb, the MCU UART) probes. It never writes a register that is not
 * listed in the device tree.
 *
 * The boot splash (research/boot-branding.md): the picture is drawn into the
 * buffer OSD1 shows (p2000,splash) before the blocks switch the display from
 * U-Boot's logo layer to OSD1, so the OpenP2000 screen replaces U-Boot's logo
 * directly. The text console runs as before, on its own simple framebuffer
 * (p2000,splash-console), but hidden: OSD1 is pointed at it (one register
 * write, any context) when
 *   - user space asks: /sys/module/coldboot/parameters/splash = "console"
 *     (init: p2000-diag.on on a stick, no root, the autostart off or failed);
 *   - the kernel panics (oops=panic: every oops) - if the console has not
 *     drawn yet, a red band is painted on the splash instead;
 *   - nothing has taken the screen over after p2000,splash-timeout-ms;
 *   - the LCD driver fails to probe.
 * When the LCD driver binds, the splash is released: from then on the driver
 * owns the display, and nothing here writes a display register again. "redraw"
 * paints the picture once more into the same buffer (the LCD driver's first
 * page: its probe keeps it, but fbcon blanks it when it moves onto the LCD
 * driver's framebuffer), for the time until the UI's first frame.
 * Without p2000,splash nothing of this runs (the same kernel with the spike
 * device tree behaves as before).
 */
#define pr_fmt(fmt) "p2000-coldboot: " fmt

#include <linux/atomic.h>
#include <linux/delay.h>
#include <linux/init.h>
#include <linux/io.h>
#include <linux/kernel.h>
#include <linux/ktime.h>
#include <linux/moduleparam.h>
#include <linux/notifier.h>
#include <linux/of.h>
#include <linux/panic_notifier.h>
#include <linux/platform_device.h>
#include <linux/printk.h>
#include <linux/sizes.h>
#include <linux/string.h>
#include <linux/timer.h>

/* Log the listed <first last> ranges (inclusive), four registers per line. */
static void __init coldboot_dump(struct device_node *np, void __iomem *base,
				 u32 size, const char *when)
{
	int n = of_property_count_u32_elems(np, "p2000,dump");
	int i;

	for (i = 0; i + 1 < n; i += 2) {
		u32 first, last, off;

		if (of_property_read_u32_index(np, "p2000,dump", i, &first) ||
		    of_property_read_u32_index(np, "p2000,dump", i + 1, &last))
			return;
		if ((first & 3) || last < first || last > size - 4) {
			pr_err("%pOFn: bad dump range %#x..%#x\n", np, first, last);
			continue;
		}
		for (off = first & ~0xfU; off <= last; off += 16) {
			u32 v[4];
			int k;

			for (k = 0; k < 4; k++) {
				u32 o = off + 4 * k;

				v[k] = (o >= first && o <= last) ?
					readl(base + o) : 0xdeadbeef;
			}
			pr_info("%pOFn %s +%03x: %08x %08x %08x %08x\n", np, when,
				off, v[0], v[1], v[2], v[3]);
		}
	}
}

/*
 * p2000,require: physical registers (normally the clock gates and soft resets
 * in the sys block, handled first) that must hold before this block is read at
 * all. A read from a block whose clock is off or that is held in reset can
 * abort or hang the bus; this keeps that to the sys block itself, which U-Boot
 * and every later stage access. Not met (e.g. in a dry run on a cold start,
 * where the sys block's writes are not made): the block is left untouched.
 */
static bool __init coldboot_required(struct device_node *np)
{
	int n = of_property_count_u32_elems(np, "p2000,require");
	int i;

	if (n <= 0)
		return true;
	if (n % 3) {
		pr_err("%pOFn: p2000,require is not <phys mask value> triples; block skipped\n", np);
		return false;
	}
	for (i = 0; i < n; i += 3) {
		u32 phys, mask, val, v;
		void __iomem *r;

		if (of_property_read_u32_index(np, "p2000,require", i, &phys) ||
		    of_property_read_u32_index(np, "p2000,require", i + 1, &mask) ||
		    of_property_read_u32_index(np, "p2000,require", i + 2, &val) || (phys & 3))
			return false;
		r = ioremap(phys, 4);
		if (!r) {
			pr_err("%pOFn: cannot map %#x\n", np, phys);
			return false;
		}
		v = readl(r);
		iounmap(r);
		if ((v & mask) != val) {
			pr_warn("%pOFn: left untouched: %#x reads %08x, needs (& %08x) == %08x (clock or reset not confirmed)\n",
				np, phys, v, mask, val);
			return false;
		}
	}
	return true;
}

static void __init coldboot_block(struct device_node *np, bool dry)
{
	u32 reg[2], skip[3];
	void __iomem *base;
	int n, i, same = 0, changed = 0;

	if (of_property_read_u32_array(np, "p2000,base", reg, 2) ||
	    reg[1] < 4 || (reg[0] & 3)) {
		pr_err("%pOFn: no usable p2000,base\n", np);
		return;
	}
	n = of_property_count_u32_elems(np, "p2000,rmw");
	if (n > 0 && n % 3) {
		pr_err("%pOFn: p2000,rmw is not <offset mask value> triples; block skipped\n", np);
		return;
	}
	if (!coldboot_required(np))
		return;
	base = ioremap(reg[0], reg[1]);
	if (!base) {
		pr_err("%pOFn: cannot map %#x\n", np, reg[0]);
		return;
	}
	coldboot_dump(np, base, reg[1], "found");
	if (!of_property_read_u32_array(np, "p2000,skip-if", skip, 3) &&
	    !(skip[0] & 3) && skip[0] <= reg[1] - 4 &&
	    (readl(base + skip[0]) & skip[1]) == skip[2]) {
		pr_info("%pOFn: already set up (+%03x & %08x == %08x), left alone\n",
			np, skip[0], skip[1], skip[2]);
		goto out;
	}
	for (i = 0; i + 2 < n; i += 3) {
		u32 off, mask, val, old, new;

		if (of_property_read_u32_index(np, "p2000,rmw", i, &off) ||
		    of_property_read_u32_index(np, "p2000,rmw", i + 1, &mask) ||
		    of_property_read_u32_index(np, "p2000,rmw", i + 2, &val))
			break;
		if ((off & 3) || off > reg[1] - 4 || (val & ~mask)) {
			pr_err("%pOFn: bad entry <%#x %#x %#x>, ignored\n", np, off, mask, val);
			continue;
		}
		old = readl(base + off);
		new = (old & ~mask) | val;
		if (new == old) {
			same++;
			continue;
		}
		changed++;
		if (!dry)
			writel(new, base + off);
		pr_info("%pOFn +%03x: %08x -> %08x (mask %08x)%s\n", np, off, old,
			new, mask, dry ? " DRY RUN, not written" : "");
	}
	if (n > 0)
		pr_info("%pOFn: %d of %d as after stock Linux, %d %s\n", np, same,
			n / 3, changed, dry ? "would change" : "changed");
	if (changed && !dry) {
		/* Released resets and opened clock gates settle before the next block. */
		mdelay(1);
		coldboot_dump(np, base, reg[1], "now  ");
	}
out:
	iounmap(base);
}

/*
 * A stripe in the boot framebuffer: the first thing this kernel shows. It
 * appears before the console exists, so a boot that dies between here and the
 * framebuffer console still leaves a mark that the kernel started.
 */
static void __init coldboot_stripe(struct device_node *np)
{
	u32 s[3], i;
	void __iomem *fb;

	if (of_property_read_u32_array(np, "p2000,stripe", s, 3))
		return;
	if (!s[1] || (s[0] & 3) || (s[1] & 3) || s[1] > 0x100000) {
		pr_err("bad p2000,stripe\n");
		return;
	}
	fb = ioremap(s[0], s[1]);
	if (!fb) {
		pr_err("cannot map the stripe at %#x\n", s[0]);
		return;
	}
	for (i = 0; i < s[1]; i += 4)
		writel(s[2], fb + i);
	iounmap(fb);
	pr_info("stripe painted at %#x (%u bytes)\n", s[0], s[1]);
}

/* ---- the boot splash and the hidden console -------------------------------- */

enum { SPLASH_NONE, SPLASH_SHOWN, SPLASH_CONSOLE, SPLASH_OFF };
static const char * const splash_names[] = { "none", "splash", "console", "off" };
static atomic_t splash_state = ATOMIC_INIT(SPLASH_NONE);
static u32 splash_geo[4];		/* buffer phys, width, height, line bytes */
static u32 splash_con[2];		/* console buffer phys, OSD1 address register phys */
static const u8 *splash_img;		/* in the device tree blob, kept for "redraw" */
static int splash_img_len;
static void __iomem *splash_fb;		/* the splash buffer, mapped for good */
static void __iomem *splash_osd;	/* OSD1's address register, mapped for good */
static bool splash_console_ready;	/* simplefb bound on splash_con[0]: fbcon has drawn */
static bool splash_drawn;
static u32 splash_timeout_ms;
static struct timer_list splash_timer;
static u32 splash_pal[256];		/* callers are serialised: init, then the param lock */

static u32 oms_le16(const u8 *p)
{
	return p[0] | (u32)p[1] << 8;
}

/*
 * OMS1 (branding/make-brand.py, oms_encode): "OMS1", u16 width, height, colours, 0
 * (little endian), colours x u32 0xAARRGGBB, then pairs of a palette index byte and
 * a LEB128 run length (>= 1), in raster order, covering exactly width x height
 * pixels. With fb NULL the data is only checked.
 */
static int splash_decode(void __iomem *fb)
{
	const u8 *p = splash_img, *end = splash_img + splash_img_len;
	u32 w, h, nc, i, total, done = 0, x = 0, y = 0;

	if (!splash_img || splash_img_len < 12 || memcmp(p, "OMS1", 4))
		return -EINVAL;
	w = oms_le16(p + 4);
	h = oms_le16(p + 6);
	nc = oms_le16(p + 8);
	if (w != splash_geo[1] || h != splash_geo[2] || !nc || nc > 256 || oms_le16(p + 10) ||
	    splash_img_len < 12 + 4 * (int)nc)
		return -EINVAL;
	for (i = 0; i < nc; i++)
		splash_pal[i] = oms_le16(p + 12 + 4 * i) | oms_le16(p + 14 + 4 * i) << 16;
	p += 12 + 4 * nc;
	total = w * h;
	while (p < end) {
		u32 k = *p++, run = 0, sh = 0;
		u8 b;

		do {
			if (p >= end || sh > 21)
				return -EINVAL;
			b = *p++;
			run |= (u32)(b & 0x7f) << sh;
			sh += 7;
		} while (b & 0x80);
		if (k >= nc || !run || run > total - done)
			return -EINVAL;
		done += run;
		if (!fb)
			continue;
		while (run) {
			u32 n = min(run, w - x);
			void __iomem *d = fb + y * splash_geo[3] + 4 * x;

			for (i = 0; i < n; i++)
				writel_relaxed(splash_pal[k], d + 4 * i);
			run -= n;
			x += n;
			if (x == w) {
				x = 0;
				y++;
			}
		}
	}
	if (fb)
		wmb();
	return done == total ? 0 : -EINVAL;
}

/* A red band along the bottom of the splash: the kernel stopped before its console drew. */
static void splash_error_band(void)
{
	u32 x, y;

	for (y = splash_geo[2] - 16; y < splash_geo[2]; y++)
		for (x = 0; x < splash_geo[1]; x++)
			writel_relaxed(0xffd02a20, splash_fb + y * splash_geo[3] + 4 * x);
	wmb();
}

/* Any context (panic, timer, sysfs): show the console instead of the splash. */
static void splash_show_console(const char *why)
{
	if (atomic_cmpxchg(&splash_state, SPLASH_SHOWN, SPLASH_CONSOLE) != SPLASH_SHOWN)
		return;
	if (READ_ONCE(splash_console_ready)) {
		writel(splash_con[0], splash_osd);
		pr_info("splash: console shown (%s)\n", why);
	} else {
		splash_error_band();
		pr_info("splash: console not drawn yet, red band painted (%s)\n", why);
	}
}

static int splash_panic(struct notifier_block *nb, unsigned long ev, void *msg)
{
	splash_show_console("panic");
	return NOTIFY_DONE;
}

static struct notifier_block splash_panic_nb = {
	.notifier_call = splash_panic,
	.priority = INT_MAX,
};

static void splash_timeout(struct timer_list *t)
{
	splash_show_console("no display handover in time");
}

/*
 * The platform bus: simplefb bound on the console buffer means fbcon has drawn
 * there; the LCD driver about to bind takes the display (released for good),
 * failing to bind gives it back to the console.
 */
static int splash_bus_notify(struct notifier_block *nb, unsigned long action, void *data)
{
	struct device *dev = data;
	struct resource *r;
	int old;

	if (!dev->of_node)
		return NOTIFY_DONE;
	if (action == BUS_NOTIFY_BOUND_DRIVER && of_device_is_compatible(dev->of_node, "simple-framebuffer")) {
		r = platform_get_resource(to_platform_device(dev), IORESOURCE_MEM, 0);
		if (r && r->start == splash_con[0])
			WRITE_ONCE(splash_console_ready, true);
	} else if (action == BUS_NOTIFY_BIND_DRIVER && of_device_is_compatible(dev->of_node, "arkmicro,ark1668-lcdc")) {
		old = atomic_xchg(&splash_state, SPLASH_OFF);
		if (old == SPLASH_NONE)
			atomic_set(&splash_state, SPLASH_NONE);
		else if (old != SPLASH_OFF) {
			timer_delete(&splash_timer);
			pr_info("splash: the LCD driver takes the display (was %s)\n", splash_names[old]);
		}
	} else if (action == BUS_NOTIFY_DRIVER_NOT_BOUND &&
		   of_device_is_compatible(dev->of_node, "arkmicro,ark1668-lcdc")) {
		if (atomic_cmpxchg(&splash_state, SPLASH_OFF, SPLASH_SHOWN) == SPLASH_OFF)
			splash_show_console("LCD driver failed to probe");
	}
	return NOTIFY_DONE;
}

static struct notifier_block splash_bus_nb = {
	.notifier_call = splash_bus_notify,
};

/* /sys/module/coldboot/parameters/splash: none, splash, console or off; write
 * "console" (show the console now) or "redraw" (paint the picture again). */
static int splash_param_set(const char *val, const struct kernel_param *kp)
{
	int st = atomic_read(&splash_state);
	ktime_t t0;
	int ret;

	if (sysfs_streq(val, "console")) {
		if (st == SPLASH_CONSOLE)
			return 0;
		if (st != SPLASH_SHOWN)
			return -EPERM;
		splash_show_console("requested");
		return 0;
	}
	if (sysfs_streq(val, "redraw")) {
		if ((st != SPLASH_SHOWN && st != SPLASH_OFF) || !splash_drawn)
			return -EPERM;
		t0 = ktime_get();
		ret = splash_decode(splash_fb);
		pr_info("splash: redrawn (%s) in %lld us\n", ret ? "FAILED" : "ok",
			ktime_us_delta(ktime_get(), t0));
		return ret ? -EIO : 0;
	}
	return -EINVAL;
}

static int splash_param_get(char *buf, const struct kernel_param *kp)
{
	return scnprintf(buf, PAGE_SIZE, "%s\n", splash_names[atomic_read(&splash_state)]);
}

static const struct kernel_param_ops splash_param_ops = {
	.set = splash_param_set,
	.get = splash_param_get,
};
module_param_cb(splash, &splash_param_ops, NULL, 0600);
MODULE_PARM_DESC(splash, "boot splash state; write console or redraw");

/* Before the blocks: the picture into the buffer OSD1 will show. */
static void __init splash_draw_boot(struct device_node *np)
{
	ktime_t t0;
	int ret;

	if (of_property_read_u32_array(np, "p2000,splash", splash_geo, 4))
		return;
	if ((splash_geo[0] & 0xfff) || !splash_geo[1] || !splash_geo[2] || splash_geo[2] < 16 ||
	    splash_geo[3] < 4 * splash_geo[1] || (splash_geo[3] & 3) ||
	    (u64)splash_geo[3] * splash_geo[2] > SZ_16M) {
		pr_err("splash: bad p2000,splash\n");
		return;
	}
	splash_img = of_get_property(np, "p2000,splash-image", &splash_img_len);
	if (splash_decode(NULL)) {
		pr_err("splash: p2000,splash-image is not a valid %ux%u OMS1 picture\n", splash_geo[1], splash_geo[2]);
		return;
	}
	splash_fb = ioremap_wc(splash_geo[0], splash_geo[3] * splash_geo[2]);
	if (!splash_fb) {
		pr_err("splash: cannot map %#x\n", splash_geo[0]);
		return;
	}
	t0 = ktime_get();
	ret = splash_decode(splash_fb);
	splash_drawn = !ret;
	pr_info("splash: %ux%u at %#x from %d bytes: %s in %lld us\n", splash_geo[1], splash_geo[2],
		splash_geo[0], splash_img_len, ret ? "FAILED" : "drawn", ktime_us_delta(ktime_get(), t0));
}

/* After the blocks (which point OSD1 at the splash buffer): arm the console flip. */
static void __init splash_arm(struct device_node *np, bool dry)
{
	if (!splash_fb)
		return;
	if (of_property_read_u32_array(np, "p2000,splash-console", splash_con, 2) ||
	    (splash_con[0] & 0xfff) || (splash_con[1] & 3) || splash_con[0] == splash_geo[0]) {
		pr_err("splash: no usable p2000,splash-console; console flip off\n");
		return;
	}
	if (dry) {
		pr_info("splash: dry run, the console flip is not armed (writes a register)\n");
		return;
	}
	splash_osd = ioremap(splash_con[1], 4);
	if (!splash_osd) {
		pr_err("splash: cannot map %#x\n", splash_con[1]);
		return;
	}
	if (of_property_read_u32(np, "p2000,splash-timeout-ms", &splash_timeout_ms))
		splash_timeout_ms = 0;
	timer_setup(&splash_timer, splash_timeout, 0);
	bus_register_notifier(&platform_bus_type, &splash_bus_nb);
	atomic_notifier_chain_register(&panic_notifier_list, &splash_panic_nb);
	if (!splash_drawn) {
		/* no picture: the console as before, from the start (fbcon clears it) */
		atomic_set(&splash_state, SPLASH_CONSOLE);
		writel(splash_con[0], splash_osd);
		pr_info("splash: picture not drawn; console at %#x shown\n", splash_con[0]);
		return;
	}
	atomic_set(&splash_state, SPLASH_SHOWN);
	if (splash_timeout_ms)
		mod_timer(&splash_timer, jiffies + msecs_to_jiffies(splash_timeout_ms));
	pr_info("splash: shown; console at %#x hidden until requested, a panic, the LCD driver failing or %u ms without handover\n",
		splash_con[0], splash_timeout_ms);
}

static int __init p2000_coldboot_init(void)
{
	struct device_node *np, *child;
	bool dry;

	np = of_find_compatible_node(NULL, NULL, "p2000,ark1668-coldboot");
	if (!np)
		return 0;
	if (!of_device_is_available(np)) {
		pr_info("node disabled, nothing done\n");
		goto out;
	}
	dry = of_property_read_bool(np, "p2000,dry-run");
	pr_info("bringing inherited registers to their state after stock Linux%s\n",
		dry ? " (DRY RUN)" : "");
	splash_draw_boot(np);
	for_each_available_child_of_node(np, child)
		coldboot_block(child, dry);
	splash_arm(np, dry);
	coldboot_stripe(np);
out:
	of_node_put(np);
	return 0;
}
postcore_initcall(p2000_coldboot_init);
