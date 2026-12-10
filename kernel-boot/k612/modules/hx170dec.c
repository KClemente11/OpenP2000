// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Hantro G1 (hx170, product 0x6731) decoder register access for the stock
 * libmfc.so (/dev/hx170dec), P2000 Linux 6.12 port.
 *
 * Ported from ArkMicro's 4.19 drivers/soc/arkmicro/hx170dec/hx170dec.c
 * (github.com/yogihybo/linux-arkmicro fee2b89e; Copyright (C) 2009 Hantro
 * Products Oy), with which the unit's own libmfc.so decoded H.264 on the
 * hardware under 4.19. The misc-device ABI is unchanged (ioctl magic 'k',
 * numbers 3, 4, 7-18 and 20, struct core_desc, 60 decoder and 41
 * post-processor registers).
 *
 * Left out: the in-kernel JPEG boot-animation decoder (it calls the vendor
 * LCD driver) and the clock framework (6.12 has no ARK clock driver). The
 * decoder clock is instead checked directly: its three gate bits, which 4.19's
 * clock driver set for "mfcclk" (system registers 0x44 bit 9, 0x4c bit 3,
 * 0x50 bit 22), are read before any decoder register is touched. If one is
 * clear, probe stops unless the module is loaded with enable_clock=1, which
 * sets them exactly as 4.19's clk_sys_enable() did. The clock source and
 * divider (0x64) are left as the vendor system set them and only logged. The
 * product ID must read 0x6731, or probe stops.
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * drivers/soc/arkmicro/hx170dec/hx170dec.c):
 *
 *   On2/Hantro G1 decoder/pp driver. Single core version.
 *
 *   Copyright (C) 2009  Hantro Products Oy.
 *
 *   This program is free software; you can redistribute it and/or
 *   modify it under the terms of the GNU General Public License
 *   as published by the Free Software Foundation; either version 2
 *   of the License, or (at your option) any later version.
 *
 *   MODULE_AUTHOR("Hantro Products Oy"); MODULE_LICENSE("GPL")
 *
 * Ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026.
 */
#include <linux/fs.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/semaphore.h>
#include <linux/uaccess.h>
#include <linux/wait.h>

struct core_desc {
	__u32 id;
	__u32 __user *regs;
	__u32 size;
};

#define HX170DEC_IOC_MAGIC		'k'
#define HX170DEC_IOCGHWOFFSET		_IOR(HX170DEC_IOC_MAGIC, 3, unsigned long *)
#define HX170DEC_IOCGHWIOSIZE		_IOR(HX170DEC_IOC_MAGIC, 4, unsigned int *)
#define HX170DEC_IOC_MC_OFFSETS		_IOR(HX170DEC_IOC_MAGIC, 7, unsigned long *)
#define HX170DEC_IOC_MC_CORES		_IOR(HX170DEC_IOC_MAGIC, 8, unsigned int *)
#define HX170DEC_IOCS_DEC_PUSH_REG	_IOW(HX170DEC_IOC_MAGIC, 9, struct core_desc *)
#define HX170DEC_IOCS_PP_PUSH_REG	_IOW(HX170DEC_IOC_MAGIC, 10, struct core_desc *)
#define HX170DEC_IOCH_DEC_RESERVE	_IO(HX170DEC_IOC_MAGIC, 11)
#define HX170DEC_IOCT_DEC_RELEASE	_IO(HX170DEC_IOC_MAGIC, 12)
#define HX170DEC_IOCQ_PP_RESERVE	_IO(HX170DEC_IOC_MAGIC, 13)
#define HX170DEC_IOCT_PP_RELEASE	_IO(HX170DEC_IOC_MAGIC, 14)
#define HX170DEC_IOCX_DEC_WAIT		_IOWR(HX170DEC_IOC_MAGIC, 15, struct core_desc *)
#define HX170DEC_IOCX_PP_WAIT		_IOWR(HX170DEC_IOC_MAGIC, 16, struct core_desc *)
#define HX170DEC_IOCS_DEC_PULL_REG	_IOWR(HX170DEC_IOC_MAGIC, 17, struct core_desc *)
#define HX170DEC_IOCS_PP_PULL_REG	_IOWR(HX170DEC_IOC_MAGIC, 18, struct core_desc *)
#define HX170DEC_IOX_ASIC_ID		_IOWR(HX170DEC_IOC_MAGIC, 20, __u32 *)

