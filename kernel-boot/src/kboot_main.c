/*
 * kboot: boot another ARM zImage from the running vendor Linux 3.4.0 without
 * writing NAND. The vendor kernel has kexec compiled out; this module does
 * the minimum kexec-like handoff itself:
 *
 *   1. read the zImage (optionally with an appended DTB) into pages that lie
 *      above low_limit, so nothing the copy writes can overlap them;
 *   2. optionally read an initrd (a cpio archive) the same way, for initrd_addr;
 *   3. build an ATAG list (core, mem, cmdline, initrd) for physical page 0 + 0x100;
 *   4. without go=1, report the plan, free everything and fail the load
 *      (-ECANCELED), so a dry run leaves nothing behind;
 *   5. with go=1, run the normal reboot preparation (reboot notifiers and
 *      device shutdown, as the reboot command does), then soft_restart() into
 *      the relocation stub, which copies the pages and enters the kernel.
 *
 * Recovery is a power cycle: nothing persistent is touched.
 *
 * Non-exported vendor symbols are resolved with kallsyms_lookup_name(); the
 * module only calls functions, and touches no vendor structure layouts other
 * than struct module (checked by build.sh against the vendor modules).
 *
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman
 */
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/kernel.h>
#include <linux/fs.h>
#include <linux/err.h>
#include <linux/gfp.h>
#include <linux/string.h>
#include <linux/kallsyms.h>
#include <linux/io.h>
#include <asm/setup.h>
#include <asm/memory.h>

#define ZIMAGE_MAGIC	0x016f2818
#define FDT_MAGIC_LE	0xedfe0dd0	/* d0 0d fe ed read little-endian */
#define ATAG_OFFSET	0x100
#define MAX_PAGES	1792		/* 7 MiB image limit (fits below low_limit) */
#define MAX_INITRD_PAGES 256		/* 1 MiB initrd limit */
#define LIST_ORDER	3		/* 8 pages = 4096 list entries */
#define PTRS_ORDER	2		/* 4 pages = 4096 page pointers */
#define MAX_FB		5
#define MARK_PITCH	48		/* rows between progress stripes */
#define MARK_HEIGHT	32		/* rows per stripe */

static char *image;
module_param(image, charp, 0400);
MODULE_PARM_DESC(image, "Path of the zImage (optionally with appended DTB)");
static char *cmdline;
module_param(cmdline, charp, 0400);
MODULE_PARM_DESC(cmdline, "Kernel command line (default: the running kernel's)");
static char *extra;
module_param(extra, charp, 0400);
MODULE_PARM_DESC(extra, "Appended to the command line after a space (e.g. kboot=1)");
static ulong dest = 0x01000000;
module_param(dest, ulong, 0400);
MODULE_PARM_DESC(dest, "Physical load address of the zImage (default 16 MiB)");
static ulong low_limit = 0x01800000;
module_param(low_limit, ulong, 0400);
MODULE_PARM_DESC(low_limit, "Staging pages must lie at or above this physical address");
static ulong mem_size = 180UL << 20;
module_param(mem_size, ulong, 0400);
MODULE_PARM_DESC(mem_size, "ATAG_MEM size in bytes (default 180 MiB)");
static char *initrd;
module_param(initrd, charp, 0400);
MODULE_PARM_DESC(initrd, "Path of an initrd (newc cpio) passed with ATAG_INITRD2 (optional)");
static ulong initrd_addr = 0x01700000;
module_param(initrd_addr, ulong, 0400);
MODULE_PARM_DESC(initrd_addr, "Physical load address of the initrd (default 23 MiB, below low_limit)");
static int mach = -1;
module_param(mach, int, 0400);
MODULE_PARM_DESC(mach, "Machine type (default: the running kernel's)");
static int go;
module_param(go, int, 0400);
MODULE_PARM_DESC(go, "1 = shut down and jump; 0 = dry run only (default)");
static int shutdown = 2;
module_param(shutdown, int, 0400);
MODULE_PARM_DESC(shutdown, "2 = kernel_restart_prepare() (notifiers, device and syscore shutdown); 0 = none");

