// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Physically contiguous memory for the Hantro decoder (/dev/memalloc),
 * P2000 Linux 6.12 port.
 *
 * Ported from ArkMicro's 4.19 drivers/soc/arkmicro/memalloc.c
 * (github.com/yogihybo/linux-arkmicro fee2b89e; Copyright (C) 2009 Hantro
 * Products Oy), which the stock libmfc.so used for hardware H.264 decoding on
 * this unit under 4.19. The userspace ABI is unchanged: ioctl 'k' 1 allocates
 * (MemallocParams in/out), 'k' 2 frees by bus address, 'k' 6 flushes the L2
 * cache over a range, and mmap() with the bus address as offset maps a block
 * this file allocated.
 *
 * Changes from 4.19: dma_alloc_coherent() (dma_zalloc_coherent() is gone),
 * class_create() without the module argument, a mutex instead of a spinlock
 * (allocation and copy_*_user() sleep), no lock leak on a failed copy in the
 * flush ioctl, failed copies are reported, and mmap() maps write-combined
 * (the attribute ARMv7 gives coherent DMA memory, and what the 4.19 driver's
 * phys_mem_access_prot() returned for an O_SYNC open of RAM).
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * drivers/soc/arkmicro/memalloc.c):
 *
 *   Physically contiguous memory allocator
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
#include <linux/device.h>
#include <linux/dma-mapping.h>
#include <linux/fs.h>
#include <linux/list.h>
#include <linux/mm.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/sizes.h>
#include <linux/slab.h>
#include <linux/uaccess.h>
#include <asm/outercache.h>

#define MEMALLOC_IOC_MAGIC		'k'
typedef struct {
	unsigned int busAddress;
	unsigned int size;
} MemallocParams;
#define MEMALLOC_IOCXGETBUFFER		_IOWR(MEMALLOC_IOC_MAGIC, 1, MemallocParams *)
#define MEMALLOC_IOCSFREEBUFFER		_IOW(MEMALLOC_IOC_MAGIC, 2, unsigned long)
#define MEMALLOC_IOCSFLUSHRAMBUFFER	_IOW(MEMALLOC_IOC_MAGIC, 6, unsigned long)

struct memalloc_drv {
	const struct class *class;
	struct device *dev;
	int major;
};

struct memalloc_file {
	struct memalloc_drv *parent;
	struct list_head blocks;
	struct mutex lock;
};

struct memalloc_block {
	struct list_head n;
	dma_addr_t dma_handle;
	void *virt_addr;
	size_t size;	/* page aligned */
};

static struct memalloc_drv memalloc;

static int alloc_block(struct device *dev, struct memalloc_block **pp, size_t *size)
{
	struct memalloc_block *p;

	if (!*size || *size > SZ_64M)
		return -EINVAL;
	p = kmalloc(sizeof(*p), GFP_KERNEL);
	if (!p)
		return -ENOMEM;
	p->size = PAGE_ALIGN(*size);
	p->virt_addr = dma_alloc_coherent(dev, p->size, &p->dma_handle, GFP_KERNEL);
	if (!p->virt_addr) {
		dev_err(dev, "allocation of %zu bytes failed\n", p->size);
		kfree(p);
		return -ENOMEM;
	}
	dev_dbg(dev, "alloc PA=%pad size=%zu\n", &p->dma_handle, p->size);
	*size = p->size;
	*pp = p;
	return 0;
}

static void free_block(struct device *dev, struct memalloc_block *p)
{
	dev_dbg(dev, "free PA=%pad\n", &p->dma_handle);
	dma_free_coherent(dev, p->size, p->virt_addr, p->dma_handle);
	kfree(p);
}

static long memalloc_ioctl(struct file *filp, unsigned int cmd, unsigned long arg)
{
	struct memalloc_file *fc = filp->private_data;
	struct device *dev = fc->parent->dev;
	void __user *argp = (void __user *)arg;
	struct memalloc_block *p;
	MemallocParams mp;
	unsigned int bus;
	size_t sz;
	long ret;

	if (!arg)
		return -EFAULT;

	switch (cmd) {
	case MEMALLOC_IOCXGETBUFFER:
		if (copy_from_user(&mp, argp, sizeof(mp)))
			return -EFAULT;
		sz = mp.size;
		mutex_lock(&fc->lock);
		ret = alloc_block(dev, &p, &sz);
		if (!ret) {
			mp.busAddress = p->dma_handle;
			mp.size = sz;
			if (copy_to_user(argp, &mp, sizeof(mp))) {
				free_block(dev, p);
				ret = -EFAULT;
			} else {
				list_add(&p->n, &fc->blocks);
			}
		}
		mutex_unlock(&fc->lock);
		return ret;

	case MEMALLOC_IOCSFREEBUFFER:
		if (get_user(bus, (unsigned int __user *)argp))
			return -EFAULT;
		ret = -EINVAL;
		mutex_lock(&fc->lock);
		list_for_each_entry(p, &fc->blocks, n) {
			if (p->dma_handle == bus) {
				list_del(&p->n);
				free_block(dev, p);
				ret = 0;
				break;
			}
		}
		mutex_unlock(&fc->lock);
		return ret;

	case MEMALLOC_IOCSFLUSHRAMBUFFER:
		if (copy_from_user(&mp, argp, sizeof(mp)))
			return -EFAULT;
		if (!mp.busAddress || !mp.size || mp.busAddress + mp.size < mp.busAddress)
			return -EFAULT;	/* the 4.19 driver's result for a null range */
		outer_flush_range(mp.busAddress, mp.busAddress + mp.size);
		return 0;

	default:
		return -ENOIOCTLCMD;
	}
}