#define VDEC_MAX_CORES		1
#define VDEC_NUM_REGS_DEC	60
#define VDEC_NUM_REGS_PP	41
#define VDEC_DEC_FIRST_REG	0
#define VDEC_DEC_LAST_REG	59
#define VDEC_PP_FIRST_REG	60
#define VDEC_PP_LAST_REG	100

#define VDEC_IDR		0x00
#define VDEC_IDR_PROD_ID	(0xffff << 16)
#define VDEC_DIR		0x04
#define VDEC_DIR_ID		0x10
#define VDEC_DIR_ABORT		0x20
#define VDEC_DIR_ISET		0x100
#define VDEC_PPIR		0xf0
#define VDEC_PPIR_ID		0x10
#define VDEC_PPIR_ISET		0x100

#define HX170_PRODUCT_ID	0x6731

/* mfcclk in the P305 project's 4.19 ark1668.dtsi: enable-reg / enable-offset, and reg. */
static const struct { u16 reg; u8 bit; } mfc_gates[] = { { 0x44, 9 }, { 0x4c, 3 }, { 0x50, 22 } };
#define MFC_CLKSEL		0x64

static bool enable_clock;
module_param(enable_clock, bool, 0444);
MODULE_PARM_DESC(enable_clock, "set the decoder clock gate bits if the vendor system left one clear");

struct vdec_device {
	struct miscdevice misc;
	void __iomem *mmio_base;
	struct device *dev;
	int irq;
	unsigned int num_cores;
	unsigned long iobaseaddr;	/* unsigned long: the ABI copies sizeof() */
	unsigned int iosize;
	wait_queue_head_t dec_wq;
	wait_queue_head_t pp_wq;
	bool dec_irq_done;
	bool pp_irq_done;
	struct semaphore dec_sem;
	struct semaphore pp_sem;
	struct file *dec_owner;
	struct file *pp_owner;
	struct fasync_struct *async_queue_dec;
	struct fasync_struct *async_queue_pp;
	u32 regs[VDEC_NUM_REGS_DEC + VDEC_NUM_REGS_PP];
};

static inline void vdec_writel(const struct vdec_device *p, unsigned int off, u32 val)
{
	/* The 4.19 driver reads before every write; kept as is. */
	(void)readl(p->mmio_base + off);
	writel(val, p->mmio_base + off);
}

static inline u32 vdec_readl(const struct vdec_device *p, unsigned int off)
{
	return readl(p->mmio_base + off);
}

/* Write [begin..end]; the first (interrupt) register goes last. */
static int vdec_regs_write(struct vdec_device *p, int begin, int end, const struct core_desc *core)
{
	int i;

	if (copy_from_user(&p->regs[begin], core->regs, (end - begin + 1) * 4))
		return -EFAULT;
	for (i = end; i >= begin; i--)
		vdec_writel(p, 4 * i, p->regs[i]);
	return 0;
}

static int vdec_regs_read(struct vdec_device *p, int begin, int end, const struct core_desc *core)
{
	int i;

	for (i = end; i >= begin; i--)
		p->regs[i] = vdec_readl(p, 4 * i);
	if (copy_to_user(core->regs, &p->regs[begin], (end - begin + 1) * 4))
		return -EFAULT;
	return 0;
}

static int vdec_open(struct inode *inode, struct file *filp)
{
	/* misc_open() set private_data to our miscdevice. */
	filp->private_data = container_of(filp->private_data, struct vdec_device, misc);
	return 0;
}

