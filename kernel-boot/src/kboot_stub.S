/*
 * kboot relocation stub. soft_restart() enters it at its physical address
 * with the MMU, I-cache and D-cache already off and interrupts masked.
 * It copies each page listed in the parameter block to its destination,
 * then enters the new kernel with the ARM boot protocol:
 * r0 = 0, r1 = machine type, r2 = physical address of the ATAG list.
 *
 * When framebuffers are given, it paints progress stripe 4 (yellow) on entry
 * and stripe 5 (white) after the copy, directly in physical memory.
 *
 * Position independent: kboot copies it into a page of its own and fills
 * kboot_stub_params before the jump. Only registers are used; no stack.
 *
 * SPDX-License-Identifier: GPL-2.0
 * Copyright (C) 2026 Yoni Gozman
 */
#define P_LIST		0
#define P_COUNT		4
#define P_MACH		8
#define P_ATAGS		12
#define P_ENTRY		16
#define P_FBCOUNT	20
#define P_STRIDE	24
#define P_HALF		28
#define P_FB		32
#define MARK_PITCH	48
#define MARK_HEIGHT	32

	.text
	.arm
	.align	5
	.globl	kboot_stub_start
kboot_stub_start:
	adr	r9, kboot_stub_params
	mov	r0, #4			@ stage 4: stub running
	movw	r1, #0xff00
	movt	r1, #0xffff		@ opaque yellow (ARGB)
	bl	paint
	ldr	r4, [r9, #P_LIST]	@ physical address of the (dst, src) list
	ldr	r5, [r9, #P_COUNT]	@ number of list entries (pages)
1:	subs	r5, r5, #1
	bmi	3f
	ldmia	r4!, {r6, r7}		@ r6 = destination, r7 = source (physical)
	mov	r8, #4096
2:	ldmia	r7!, {r0-r3, r10-r12, lr}
	stmia	r6!, {r0-r3, r10-r12, lr}
	subs	r8, r8, #32
	bne	2b
	b	1b
3:	mov	r0, #5			@ stage 5: copied, entering the kernel
	movw	r1, #0xffff
	movt	r1, #0xffff		@ opaque white (ARGB)
	bl	paint
	mov	r0, #0
	mcr	p15, 0, r0, c7, c5, 6	@ invalidate the branch predictor
	dsb
	isb
	ldr	r1, [r9, #P_MACH]	@ machine type
	ldr	r2, [r9, #P_ATAGS]	@ ATAG list
	ldr	pc, [r9, #P_ENTRY]	@ kernel entry (start of the zImage)

/*
 * paint: r0 = stage, r1 = colour. Fills MARK_HEIGHT rows starting at row
 * stage * MARK_PITCH in both halves of every framebuffer.
 * Clobbers r2-r8, r10-r12; preserves r9 and returns through lr.
 */
paint:
	ldr	r2, [r9, #P_FBCOUNT]
	cmp	r2, #0
	moveq	pc, lr
	ldr	r12, [r9, #P_STRIDE]
	mov	r10, #MARK_PITCH
	mul	r3, r0, r10
	mul	r3, r3, r12		@ byte offset of this stripe
	add	r8, r9, #P_FB
4:	ldr	r4, [r8], #4
	add	r4, r4, r3
	mov	r5, #2			@ two buffer halves
5:	mov	r7, r4
	mov	r6, #MARK_HEIGHT
6:	mov	r11, r12
7:	str	r1, [r7], #4
	subs	r11, r11, #4
	bne	7b
	subs	r6, r6, #1
	bne	6b
	ldr	r10, [r9, #P_HALF]
	add	r4, r4, r10
	subs	r5, r5, #1
	bne	5b
	subs	r2, r2, #1
	bne	4b
	mov	pc, lr

	.align	2
	.globl	kboot_stub_params
kboot_stub_params:
	.word	0			@ list
	.word	0			@ count
	.word	0			@ machine type
	.word	0			@ ATAG list
	.word	0			@ entry
	.word	0			@ framebuffer count
	.word	0			@ framebuffer stride
	.word	0			@ byte offset of the second half
	.word	0, 0, 0, 0, 0		@ framebuffer physical addresses
	.globl	kboot_stub_end
kboot_stub_end:

	.section .note.GNU-stack,"",%progbits