/*
 * On-screen progress markers (opaque ARGB8888: fb0 uses per-pixel alpha, so
 * alpha must be 0xff or the stripe is transparent). Stripe n (rows n*48 .. n*48+31, in both halves
 * of each double-buffered framebuffer) is painted when stage n is reached:
 * 1 magenta module about to shut devices down (or skip shutdown)
 * 2 green  kernel_restart_prepare() returned (or skipped)
 * 3 blue   entering soft_restart()
 * 4 yellow relocation stub running (MMU off)
 * 5 white  pages copied, entering the new kernel
 */
static ulong fb[MAX_FB];
static int nfb;
module_param_array(fb, ulong, &nfb, 0400);
MODULE_PARM_DESC(fb, "Physical framebuffer addresses for progress stripes");
static ulong fb_stride = 5120;
module_param(fb_stride, ulong, 0400);
MODULE_PARM_DESC(fb_stride, "Framebuffer line length in bytes");
static ulong fb_rows = 960;
module_param(fb_rows, ulong, 0400);
MODULE_PARM_DESC(fb_rows, "Framebuffer virtual height (stripes go in both halves)");
static int mark_test;
module_param(mark_test, int, 0400);
MODULE_PARM_DESC(mark_test, "1 = paint stripe 1 during a dry run, to check visibility");

extern const char kboot_stub_start[], kboot_stub_params[], kboot_stub_end[];

/* Must match the layout of kboot_stub_params in kboot_stub.S. */
struct kboot_params {
	u32 list;
	u32 count;
	u32 mach;
	u32 atags;
	u32 entry;
	u32 fb_count;
	u32 fb_stride;
	u32 fb_half;		/* byte offset of the second buffer half */
	u32 fb[MAX_FB];
};

static void __iomem *fbmap[MAX_FB];
static bool fbioremapped[MAX_FB];

static void map_fbs(unsigned long phys_base)
{
	int i;

	for (i = 0; i < nfb; i++) {
		unsigned long size = fb_stride * fb_rows;

		if (fb[i] >= phys_base && fb[i] + size <= phys_base + mem_size) {
			fbmap[i] = (void __iomem *)phys_to_virt(fb[i]);
		} else {
			fbmap[i] = ioremap_nocache(fb[i], size);
			fbioremapped[i] = fbmap[i] != NULL;
		}
	}
}

static void unmap_fbs(void)
{
	int i;

	for (i = 0; i < nfb; i++)
		if (fbioremapped[i])
			iounmap(fbmap[i]);
}

static void mark(int stage, u32 color)
{
	int i, half, row;
	unsigned long x;

	for (i = 0; i < nfb; i++) {
		if (!fbmap[i])
			continue;
		for (half = 0; half < 2; half++) {
			for (row = 0; row < MARK_HEIGHT; row++) {
				void __iomem *line = fbmap[i] + (stage * MARK_PITCH + row +
						half * (fb_rows / 2)) * fb_stride;

				for (x = 0; x < fb_stride; x += 4)
					__raw_writel(color, line + x);
			}
		}
	}
	wmb();
}

/* Every allocation is recorded here so a dry run or failure frees it all. */
struct alloc {
	unsigned long addr;
	unsigned int order;
};
/*
 * Table size: 2^ALLOCS_ORDER pages = 8192 entries. Pages handed out below
 * low_limit stay recorded until the end, so the table must hold the image and
 * initrd pages plus every free low page the allocator returns first. With 2048
 * entries a 3.8 MB image failed with -ENOMEM on the unit (2026-11-22) whenever
 * more than about 1000 low pages were free.
 */
#define ALLOCS_ORDER	4
static struct alloc *allocs;
static unsigned int nallocs, maxallocs;

static void free_all(void)
{
	unsigned int i;

	/* The initrd may carry the unit's private host key: zero every page first. */
	for (i = 0; i < nallocs; i++) {
		memset((void *)allocs[i].addr, 0, PAGE_SIZE << allocs[i].order);
		free_pages(allocs[i].addr, allocs[i].order);
	}
	nallocs = 0;
	if (allocs)
		free_pages((unsigned long)allocs, ALLOCS_ORDER);
	allocs = NULL;
}

static int record(unsigned long addr, unsigned int order)
{
	if (nallocs >= maxallocs)
		return -ENOMEM;
	allocs[nallocs].addr = addr;
	allocs[nallocs].order = order;
	nallocs++;
	return 0;
}

static unsigned long phys_of(unsigned long virt)
{
	return virt_to_phys((void *)virt);
}

