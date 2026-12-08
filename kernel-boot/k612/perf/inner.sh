#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Runs inside the build container for perf/build.sh: /orig the spike's source
# volume (read-only), /src our scratch volume, /k612 kernel-boot/k612
# (read-only), /spike kernel-boot/build/k612 (read-only), /out
# kernel-boot/build/k612/perf. $BASE is the spike image hash.
set -eu
die() { echo "perf/inner.sh: $*" >&2; exit 1; }
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
# As inner.sh: no build time, user or container host name in the image.
export KBUILD_BUILD_TIMESTAMP="2026-11-19 00:00:00 UTC" KBUILD_BUILD_USER=p2000 KBUILD_BUILD_HOST=k612-spike KBUILD_BUILD_VERSION=1
S=/src/linux-6.12.118 O=/src/out-spike
D=arch/arm/boot/dts/arkmicro
got=$(cat /orig/out-spike/arch/arm/boot/zImage "/orig/out-spike/$D/ark1668-p2000-spike.dtb" | sha256sum | cut -c1-64)
[ "$got" = "$BASE" ] || die "the spike source volume holds image $got, not $BASE"
if [ "$(cat /src/.copied 2>/dev/null)" != "$BASE" ]; then
  echo "copying the spike tree ($BASE) into the scratch volume"
  rm -rf "$S" "$O" /src/perf-out /src/.copied
  cp -a /orig/linux-6.12.118 /orig/out-spike /src/
  echo "$BASE" > /src/.copied
fi
# The variant's configuration: the spike's exact .config, plus perf events,
# the ARM PMU driver (it probes only from an "arm,cortex-a5-pmu" device tree
# node, which the spike DT does not have) and data symbols in kallsyms.
cp /orig/out-spike/.config "$O/.config"
cp /orig/out-spike/.config /out/config-spike
C="$S/scripts/config --file $O/.config"
$C --enable PERF_EVENTS --enable ARM_PMU --enable KALLSYMS_ALL
# UPROBE_EVENTS defaults to y with PERF_EVENTS and would select the whole
# tracing core (ring buffer, event tracing, tracepoints: +455 KiB of zImage
# measured on 2026-11-24). The static perf has no libtraceevent and could not
# use tracepoints anyway; software events need none of it.
$C --disable UPROBE_EVENTS
make -s -C "$S" O="$O" olddefconfig
for s in PERF_EVENTS ARM_PMU HW_PERF_EVENTS ARM_V7_PMU KALLSYMS KALLSYMS_ALL; do
  grep -q "^CONFIG_$s=y" "$O/.config" || die "CONFIG_$s did not take"
done
diff /out/config-spike "$O/.config" > /out/config.diff || true
# The opt-in device tree with an interrupt-less PMU node (perf/*.dts), in
# this copy of the tree only.
cp /k612/perf/ark1668-p2000-spike-perf-pmu.dts "$S/$D/"
grep -q 'ark1668-p2000-spike-perf-pmu.dtb' "$S/$D/Makefile" ||
  echo 'dtb-$(CONFIG_ARCH_ARKMICRO) += ark1668-p2000-spike-perf-pmu.dtb' >> "$S/$D/Makefile"
# The spike's initramfs list links the SPIKE's modules (its second pass); this
# build starts from the base list and embeds its own modules below.
[ -f "$O/initramfs-base.list" ] || die "the spike tree has no initramfs-base.list (rebuild the spike)"
cp "$O/initramfs-base.list" "$O/initramfs.list"
# A changed list makes kbuild run gen_init_cpio again, which reads the firmware
# and regulatory files from the paths the spike's container had (/out/dl,
# /tmp/regdb). Give them the same files here (cp -p / tar keep the mtimes the
# cpio records). Before the module groups were embedded, the list never
# changed and the spike's cpio was reused as it was.
mkdir -p /out/dl /tmp/regdb
cp -p /spike/dl/rtw8821c_fw-20261019.bin /spike/dl/rtl8761b_fw-20261019.bin /spike/dl/rtl8761b_config-20261019.bin /out/dl/
tar -C /tmp/regdb --strip-components=1 -xJf /spike/dl/wireless-regdb-2026.09.03.tar.xz
for f in $(sed -n 's/^file [^ ]* \([^ ]*\) .*/\1/p' "$O/initramfs-base.list"); do
  [ -f "$f" ] || die "initramfs source $f missing"
