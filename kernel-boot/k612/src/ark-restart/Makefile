# SPDX-License-Identifier: GPL-2.0
# Copyright (C) 2026 Yoni Gozman
# Out-of-tree build against a configured 6.12 tree (the build container's
# /src/linux-$VERSION with O=/src/out-spike), as inner.sh builds the other
# modules:   make -C $S O=$O M=<this directory> W=1 modules
# or here:   make KDIR=$S KOUT=$O
KDIR ?= /src/linux-6.12.118
KOUT ?= /src/out-spike
all modules:
	$(MAKE) -C $(KDIR) O=$(KOUT) M=$(CURDIR) W=1 modules
clean:
	$(MAKE) -C $(KDIR) O=$(KOUT) M=$(CURDIR) clean
.PHONY: all modules clean