/* Allocate 2^order pages whose physical start is at or above low_limit. */
static unsigned long alloc_high(unsigned int order)
{
	unsigned int tries;

	for (tries = 0; tries < 8 * MAX_PAGES; tries++) {
		/* Never wake the OOM killer on a live unit: fail instead. */
		unsigned long v = __get_free_pages(GFP_KERNEL | __GFP_NORETRY | __GFP_NOWARN, order);

		if (!v)
			return 0;
		if (record(v, order)) {
			free_pages(v, order);
			return 0;
		}
		if (phys_of(v) >= low_limit)
			return v;
		/* Too low: keep it recorded (so it is not handed out again). */
	}
	return 0;
}

static void *sym(const char *name)
{
	return (void *)kallsyms_lookup_name(name);
}

/*
 * Read a whole file into freshly allocated high pages, appending them to
 * pages[] from *npages on. Returns 0 or a negative error; *size gets the byte count.
 */
static int load_file(const char *path, unsigned long *pages, unsigned int *npages,
		     unsigned int max, unsigned long *size)
{
	struct file *f;
	unsigned int first = *npages;
	int err = 0;

	*size = 0;
	f = filp_open(path, O_RDONLY, 0);
	if (IS_ERR(f)) {
		pr_err("kboot: cannot open %s (%ld)\n", path, PTR_ERR(f));
		return PTR_ERR(f);
	}
	for (;;) {
		int n;
		unsigned long v;

		if (*npages - first >= max) {
			pr_err("kboot: %s larger than %u pages\n", path, max);
			err = -EFBIG;
			break;
		}
		v = alloc_high(0);
		if (!v) {
			err = -ENOMEM;
			break;
		}
		memset((void *)v, 0, PAGE_SIZE);
		n = kernel_read(f, (loff_t)(*npages - first) * PAGE_SIZE, (char *)v, PAGE_SIZE);
		if (n < 0) {
			err = n;
			break;
		}
		if (n == 0)
			break;	/* the page stays recorded and is freed on exit */
		pages[(*npages)++] = v;
		*size += n;
		if (n < PAGE_SIZE)
			break;
	}
	filp_close(f, NULL);
	if (err)
		pr_err("kboot: reading %s failed (%d)\n", path, err);
	else if (*npages == first) {
		pr_err("kboot: %s is empty\n", path);
		err = -EINVAL;
	}
	return err;
}