done
filt() { grep -v 'warning: \|^ *|\|^ *\^\|In function\|note:' | tail -20 || true; }
# The same W=1 gates as inner.sh (verify.sh requires the logs to be empty).
make -s -C "$S" O="$O" -j"$(nproc)" W=1 sound/soc/arkmicro/ drivers/dma/dw/core.o drivers/dma/dw/dw.o \
  drivers/dma/dw/of.o drivers/dma/dw/platform.o > /out/w1-audio.log 2>&1 || { cat /out/w1-audio.log >&2; exit 1; }
make -s -C "$S" O="$O" -j"$(nproc)" W=1 drivers/tty/serial/imx.o > /out/w1-imx.log 2>&1 || { cat /out/w1-imx.log >&2; exit 1; }
make -s -C "$S" O="$O" -j"$(nproc)" W=1 drivers/net/wireless/realtek/rtw88/usb.o > /out/w1-rtw88-usb.log 2>&1 || { cat /out/w1-rtw88-usb.log >&2; exit 1; }
make -s -C "$S" O="$O" -j"$(nproc)" zImage arkmicro/ark1668-p2000-spike.dtb arkmicro/ark1668-p2000-spike-i2cgpio2.dtb arkmicro/ark1668-p2000-spike-perf-pmu.dtb modules 2>&1 | filt
# Out-of-tree modules (sources already in the copied build tree), rebuilt
# against this kernel: the test module, the decoder pair, the latency probe.
for m in hello p2000mod p2000lat; do
  make -s -C "$S" O="$O" M="$O/$m" clean