static int vdec_fasync(int fd, struct file *filp, int mode)
{
	struct vdec_device *p = filp->private_data;
	int ret;

	ret = fasync_helper(fd, filp, mode, &p->async_queue_dec);
	if (ret < 0)
		return ret;
	return fasync_helper(fd, filp, mode, &p->async_queue_pp);
}

static int vdec_release(struct inode *inode, struct file *filp)
{
	struct vdec_device *p = filp->private_data;

	vdec_fasync(-1, filp, 0);
	/* A client that exits while holding the decoder or post-processor frees it. */
	if (p->dec_owner == filp) {
		p->dec_owner = NULL;
		p->dec_irq_done = false;
		up(&p->dec_sem);
	}
	if (p->pp_owner == filp) {
		p->pp_owner = NULL;
		p->pp_irq_done = false;
		up(&p->pp_sem);
	}
	return 0;
}

static long vdec_ioctl(struct file *filp, unsigned int cmd, unsigned long arg)
{
	struct vdec_device *p = filp->private_data;
	void __user *argp = (void __user *)arg;
	struct core_desc core;
	long ret = 0;
	u32 reg;

	switch (cmd) {
	case HX170DEC_IOX_ASIC_ID:
		reg = vdec_readl(p, VDEC_IDR);
		return copy_to_user(argp, &reg, sizeof(reg)) ? -EFAULT : 0;
	case HX170DEC_IOC_MC_OFFSETS:
	case HX170DEC_IOCGHWOFFSET:
		return copy_to_user(argp, &p->iobaseaddr, sizeof(p->iobaseaddr)) ? -EFAULT : 0;
	case HX170DEC_IOCGHWIOSIZE:
		return copy_to_user(argp, &p->iosize, sizeof(p->iosize)) ? -EFAULT : 0;
	case HX170DEC_IOC_MC_CORES:
		return copy_to_user(argp, &p->num_cores, sizeof(p->num_cores)) ? -EFAULT : 0;

	case HX170DEC_IOCS_DEC_PUSH_REG:
	case HX170DEC_IOCS_PP_PUSH_REG:
	case HX170DEC_IOCS_DEC_PULL_REG:
	case HX170DEC_IOCS_PP_PULL_REG:
	case HX170DEC_IOCX_DEC_WAIT:
	case HX170DEC_IOCX_PP_WAIT:
		if (copy_from_user(&core, argp, sizeof(core)))
			return -EFAULT;
		break;

	case HX170DEC_IOCH_DEC_RESERVE:
		if (down_interruptible(&p->dec_sem))
			return -ERESTARTSYS;
		p->dec_owner = filp;
		return 0;	/* core id */
	case HX170DEC_IOCT_DEC_RELEASE:
		p->dec_owner = NULL;
		up(&p->dec_sem);
		return 0;
	case HX170DEC_IOCQ_PP_RESERVE:
		if (down_interruptible(&p->pp_sem))
			return -ERESTARTSYS;
		p->pp_owner = filp;
		return 0;
	case HX170DEC_IOCT_PP_RELEASE:
		p->pp_owner = NULL;
		up(&p->pp_sem);
		return 0;

	default:
		dev_warn(p->dev, "unknown ioctl %#x\n", cmd);
		return -EINVAL;
	}

	switch (cmd) {
	case HX170DEC_IOCS_DEC_PUSH_REG:
		/* Skip the read-only ID register. */
		core.regs++;
		return vdec_regs_write(p, VDEC_DEC_FIRST_REG + 1, VDEC_DEC_LAST_REG, &core);
	case HX170DEC_IOCS_PP_PUSH_REG:
		/* The last five post-processor registers are read-only or unused. */
		return vdec_regs_write(p, VDEC_PP_FIRST_REG, VDEC_PP_LAST_REG - 5, &core);
	case HX170DEC_IOCS_DEC_PULL_REG:
		return vdec_regs_read(p, VDEC_DEC_FIRST_REG, VDEC_DEC_LAST_REG, &core);
	case HX170DEC_IOCS_PP_PULL_REG:
		return vdec_regs_read(p, VDEC_PP_FIRST_REG, VDEC_PP_LAST_REG, &core);
	case HX170DEC_IOCX_DEC_WAIT:
		ret = wait_event_interruptible(p->dec_wq, READ_ONCE(p->dec_irq_done));
		WRITE_ONCE(p->dec_irq_done, false);
		if (ret)
			return ret;
		return vdec_regs_read(p, VDEC_DEC_FIRST_REG, VDEC_DEC_LAST_REG, &core);
	case HX170DEC_IOCX_PP_WAIT:
		ret = wait_event_interruptible(p->pp_wq, READ_ONCE(p->pp_irq_done));
		WRITE_ONCE(p->pp_irq_done, false);
		if (ret)
			return ret;
		return vdec_regs_read(p, VDEC_PP_FIRST_REG, VDEC_PP_LAST_REG, &core);
	}
	return -EINVAL;
}

