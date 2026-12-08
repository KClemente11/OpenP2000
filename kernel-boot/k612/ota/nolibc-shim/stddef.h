/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Copyright (C) 2026 Yoni Gozman */
/*
 * stddef.h for the nolibc build of p2000-ota (-I before the compiler's own
 * headers): nolibc.h, included first on the command line, already defines
 * size_t, ptrdiff_t, NULL and offsetof; the compiler's stddef.h would
 * redefine ptrdiff_t with another type. Monocypher includes <stddef.h>.
 */
#ifndef P2000_OTA_NOLIBC_STDDEF_H
#define P2000_OTA_NOLIBC_STDDEF_H
#endif