done
make -s -C "$S" O="$O" M="$O/hello" modules 2>&1 | filt
make -s -C "$S" O="$O" M="$O/p2000mod" W=1 modules
make -s -C "$S" O="$O" M="$O/p2000lat" W=1 modules
cp "$O/hello/p2000_hello.ko" /out/p2000_hello.ko
# Module groups: the spike's groups and load orders, each module taken from
# THIS build (in-tree ones located through modules.order, so that no stale
# .ko from an older configuration can be picked up).
rm -rf /out/modules && mkdir -p /out/modules
cp "$O/p2000mod/hx170dec.ko" "$O/p2000mod/memalloc.ko" /out/modules/
sed 's/\.o$/.ko/' "$O/modules.order" > /tmp/order
for g in /spike/modules/*/; do
  g=$(basename "$g"); mkdir -p "/out/modules/$g"; : > "/out/modules/$g/load-order.txt"
  for m in $(cat "/spike/modules/$g/load-order.txt"); do
    if [ "$m" = p2000_latency.ko ]; then p="$O/p2000lat/$m"; else
      n=$(grep -c "/$m\$\|^$m\$" /tmp/order || true)
      [ "$n" = 1 ] || die "module $m: $n matches in modules.order"
      p="$O/$(grep "/$m\$\|^$m\$" /tmp/order)"
    fi
    [ -f "$p" ] || die "module $m not built ($p)"
    cp "$p" "/out/modules/$g/"; echo "$m" >> "/out/modules/$g/load-order.txt"
  done
done
# Second pass, as in inner.sh: this variant's own module groups into its
# initramfs, then relink (verify.sh compares the embedded copies with modules/).
{ cat "$O/initramfs-base.list"; sh /k612/initramfs/modlist.sh /out/modules "$O/p2000-initramfs/modsums"; } > "$O/initramfs.list"
make -s -C "$S" O="$O" -j"$(nproc)" zImage > /tmp/pass2.log 2>&1 || { tail -n 30 /tmp/pass2.log >&2; die "second pass (modules into the initramfs) failed"; }
# Kernel-independent userspace tools: copies of the spike's (verify.sh checks them).
rm -rf /out/tools && cp -a /spike/tools /out/tools
# Images: the same appended-DTB layout as the spike.
cat "$O/arch/arm/boot/zImage" "$O/$D/ark1668-p2000-spike.dtb" > /out/zImage-spike-perf
cat "$O/arch/arm/boot/zImage" "$O/$D/ark1668-p2000-spike-i2cgpio2.dtb" > /out/zImage-spike-perf-i2cgpio2
cat "$O/arch/arm/boot/zImage" "$O/$D/ark1668-p2000-spike-perf-pmu.dtb" > /out/zImage-spike-perf-pmu
cp "$O/.config" /out/config
cp "$O/$D/ark1668-p2000-spike.dtb" "$O/$D/ark1668-p2000-spike-i2cgpio2.dtb" "$O/$D/ark1668-p2000-spike-perf-pmu.dtb" /out/
cp "$O/System.map" "$O/vmlinux" /out/
dtc -q -I dtb -O dts /out/ark1668-p2000-spike.dtb > /out/ark1668-p2000-spike.decompiled.dts
dtc -q -I dtb -O dts /out/ark1668-p2000-spike-i2cgpio2.dtb > /out/ark1668-p2000-spike-i2cgpio2.decompiled.dts
dtc -q -I dtb -O dts /out/ark1668-p2000-spike-perf-pmu.dtb > /out/ark1668-p2000-spike-perf-pmu.decompiled.dts
# Unstripped in-tree modules for the host-side report (perf resolves module
# samples from these; the unit loads the same files).
rm -rf /out/symbols && mkdir -p /out/symbols/lib/modules/6.12.118/kernel
while read -r m; do mkdir -p "/out/symbols/lib/modules/6.12.118/kernel/${m%/*}"; cp "$O/$m" "/out/symbols/lib/modules/6.12.118/kernel/$m"; done < /tmp/order
mkdir -p /out/symbols/lib/modules/6.12.118/extra
cp "$O/p2000mod/"*.ko "$O/p2000lat/"*.ko /out/symbols/lib/modules/6.12.118/extra/

# perf from the same tree: static armhf, record/stat/list/top only matter on
# the unit; reports are made on the host (perf/report.sh). Every optional
# library off; zlib off too (no compressed perf.data, no compressed modules).
rm -rf /src/perf-out && mkdir -p /src/perf-out
make -s -C "$S/tools/perf" O=/src/perf-out ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- \
  LDFLAGS=-static EXTRA_CFLAGS=-Os WERROR=0 \
  NO_LIBELF=1 NO_LIBTRACEEVENT=1 NO_LIBPYTHON=1 NO_LIBPERL=1 NO_SLANG=1 NO_GTK2=1 \
  NO_LIBUNWIND=1 NO_LIBDW_DWARF_UNWIND=1 NO_DWARF=1 NO_LIBBPF=1 NO_BPF_SKEL=1 NO_JVMTI=1 \
  NO_LIBCRYPTO=1 NO_LIBNUMA=1 NO_LIBCAP=1 NO_ZLIB=1 NO_LZMA=1 NO_LIBZSTD=1 NO_BACKTRACE=1 \
  NO_DEMANGLE=1 NO_LIBBABELTRACE=1 NO_AUXTRACE=1 NO_LIBLLVM=1 NO_CAPSTONE=1 NO_SDT=1 \
  NO_LIBAUDIT=1 NO_LIBDEBUGINFOD=1 NO_LIBPFM4=1 NO_AIO=1 NO_JEVENTS=1 NO_SHELLCHECK=1 \
  perf > /out/perf-build.log 2>&1 || { tail -40 /out/perf-build.log >&2; exit 1; }
cp /src/perf-out/perf /out/perf.unstripped
arm-linux-gnueabihf-strip -o /out/perf /out/perf.unstripped
# What the binary was built with (perf version --build-options under qemu-user).
/out/perf version --build-options > /out/perf-build-options.txt 2>&1 || echo "(could not run the armhf perf here)" > /out/perf-build-options.txt
P2000_VARIANT=perf P2000_SPIKE_OUT=/spike sh /k612/verify.sh /out "$O" > /out/verify.txt 2>&1 || true
cat /out/verify.txt