static int memalloc_open(struct inode *inode, struct file *filp)
{
	struct memalloc_file *fc;

	if (iminor(inode) != 0)
		return -EINVAL;
	fc = kzalloc(sizeof(*fc), GFP_KERNEL);
	if (!fc)
		return -ENOMEM;
	INIT_LIST_HEAD(&fc->blocks);
	mutex_init(&fc->lock);
	fc->parent = &memalloc;
	filp->private_data = fc;
	return 0;
}

static int memalloc_release(struct inode *inode, struct file *filp)
{
	struct memalloc_file *fc = filp->private_data;
	struct memalloc_block *p, *tmp;

	list_for_each_entry_safe(p, tmp, &fc->blocks, n) {
		list_del(&p->n);
		free_block(fc->parent->dev, p);
	}
	mutex_destroy(&fc->lock);
	kfree(fc);
	return 0;
}

static int memalloc_mmap(struct file *filp, struct vm_area_struct *vma)
{
	struct memalloc_file *fc = filp->private_data;
	size_t size = vma->vm_end - vma->vm_start;
	struct memalloc_block *p;
	bool found = false;

	/* Only a block this file allocated, from its start. */
	mutex_lock(&fc->lock);
	list_for_each_entry(p, &fc->blocks, n) {
		if ((u64)p->dma_handle == ((u64)vma->vm_pgoff << PAGE_SHIFT) &&
		    size <= p->size) {
			found = true;
			break;
		}
	}
	mutex_unlock(&fc->lock);
	if (!found)
		return -EPERM;

	vma->vm_page_prot = pgprot_writecombine(vma->vm_page_prot);
	return remap_pfn_range(vma, vma->vm_start, vma->vm_pgoff, size,
			       vma->vm_page_prot) ? -EAGAIN : 0;
}

static const struct file_operations memalloc_fops = {
	.owner		= THIS_MODULE,
	.open		= memalloc_open,
	.release	= memalloc_release,
	.unlocked_ioctl	= memalloc_ioctl,
	.llseek		= noop_llseek,
	.mmap		= memalloc_mmap,
};

static int __init memalloc_init(void)
{
	struct memalloc_drv *m = &memalloc;
	int ret;

	m->major = register_chrdev(0, "memalloc", &memalloc_fops);
	if (m->major < 0)
		return m->major;
	m->class = class_create("memalloc-cls");
	if (IS_ERR(m->class)) {
		ret = PTR_ERR(m->class);
		goto err_chrdev;
	}
	m->dev = device_create(m->class, NULL, MKDEV(m->major, 0), NULL, "memalloc");
	if (IS_ERR(m->dev)) {
		ret = PTR_ERR(m->dev);
		goto err_class;
	}
	ret = dma_coerce_mask_and_coherent(m->dev, DMA_BIT_MASK(32));
	if (ret)
		goto err_dev;
	dev_info(m->dev, "contiguous allocator, major %d\n", m->major);
	return 0;

err_dev:
	device_destroy(m->class, MKDEV(m->major, 0));
err_class:
	class_destroy(m->class);
err_chrdev:
	unregister_chrdev(m->major, "memalloc");
	return ret;
}
module_init(memalloc_init);

static void __exit memalloc_exit(void)
{
	struct memalloc_drv *m = &memalloc;

	device_destroy(m->class, MKDEV(m->major, 0));
	class_destroy(m->class);
	unregister_chrdev(m->major, "memalloc");
}
module_exit(memalloc_exit);

MODULE_AUTHOR("Hantro Products Oy");
MODULE_DESCRIPTION("Contiguous memory allocator for the Hantro decoder (P2000 6.12 port)");
MODULE_LICENSE("GPL");
