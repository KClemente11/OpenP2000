// SPDX-License-Identifier: GPL-2.0
/*
 * ArkMicro ARK1668 machine description (P2000 spike, Linux 6.12).
 * After ArkMicro's 4.19 arch/arm/mach-arkmicro/ark1668.c: the device tree
 * describes everything; the L2 auxiliary control value the boot loader set
 * is kept as is.
 *
 * Original notice (github.com/yogihybo/linux-arkmicro, commit fee2b89efd2a,
 * arch/arm/mach-arkmicro/ark1668.c):
 *
 *    Setup code for arkmicro soc
 *
 *   Licensed under GPLv2 or later.
 *
 * Ported to Linux 6.12 for OpenP2000 by Yoni Gozman, 2026.
 */
#include <asm/mach/arch.h>

static const char * const ark1668_dt_compat[] __initconst = {
	"arkmicro,ark1668",
	NULL,
};

DT_MACHINE_START(ARK1668_DT, "ArkMicro ARK1668")
	.dt_compat	= ark1668_dt_compat,
	.l2c_aux_mask	= ~0UL,
MACHINE_END