static int __init kboot_init(void)
{
	void (*soft_restart_fn)(unsigned long);
	void (*restart_prepare_fn)(char *);
	unsigned int *arch_type;
	char **saved_cmdline;
	const char *cl, *final_cl;
	unsigned long *pages, list_v, stub_v, atag_v, phys_base;
	struct kboot_params *params;
	struct tag *t;
	u32 *hdr, zstart, zend, zsize, *list;
	unsigned long size = 0, isize = 0;
	unsigned int npages = 0, ipages = 0, i, cl_len, extra_len;
	int ret = -EINVAL, err;

	if (nfb > MAX_FB || (nfb && (fb_stride & 3 || fb_stride > 16384 || fb_rows > 4096 ||
	    (6 * MARK_PITCH + fb_rows / 2) > fb_rows))) {
		pr_err("kboot: bad framebuffer marker parameters\n");
		return -EINVAL;
	}
	if (shutdown != 0 && shutdown != 2) {
		pr_err("kboot: shutdown must be 0 or 2\n");
		return -EINVAL;
	}
	if (!image || !*image) {
		pr_err("kboot: image= is required\n");
		return -EINVAL;
	}
	if ((dest & ~PAGE_MASK) || dest < 0x00800000 || low_limit <= dest) {
		pr_err("kboot: bad dest %#lx / low_limit %#lx\n", dest, low_limit);
		return -EINVAL;
	}

	soft_restart_fn = sym("soft_restart");
	restart_prepare_fn = sym("kernel_restart_prepare");
	arch_type = sym("__machine_arch_type");
	saved_cmdline = sym("saved_command_line");
	/*
	 * The data symbols are only listed with KALLSYMS_ALL; mach= (4200 for the
	 * vendor ARK1680 board) and cmdline= replace them when they are absent.
	 */
	if (!soft_restart_fn || !restart_prepare_fn ||
	    (mach < 0 && !arch_type) || (!(cmdline && *cmdline) && !saved_cmdline)) {
		pr_err("kboot: missing symbol soft_restart=%p prepare=%p arch=%p cmdline=%p\n",
		       soft_restart_fn, restart_prepare_fn, arch_type, saved_cmdline);
		return -ENOENT;
	}
	cl = (cmdline && *cmdline) ? cmdline : *saved_cmdline;
	cl_len = strlen(cl);
	extra_len = (extra && *extra) ? strlen(extra) : 0;
	if (cl_len + 1 + extra_len > 1023) {
		pr_err("kboot: command line too long (%u + %u)\n", cl_len, extra_len);
		return -EINVAL;
	}

	maxallocs = (PAGE_SIZE << ALLOCS_ORDER) / sizeof(struct alloc);
	allocs = (struct alloc *)__get_free_pages(GFP_KERNEL, ALLOCS_ORDER);
	if (!allocs)
		return -ENOMEM;
	nallocs = 0;

	ret = -ENOMEM;
	pages = (unsigned long *)__get_free_pages(GFP_KERNEL, PTRS_ORDER);
	if (!pages || record((unsigned long)pages, PTRS_ORDER)) {
		if (pages)
			free_pages((unsigned long)pages, PTRS_ORDER);
		goto out;
	}

	err = load_file(image, pages, &npages, MAX_PAGES, &size);
	if (err) {
		ret = err;
		goto out;
	}
	if (initrd && *initrd) {
		ipages = npages;
		err = load_file(initrd, pages, &ipages, MAX_INITRD_PAGES, &isize);
		ipages -= npages;	/* pages[npages .. npages + ipages - 1] */
		if (err) {
			ret = err;
			goto out;
		}
	}
	ret = -EINVAL;

	hdr = (u32 *)pages[0];
	zstart = hdr[0x28 / 4];
	zend = hdr[0x2c / 4];
	zsize = zend - zstart;
	if (hdr[0x24 / 4] != ZIMAGE_MAGIC || zend <= zstart || zsize > size) {
		pr_err("kboot: not a zImage (magic %#x start %#x end %#x size %lu)\n",
		       hdr[0x24 / 4], zstart, zend, size);
		goto out;
	}
	if (dest + size + 0x100000 > (ipages ? initrd_addr : low_limit)) {
		pr_err("kboot: image does not fit below %s\n", ipages ? "initrd_addr" : "low_limit");
		goto out;
	}
	if (ipages) {
		if ((initrd_addr & ~PAGE_MASK) || initrd_addr + ipages * PAGE_SIZE > low_limit) {
			pr_err("kboot: initrd at %#lx (%u pages) does not fit below low_limit\n",
			       initrd_addr, ipages);
			goto out;
		}
		if (isize < 6 || memcmp((void *)pages[npages], "070701", 6)) {
			pr_err("kboot: initrd is not a newc cpio archive\n");
			goto out;
		}
		pr_info("kboot: initrd %s: %lu bytes, %u pages -> %#lx\n", initrd, isize, ipages, initrd_addr);
	}
	if (size > zsize) {
		u32 magic = 0;

		if (zsize + 4 <= size)
			magic = *(u32 *)(pages[zsize >> PAGE_SHIFT] + (zsize & ~PAGE_MASK));
		pr_info("kboot: %lu bytes after the zImage, %s\n", size - zsize,
			magic == FDT_MAGIC_LE ? "appended DTB found" : "no DTB magic");
	}

	ret = -ENOMEM;
	list_v = alloc_high(LIST_ORDER);
	stub_v = alloc_high(0);
	atag_v = alloc_high(0);
	if (!list_v || !stub_v || !atag_v)
		goto out;

	/* ATAGs at physical page 0 + 0x100, as U-Boot passes them. */
	phys_base = phys_of(PAGE_OFFSET);
	memset((void *)atag_v, 0, PAGE_SIZE);
	t = (struct tag *)(atag_v + ATAG_OFFSET);
	t->hdr.tag = ATAG_CORE;
	t->hdr.size = tag_size(tag_core);
	t->u.core.flags = 1;
	t->u.core.pagesize = PAGE_SIZE;
	t->u.core.rootdev = 0;
	t = tag_next(t);
	t->hdr.tag = ATAG_MEM;
	t->hdr.size = tag_size(tag_mem32);
	t->u.mem.start = phys_base;
	t->u.mem.size = mem_size;
	t = tag_next(t);
	t->hdr.tag = ATAG_CMDLINE;
	t->hdr.size = (sizeof(struct tag_header) + cl_len + 1 + extra_len + 1 + 3) >> 2;
	memcpy(t->u.cmdline.cmdline, cl, cl_len + 1);
	final_cl = t->u.cmdline.cmdline;
	if (extra_len) {
		t->u.cmdline.cmdline[cl_len] = ' ';
		memcpy(t->u.cmdline.cmdline + cl_len + 1, extra, extra_len + 1);
	}
	t = tag_next(t);
	if (ipages) {
		t->hdr.tag = ATAG_INITRD2;
		t->hdr.size = tag_size(tag_initrd);
		t->u.initrd.start = initrd_addr;
		t->u.initrd.size = isize;
		t = tag_next(t);
	}
	t->hdr.tag = ATAG_NONE;
	t->hdr.size = 0;

	/* (destination, source) pairs: image pages, initrd pages, then the ATAG page. */
	list = (u32 *)list_v;
	for (i = 0; i < npages; i++) {
		list[2 * i] = dest + i * PAGE_SIZE;
		list[2 * i + 1] = phys_of(pages[i]);
	}
	for (i = 0; i < ipages; i++) {
		list[2 * (npages + i)] = initrd_addr + i * PAGE_SIZE;
		list[2 * (npages + i) + 1] = phys_of(pages[npages + i]);
	}
	list[2 * (npages + ipages)] = phys_base;
	list[2 * (npages + ipages) + 1] = phys_of(atag_v);

	if (kboot_stub_end - kboot_stub_start > PAGE_SIZE)
		goto out;
	memcpy((void *)stub_v, kboot_stub_start, kboot_stub_end - kboot_stub_start);
	params = (struct kboot_params *)(stub_v + (kboot_stub_params - kboot_stub_start));
	params->list = phys_of(list_v);
	params->count = npages + ipages + 1;
	params->mach = mach >= 0 ? (u32)mach : *arch_type;
	params->atags = phys_base + ATAG_OFFSET;
	params->entry = dest;
	params->fb_count = nfb;
	params->fb_stride = fb_stride;
	params->fb_half = (fb_rows / 2) * fb_stride;
	for (i = 0; i < (unsigned int)nfb; i++)
		params->fb[i] = fb[i];

	pr_info("kboot: %s: %lu bytes, zImage %u bytes, %u pages -> %#lx\n",
		image, size, zsize, npages, dest);
	pr_info("kboot: stub %#lx list %#lx atags %#x mach %u mem %#lx@%#lx\n",
		phys_of(stub_v), phys_of(list_v), params->atags, params->mach,
		mem_size, phys_base);
	pr_info("kboot: cmdline: %s\n", final_cl);
	pr_info("kboot: shutdown mode %d\n", shutdown);

	for (i = 0; i < (unsigned int)nfb; i++)
		pr_info("kboot: marker fb %#lx stride %lu rows %lu\n", fb[i], fb_stride, fb_rows);
	if (nfb && (go == 1 || mark_test))
		map_fbs(phys_base);

	if (go != 1) {
		if (mark_test)
			mark(1, 0xffff00ff);
		unmap_fbs();
		pr_info("kboot: dry run complete; nothing changed (load fails on purpose)\n");
		ret = -ECANCELED;
		goto out;
	}

	pr_emerg("kboot: shutdown=%d, jumping to %#lx\n", shutdown, dest);
	mark(1, 0xffff00ff);
	/*
	 * The vendor kernel_restart_prepare() runs the reboot notifiers, disables
	 * usermode helpers, then device_shutdown() and syscore_shutdown().
	 */
	if (shutdown == 2)
		restart_prepare_fn(NULL);
	mark(2, 0xff00ff00);
	mark(3, 0xff0000ff);
	soft_restart_fn(phys_of(stub_v));
	/* not reached */
	return -EIO;

out:
	free_all();
	return ret;
}

static void __exit kboot_exit(void)
{
}

module_init(kboot_init);
module_exit(kboot_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Boot another zImage from vendor Linux 3.4 without NAND writes");
