# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Yoni Gozman
obj-m := kboot.o
kboot-y := kboot_main.o kboot_stub.o
# Debian's cross gcc defaults to PIE; the 3.4 module loader cannot resolve GOT references.
ccflags-y := -fno-pie -fno-pic
asflags-y := -fno-pie -fno-pic