static const struct file_operations vdec_fops = {
	.owner		= THIS_MODULE,
	.llseek		= noop_llseek,
	.open		= vdec_open,
	.release	= vdec_release,
	.unlocked_ioctl	= vdec_ioctl,
	.fasync		= vdec_fasync,
};

static irqreturn_t vdec_isr(int irq, void *dev_id)
{
	struct vdec_device *p = dev_id;
	u32 dir, ppir;
	int handled = 0;

	dir = vdec_readl(p, VDEC_DIR);
	if (dir & VDEC_DIR_ISET) {
		vdec_writel(p, VDEC_DIR, dir & ~VDEC_DIR_ISET);
		WRITE_ONCE(p->dec_irq_done, true);
		wake_up_interruptible(&p->dec_wq);
		kill_fasync(&p->async_queue_dec, SIGIO, POLL_IN);
		handled++;
	}
	ppir = vdec_readl(p, VDEC_PPIR);
	if (ppir & VDEC_PPIR_ISET) {
		vdec_writel(p, VDEC_PPIR, ppir & ~VDEC_PPIR_ISET);
		WRITE_ONCE(p->pp_irq_done, true);
		wake_up_interruptible(&p->pp_wq);
		kill_fasync(&p->async_queue_pp, SIGIO, POLL_IN);
		handled++;
	}
	if (!handled) {
		dev_warn_ratelimited(p->dev, "spurious IRQ (DIR=%08x PPIR=%08x)\n", dir, ppir);
		return IRQ_NONE;
	}
	return IRQ_HANDLED;
}

/* Check (and only with enable_clock=1, set) the decoder clock gates. */
static int vdec_check_clock(struct device *dev, void __iomem *sys)
{
	unsigned int i, clear = 0;

	for (i = 0; i < ARRAY_SIZE(mfc_gates); i++)
		if (!(readl(sys + mfc_gates[i].reg) & BIT(mfc_gates[i].bit)))
			clear |= BIT(i);
	dev_info(dev, "clock gates 0x44=%08x 0x4c=%08x 0x50=%08x, clock select 0x64=%08x\n",
		 readl(sys + 0x44), readl(sys + 0x4c), readl(sys + 0x50), readl(sys + MFC_CLKSEL));
	if (!clear)
		return 0;
	if (!enable_clock)
		return dev_err_probe(dev, -ENODEV,
				     "decoder clock gated (mask %#x); not touching the decoder (load with enable_clock=1 to set the gates)\n",
				     clear);
	for (i = 0; i < ARRAY_SIZE(mfc_gates); i++)
		writel(readl(sys + mfc_gates[i].reg) | BIT(mfc_gates[i].bit), sys + mfc_gates[i].reg);
	dev_info(dev, "set decoder clock gates (mask %#x)\n", clear);
	return 0;
}

static int vdec_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct vdec_device *p;
	struct resource *res, *sres;
	void __iomem *sys;
	u32 hwid;
	int ret;

	p = devm_kzalloc(dev, sizeof(*p), GFP_KERNEL);
	if (!p)
		return -ENOMEM;
	p->dev = dev;
	platform_set_drvdata(pdev, p);

	/* The system register block is shared (USB glue, pads): map, don't claim. */
	sres = platform_get_resource_byname(pdev, IORESOURCE_MEM, "sys");
	if (!sres)
		return dev_err_probe(dev, -EINVAL, "no \"sys\" registers\n");
	sys = devm_ioremap(dev, sres->start, resource_size(sres));
	if (!sys)
		return -ENOMEM;
	ret = vdec_check_clock(dev, sys);
	if (ret)
		return ret;

	res = platform_get_resource_byname(pdev, IORESOURCE_MEM, "vdec");
	p->mmio_base = devm_ioremap_resource(dev, res);
	if (IS_ERR(p->mmio_base))
		return PTR_ERR(p->mmio_base);

	hwid = vdec_readl(p, VDEC_IDR);
	dev_info(dev, "product ID %#x (revision %u.%u.%u)\n", (hwid & VDEC_IDR_PROD_ID) >> 16,
		 (hwid >> 12) & 0xf, (hwid >> 4) & 0xff, hwid & 0xf);
	if ((hwid & VDEC_IDR_PROD_ID) >> 16 != HX170_PRODUCT_ID)
		return dev_err_probe(dev, -ENODEV, "not an hx170 (expected %#x)\n", HX170_PRODUCT_ID);

	/* Stop and mask the decoder and post-processor before taking the interrupt. */
	vdec_writel(p, VDEC_DIR, VDEC_DIR_ID | VDEC_DIR_ABORT);
	vdec_writel(p, VDEC_PPIR, VDEC_PPIR_ID);

	p->num_cores = VDEC_MAX_CORES;
	p->iosize = resource_size(res);
	p->iobaseaddr = res->start;
	init_waitqueue_head(&p->dec_wq);
	init_waitqueue_head(&p->pp_wq);
	sema_init(&p->dec_sem, VDEC_MAX_CORES);
	sema_init(&p->pp_sem, 1);

	p->irq = platform_get_irq(pdev, 0);
	if (p->irq < 0)
		return p->irq;
	ret = devm_request_irq(dev, p->irq, vdec_isr, 0, "hx170dec", p);
	if (ret)
		return dev_err_probe(dev, ret, "irq %d\n", p->irq);

	/* stock libmfc.so opens /tmp/dev/hx170, a link to this node. */
	p->misc.minor = MISC_DYNAMIC_MINOR;
	p->misc.name = "hx170dec";
	p->misc.fops = &vdec_fops;
	p->misc.parent = dev;
	ret = misc_register(&p->misc);
	if (ret)
		return ret;
	dev_info(dev, "hx170 decoder at %pR, irq %d, /dev/hx170dec minor %d\n",
		 res, p->irq, p->misc.minor);
	return 0;
}

static void vdec_remove(struct platform_device *pdev)
{
	struct vdec_device *p = platform_get_drvdata(pdev);

	misc_deregister(&p->misc);
	vdec_writel(p, VDEC_DIR, VDEC_DIR_ID | VDEC_DIR_ABORT);
	vdec_writel(p, VDEC_PPIR, VDEC_PPIR_ID);
}

static const struct of_device_id vdec_of_match[] = {
	{ .compatible = "on2,ark-vdec" },
	{ }
};
MODULE_DEVICE_TABLE(of, vdec_of_match);

static struct platform_driver vdec_driver = {
	.probe	= vdec_probe,
	.remove	= vdec_remove,
	.driver	= {
		.name		= "hx170dec",
		.of_match_table	= vdec_of_match,
	},
};
module_platform_driver(vdec_driver);

MODULE_AUTHOR("Hantro Products Oy");
MODULE_DESCRIPTION("Hantro G1 (hx170) decoder register access for libmfc (P2000 6.12 port)");
MODULE_LICENSE("GPL");
