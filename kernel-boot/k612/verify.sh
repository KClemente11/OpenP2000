#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Checks for the 6.12 spike image. Prints VERIFIED last only if every check passes.
# $1 = output directory, $2 = kernel build directory.
# P2000_VARIANT=perf checks the profiling variant (k612/perf/build.sh) instead:
# every gate below, on images named zImage-spike-perf*, plus the perf section.
OUT=$1 O=$2
fail=0
bad() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }
cfg="$OUT/config" map="$OUT/System.map"
VARIANT=${P2000_VARIANT:-}
case "$VARIANT" in
  "") IMG=zImage-spike ;;
  perf) IMG=zImage-spike-perf ;;
  *) echo "FAIL: unknown P2000_VARIANT '$VARIANT'"; echo "NOT VERIFIED"; exit 1 ;;
esac
grep -q '^CONFIG_LOCALVERSION=""' "$cfg" && grep -q "Linux/arm 6.12" "$cfg" && ok "Linux 6.12 config" || bad "not a 6.12 config"
for s in ARCH_MULTI_V7 ARCH_ARKMICRO ARKMICRO_TIMER ARM_VIC CACHE_L2X0 ARM_APPENDED_DTB ARM_ATAG_DTB_COMPAT \
         ARM_ATAG_DTB_COMPAT_CMDLINE_FROM_BOOTLOADER BLK_DEV_INITRD DEVTMPFS FB_SIMPLE FRAMEBUFFER_CONSOLE \
         VT_CONSOLE AEABI KERNEL_XZ GPIO_ARKMICRO USB_MUSB_HDRC USB_MUSB_HOST USB_MUSB_ARKMICRO USB_INVENTRA_DMA \
         NOP_USB_XCEIV USB_STORAGE BLK_DEV_SD VFAT_FS NLS_CODEPAGE_437 NET INET UNIX PACKET \
         CFG80211 MAC80211 RTW88_8821CU UNIX98_PTYS CFG80211_REQUIRE_SIGNED_REGDB CFG80211_USE_KERNEL_REGDB_KEYS \
         MODULES MODULE_UNLOAD CONFIGFS_FS NETCONSOLE NETCONSOLE_DYNAMIC CMA DMA_CMA FB_ARK1668LCD FONT_8x8 HZ_PERIODIC HIGH_RES_TIMERS COMPAT_32BIT_TIME SERIAL_AMBA_PL011 BLK_DEV_LOOP SQUASHFS SQUASHFS_XZ SQUASHFS_ZLIB SQUASHFS_LZ4 SQUASHFS_ZSTD OVERLAY_FS ARM_THUMB KUSER_HELPERS TUN USB_MON; do
  grep -q "^CONFIG_$s=y" "$cfg" && ok "CONFIG_$s=y" || bad "CONFIG_$s not built in"
done
for s in SMP WATCHDOG MTD MMC THUMB2_KERNEL USB_GADGET MODVERSIONS MODULE_SIG PWM BACKLIGHT_CLASS_DEVICE PINCTRL MUSB_PIO_ONLY NO_HZ_COMMON SERIAL_AMBA_PL011_CONSOLE; do
  grep -q "^CONFIG_$s=" "$cfg" && bad "CONFIG_$s is set" || ok "CONFIG_$s off"
done
for sym in ark_timer_init vic_of_init l2x0_of_init simplefb_probe ark_gpio_probe musb_ark_probe ark_musb_set_mode musbhs_dma_controller_create rtw_8821cu_driver ark1668_lcdfb_probe ark1668_lcdfb_ioctl aperture_remove_conflicting_devices; do
  grep -q " $sym$" "$map" && ok "$sym present" || bad "$sym missing"
done
python3 - "$OUT" "$IMG" <<'PY' || fail=1
import os, re, struct, sys
out, img = sys.argv[1], sys.argv[2]
d = open(os.path.join(out, img), "rb").read()
magic, start, end = struct.unpack_from("<III", d, 0x24)
ok = True
def say(c, m):
    global ok
    print(("ok: " if c else "FAIL: ") + m); ok = ok and c
say(magic == 0x016f2818, "zImage magic %#x" % magic)
say(d[end - start:end - start + 4] == b"\xd0\x0d\xfe\xed", "DTB appended at %#x" % (end - start))
say(len(d) <= 7 * 1024 * 1024 - 4096, "size %d bytes fits kboot's 7 MiB limit" % len(d))
t = open(os.path.join(out, "ark1668-p2000-spike.decompiled.dts")).read()
# dtc prints a multi-string property as one quoted string with literal \0
# separators ("a\0b"), so split every quoted string on those.
found = set(s for v in re.findall(r"compatible = ([^;]+);", t) for q in re.findall(r'"([^"]*)"', v) for s in q.split("\\0"))
allowed = {"arkmicro,ark1668-p2000-spike", "arkmicro,ark1668", "arm,cortex-a5", "fixed-clock",
           "arm,pl310-cache", "arm,pl192-vic", "arkmicro,ark-timer", "simple-framebuffer",
           "arkmicro,ark-gpio", "usb-nop-xceiv", "arkmicro,ark-musb", "shared-dma-pool", "on2,ark-vdec", "arkmicro,ark1668-lcdc", "arm,sbsa-uart", "arkmicro,ark1668-vdec",
           "arkmicro,ark1668-uart", "fsl,imx21-uart", "realtek,rtl8761btv-bt", "realtek,rtl8723bs-bt", "snps,designware-i2c",
           "arkmicro,ark1668-dma", "arkmicro,ark1668-i2s", "arkmicro,ark1668-sddac", "arkmicro,ark1668-sdadc",
           "simple-audio-card", "i2c-gpio"}
say(found <= allowed, "device tree describes only CPU, L2, VICs, timer, clock, framebuffers, GPIO, USB, CMA pool, decoder, LCD controller, MCU UART, Bluetooth UART and chip, MFi I2C, audio (DMA, I2S, DAC, ADC stub, card) and the disabled BD37033 bus" + (" (unexpected: %s)" % ", ".join(sorted(found - allowed)) if found - allowed else ""))
# Audio nodes (research/audio-port.md).
def node(name, text=t):
    m = re.findall(r"\t%s \{(.*?)\n\t\};" % re.escape(name), text, re.S)
    return m[0] if len(m) == 1 else None
dma = node("dma-controller@e0000000")
say(dma is not None and 'compatible = "arkmicro,ark1668-dma";' in dma and "reg = <0xe0000000 0x1000>;" in dma
    and "interrupts = <0x00>;" in dma and "dma-channels = <0x08>;" in dma and "dma-masters = <0x02>;" in dma
    and "#dma-cells = <0x03>;" in dma and "block_size = <0xfff>;" in dma and "data-width = <0x04 0x04>;" in dma,
    "DMA controller node: 0xE0000000, VIC low 0, 8 channels, 2 masters, 3 cells, block size 4095")
dac = node("i2s@e4000000")
adc = node("i2s@e8200000")
say(dac is not None and "reg = <0xe4000000 0x1000 0xe4900000 0x1000>;" in dac and "nco-reg = <0xe4900174>;" in dac
    and re.search(r"dmas = <0x[0-9a-f]+ 0x01 0x00 0x01>;", dac) and 'dma-names = "tx";' in dac and "external-i2s" not in dac,
    "I2S DAC block: 0xE4000000 + sys page, NCO 0x174, TX on request 1 (memory master 0, peripheral master 1)")
say(adc is not None and "reg = <0xe8200000 0x1000 0xe4900000 0x1000>;" in adc and "nco-reg = <0xe4900178>;" in adc
    and re.search(r"dmas = <0x[0-9a-f]+ 0x17 0x01 0x00>;", adc) and 'dma-names = "rx";' in adc and "external-i2s;" in adc,
    "I2S capture block: 0xE8200000 + sys page, NCO 0x178, RX on request 23 (memory master 1, peripheral master 0)")
snd = node("sound")
say(snd is not None and 'simple-audio-card,name = "ARK-SDDAC";' in snd and snd.find("dai-link@0") < snd.find("dai-link@1") != -1,
    "simple-audio-card ARK-SDDAC, playback link first (hw:0,0) and capture second (hw:0,1)")
clk = node("clock-240m")
say(clk is not None and "clock-frequency = <0xe4e1c00>;" in clk, "I2S clock fixed at 240 MHz")
g2 = node("i2c-gpio-2")
say(g2 is not None and 'status = "disabled";' in g2 and re.search(r"sda-gpios = <0x[0-9a-f]+ 0x09 0x06>;", g2)
    and re.search(r"scl-gpios = <0x[0-9a-f]+ 0x19 0x00>;", g2),
    "BD37033 bit-banged bus (SDA gpio0 9 open drain, SCL gpio3 25) present and DISABLED in the default device tree")
tv = open(os.path.join(out, "ark1668-p2000-spike-i2cgpio2.decompiled.dts")).read()
g2v = node("i2c-gpio-2", tv)
say(g2v is not None and 'status = "okay";' in g2v and tv.replace('status = "okay";', 'status = "disabled";', 1) == t,
    "opt-in device tree differs from the default only in the BD37033 bus being enabled")
dv = open(os.path.join(out, img + "-i2cgpio2"), "rb").read()
say(dv[:end - start] == d[:end - start] and dv[end - start:end - start + 4] == b"\xd0\x0d\xfe\xed",
    img + "-i2cgpio2 is the same zImage with the opt-in device tree appended")
usb = re.findall(r"usb@e0[14]00000 \{(.*?)\n\t\};", t, re.S)
say(len(usb) == 2 and all('dr_mode = "host"' in u and "pinctrl" not in u for u in usb), "both MUSB controllers host-only, no pinctrl state")
say("clock-frequency = <0x4d3f640>" in t, "timer clock fixed at 81 MHz")
usb0 = re.findall(r"usb@e0100000 \{(.*?)\n\t\};", t, re.S)
usb1 = re.findall(r"usb@e0400000 \{(.*?)\n\t\};", t, re.S)
say(len(usb0) == 1 and len(usb1) == 1 and "arkmicro,vendor-transfers;" in usb0[0] and "arkmicro,vendor-transfers" not in usb1[0],
    "vendor MUSB transfer behaviour on the external port only (usb0), mainline on the Wi-Fi controller")
cma = re.findall(r"linux,cma \{(.*?)\};", t, re.S)
say(len(cma) == 1 and "reg = <0x4000000 0x4000000>;" in cma[0] and "reusable;" in cma[0] and "linux,cma-default;" in cma[0],
    "CMA pool fixed at 0x04000000, 64 MiB, reusable (the 4.19 image's)")
vdec = re.findall(r"vdec@e0900000 \{(.*?)\};", t, re.S)
say(len(vdec) == 1 and "reg = <0xe0900000 0x1000 0xe4900000 0x1000>;" in vdec[0] and re.search(r'reg-names = "vdec(\\0|", ")sys";', vdec[0]) and "interrupts = <0x18>;" in vdec[0],
    "decoder node at 0xe0900000, VIC low IRQ 24, sys registers named")
lcd = re.findall(r"lcd@e0500000 \{(.*?)\n\t\};", t, re.S)
want = ["reg = <0xe0500000 0x1000 0xb400000 0xa00000>;", "interrupts = <0x09>;", 'clock-names = "lcdc_clk";',
        'lcd-wiring-mode = "RGB";', "bits-per-pixel = <0x20>;", "clock-frequency = <0x269fb20>;",
        "hactive = <0x500>;", "vactive = <0x1e0>;", "hfront-porch = <0x3c>;", "hback-porch = <0x0a>;",
        "hsync-len = <0x10>;", "vfront-porch = <0x05>;", "vback-porch = <0x04>;", "vsync-len = <0x05>;",
        "hsync-active = <0x01>;", "vsync-active = <0x00>;", "de-active = <0x00>;", "pixelclk-active = <0x00>;"]
miss = [w for w in want if not lcd or w not in lcd[0]]
say(len(lcd) == 1 and not miss and lcd[0].count("-vp = <0x40807b>;") == 5,
    "LCD node matches the 4.19 image's (registers, IRQ 9, 1280x480 timings, colour adjust)" + (" (missing: %s)" % miss if miss else ""))
say(len(lcd) == 1 and not re.search(r"backlight|power-control|pinctrl|lcd-priority|pwms", lcd[0]),
    "LCD node has no backlight, panel power, pinctrl or layer priority")
ser = re.findall(r"serial@e8000000 \{(.*?)\};", t, re.S)
say(len(ser) == 1 and "p2000,rx-only;" in ser[0] and "current-speed = <0x1c200>;" in ser[0] and "interrupts = <0x0c>;" in ser[0],
    "MCU UART node: fixed 115200, receive-only")
say(len(re.findall(r'"arm,sbsa-uart"', t)) == 1, "exactly one UART described (the MCU link)")
# Bluetooth UART receive DMA channel (patch 0012, research/bt-uart-rx-loss.md
# section 6): stock hsuart1's RX slave, request 16, memory master 1,
# peripheral master 0; no TX channel.
hs = node("serial@e4800000")
dph = re.search(r"phandle = <(0x[0-9a-f]+)>;", dma or "")
say(hs is not None and dph is not None and ("dmas = <%s 0x10 0x01 0x00>;" % dph.group(1)) in hs
    and 'dma-names = "rx";' in hs and hs.count("dmas =") == 1,
    "Bluetooth UART node: RX DMA only, on the DMA controller, request 16 (memory master 1, peripheral master 0)")
sys.exit(0 if ok else 1)
PY
for f in /lib/firmware/rtl_bt/rtl8761b_fw.bin /lib/firmware/rtl_bt/rtl8761b_config.bin /lib/firmware/rtw88/rtw8821c_fw.bin /lib/firmware/regulatory.db /lib/firmware/regulatory.db.p7s /bin/hostapd /etc/passwd; do
  grep -q "^file $f " "$O/initramfs.list" && ok "initramfs has $f" || bad "initramfs lacks $f"
done
file "$O/p2000-initramfs/hostapd" | grep -q "ARM.*statically linked" && ok "hostapd static ARM" || bad "hostapd is not a static ARM binary"
vm=$(modinfo -F vermagic "$OUT/p2000_hello.ko" 2>/dev/null | sed 's/ *$//')
[ "$vm" = "6.12.118 mod_unload ARMv7 p2v8" ] && ok "test module builds against this kernel (vermagic '$vm')" || bad "test module vermagic '$vm'"
for m in hx170dec memalloc; do
  ko="$OUT/modules/$m.ko"
  vm=$(modinfo -F vermagic "$ko" 2>/dev/null | sed 's/ *$//')
  [ "$vm" = "6.12.118 mod_unload ARMv7 p2v8" ] && ok "$m.ko vermagic matches" || bad "$m.ko vermagic '$vm'"
done
modinfo -F alias "$OUT/modules/hx170dec.ko" 2>/dev/null | grep -q "Con2,ark-vdec" && ok "hx170dec.ko binds on2,ark-vdec" || bad "hx170dec.ko has no on2,ark-vdec alias"
modinfo -F parm "$OUT/modules/hx170dec.ko" 2>/dev/null | grep -q "^enable_clock:" && ok "hx170dec.ko has enable_clock (off unless given)" || bad "hx170dec.ko lacks enable_clock"
grep -q " vdec_probe$\| memalloc_init$" "$map" && bad "decoder driver built into the kernel" || ok "decoder and allocator are not built in (modules only)"
grep -q "^CONFIG_VIDEO_HANTRO=m" "$cfg" && grep -q "^CONFIG_VIDEO_HANTRO_ARKMICRO=y" "$cfg" && ok "mainline hantro is a module with the ARK1668 variant" || bad "hantro is not a module with the ARK1668 variant"
# I2C must be built in: with =m the built-in media core would drop to a module.
grep -q "^CONFIG_I2C=y" "$cfg" && ok "CONFIG_I2C=y" || bad "CONFIG_I2C is not built in"
for s in SERIAL_DEV_BUS SERIAL_DEV_CTRL_TTYPORT; do
  grep -q "^CONFIG_$s=y" "$cfg" && ok "CONFIG_$s=y" || bad "CONFIG_$s not built in"
done
for s in SERIAL_IMX BT BT_HCIUART I2C_DESIGNWARE_PLATFORM; do
  grep -q "^CONFIG_$s=m" "$cfg" && ! grep -q "^CONFIG_$s=y" "$cfg" && ok "CONFIG_$s=m" || bad "CONFIG_$s is not a module"
done
n=$(wc -l < "$OUT/modules/media/load-order.txt" 2>/dev/null || echo 0)
for m in $(cat "$OUT/modules/media/load-order.txt" 2>/dev/null); do
  vm=$(modinfo -F vermagic "$OUT/modules/media/$m" 2>/dev/null | sed 's/ *$//')
  [ "$vm" = "6.12.118 mod_unload ARMv7 p2v8" ] || bad "media/$m vermagic '$vm'"
done
[ "$n" = 10 ] && ok "10 media modules built, vermagic checked" || bad "expected 10 media modules, found $n"
# The Bluetooth and I2C module groups: expected counts, vermagic of each.
for g in "bt 13" "i2c 3"; do
  set -- $g
  n=$(wc -l < "$OUT/modules/$1/load-order.txt" 2>/dev/null || echo 0)
  for m in $(cat "$OUT/modules/$1/load-order.txt" 2>/dev/null); do
    vm=$(modinfo -F vermagic "$OUT/modules/$1/$m" 2>/dev/null | sed 's/ *$//')
    [ "$vm" = "6.12.118 mod_unload ARMv7 p2v8" ] || bad "$1/$m vermagic '$vm'"
  done
  [ "$n" = "$2" ] && ok "$2 $1 modules built, vermagic checked" || bad "expected $2 $1 modules, found $n"
done
modinfo -F alias "$OUT/modules/media/hantro-vpu.ko" 2>/dev/null | grep -q "Carkmicro,ark1668-vdec" && ok "hantro-vpu.ko binds arkmicro,ark1668-vdec" || bad "hantro-vpu.ko has no ARK1668 alias"
grep -q "no memory for a new buffer" "$O/../linux-6.12.118/drivers/net/wireless/realtek/rtw88/usb.c" && ok "rtw88 keeps its receive URB on allocation failure (patch 0008)" || bad "rtw88 lacks patch 0008"
# rtw88 USB receive (patch 0013, research/rtw88-rx-truesize.md): frames copied
# into skbs of their own size, receive buffers pooled and reused, no clones of
# the 32 KiB buffer handed up; 0008's rule (never lose an URB) kept.
R="$O/../linux-6.12.118/drivers/net/wireless/realtek/rtw88"
! grep -q "skb_clone" "$R/usb.c" && grep -q "skb = alloc_skb(skb_len, GFP_ATOMIC);" "$R/usb.c" && grep -q "skb_put_data(skb, rx_desc, skb_len);" "$R/usb.c" &&
  grep -q "skb_len > rx_end - rx_desc" "$R/usb.c" && grep -q "rtw_usb_rx_put_buf(rtwusb, rx_skb);" "$R/usb.c" &&
  grep -q "skb_queue_purge(&rtwusb->rx_free_queue);" "$R/usb.c" && grep -q "^#define RTW_USB_RX_SKB_NUM		8$" "$R/usb.h" &&
  grep -q 'rtwusb->rxwq = alloc_workqueue("rtw88_usb: rx wq", WQ_BH, 0);' "$R/usb.c" &&
  ok "rtw88 copies received frames into right-sized skbs and reuses a pool of 8 receive buffers, receive work in softirq (WQ_BH) (patch 0013)" || bad "rtw88 lacks patch 0013"
grep -q "next = skb;" "$R/usb.c" && [ "$(grep -c 'rtw_usb_rx_submit_skb(rtwusb, rxcb, next);' "$R/usb.c")" = 1 ] &&
  ok "rtw88 resubmits the URB with its own buffer when no other is available (0008 kept by 0013)" || bad "rtw88 0008 rule lost"
for m in "rx: no memory for a new buffer, frame dropped (%u so far)" "rx: no memory for a frame of %u bytes, dropped (%u so far)" \
         "rx: bad frame length %u, rest of buffer dropped (%u so far)"; do
  grep -aqF "$m" "$O/vmlinux" && ok "kernel has the counted rtw88 drop message: $m" || bad "kernel lacks rtw88 message: $m"
done
[ -s "$OUT/w1-rtw88-usb.log" ] && grep -q "warning:\|error:" "$OUT/w1-rtw88-usb.log" && bad "W=1 build of rtw88 usb.c warned (w1-rtw88-usb.log)" || ok "W=1 build of rtw88 usb.c (patches 0008, 0013): no warnings"
# Boot settings in the initramfs init (research/rtw88-rx-truesize.md,
# research/livi-key-bridge.md).
INIT="$(dirname "$0")/initramfs/init"
sh -n "$INIT" && ok "initramfs init parses" || bad "initramfs init has a syntax error"
# Squashfs decompressors (research/squashfs-refault-cpu.md): LZ4 and zstd for
# fast refaults, XZ and ZLIB for existing images; one decompressor (one CPU),
# file data through the intermediate buffer, three cached fragments; no swap.
grep -q "^CONFIG_SQUASHFS_FILE_CACHE=y" "$cfg" && grep -q "^CONFIG_SQUASHFS_DECOMP_SINGLE=y" "$cfg" &&
  grep -q "^CONFIG_SQUASHFS_FRAGMENT_CACHE_SIZE=3$" "$cfg" &&
  ok "squashfs: FILE_CACHE, DECOMP_SINGLE, 3 cached fragments" || bad "squashfs cache/decompressor options differ"
for sym in LZ4_decompress_safe ZSTD_decompressDCtx squashfs_lz4_comp_ops squashfs_zstd_comp_ops squashfs_xz_comp_ops squashfs_zlib_comp_ops; do
  grep -q " $sym$" "$map" && ok "$sym in the kernel" || bad "$sym missing from System.map"
done
for s in SWAP ZRAM ZSWAP; do
  grep -q "^CONFIG_$s=" "$cfg" && bad "CONFIG_$s is set (no swap in this kernel)" || ok "CONFIG_$s off"
done
# The init built into this image is the checked-in one.
if command -v cpio >/dev/null 2>&1 && [ -f "$O/usr/initramfs_data.cpio" ]; then
  (cd "${TMPDIR:-/tmp}" && rm -rf p2000-initcheck && mkdir p2000-initcheck && cd p2000-initcheck &&
    cpio -i --quiet init < "$O/usr/initramfs_data.cpio") && cmp -s "${TMPDIR:-/tmp}/p2000-initcheck/init" "$INIT" &&
    ok "built initramfs /init is initramfs/init" || bad "built initramfs /init differs from initramfs/init"
  rm -rf "${TMPDIR:-/tmp}/p2000-initcheck"
else
  bad "cannot check the built initramfs (cpio or $O/usr/initramfs_data.cpio missing)"
fi
# init goes quiet by default and keeps the diagnostics only with p2000.diag=1
# (initramfs/quiet-test.sh runs init's main loop with every side effect
# stubbed and prints what it does).
QT="$(dirname "$0")/initramfs/quiet-test.sh"
t=$(sh "$QT" "$INIT" stick)
q=$(printf '%s\n' "$t" | sed -n '/^init quiet/,$p' | sed 1d | sort -u)
printf '%s\n' "$t" | grep -qx "COLLECT snap-quiet.txt" && ! printf '%s\n' "$t" | grep -q "COLLECT snap-[0-9]" &&
  printf '%s\n' "$t" | grep -qx "MOUNT -o remount,ro /dev/sda1 /mnt" && [ "$q" = "SLEEP 60" ] &&
  ok "init default: one snapshot, stick remounted read-only, then only sleep 60" || bad "init default is not quiet after start-up: $(printf '%s' "$t" | tail -n 5 | tr '\n' '|')"
t=$(sh "$QT" "$INIT" nostick)
q=$(printf '%s\n' "$t" | sed -n '/^init quiet/,$p' | sed 1d | sort -u)
[ "$(printf '%s\n' "$t" | grep -c '^SLEEP 2$')" -le 60 ] && [ "$q" = "SLEEP 60" ] && ! printf '%s\n' "$t" | grep -q "^COLLECT\|^MOUNT" &&
  ok "init without a stick: quiet after at most 60 rounds" || bad "init without a stick does not go quiet"
t=$(sh "$QT" "$INIT" late)
printf '%s\n' "$t" | sed -n '/^init quiet/,$p' | grep -q "^ROOT_UP$" && printf '%s\n' "$t" | grep -qx "MOUNT -o remount,ro /dev/sda1 /mnt" &&
  [ "$(printf '%s\n' "$t" | tail -n 1)" = "SLEEP 60" ] &&
  ok "init: a stick inserted after going quiet still gets the stick root, then read-only" || bad "init misses a late stick"
t=$(sh "$QT" "$INIT" rofail)
printf '%s\n' "$t" | grep -qx "MOUNT -o remount,async /dev/sda1 /mnt" && [ "$(printf '%s\n' "$t" | tail -n 1)" = "SLEEP 60" ] &&
  ok "init: a refused read-only remount falls back to dropping -o sync" || bad "init has no fallback for a refused read-only remount"
t=$(sh "$QT" "$INIT" diag)
printf '%s\n' "$t" | grep -qx "COLLECT snap-008.txt" && ! printf '%s\n' "$t" | grep -q "remount\|^init quiet\|SLEEP 60" &&
  ok "init with p2000.diag=1: a snapshot every round, stick stays -o sync, never quiet" || bad "p2000.diag=1 does not keep the diagnostics"
grep -q 'p2000.diag=1) diag=1;;' "$INIT" && ok "init reads p2000.diag=1 from the kernel command line" || bad "init lacks the p2000.diag=1 switch"
# The autostart (research/autostart.md): init starts p2000-autostart after
# the stick root unless p2000.autostart=0 or p2000-autostart.off; its order,
# idempotence, failure handling and settings parsing run with stubs here.
AS="$(dirname "$0")/initramfs/p2000-autostart"
sh -n "$AS" && ok "p2000-autostart parses" || bad "p2000-autostart has a syntax error"
t=$(sh "$(dirname "$0")/initramfs/autostart-test.sh" "$(dirname "$0")/initramfs" 2>&1); rc=$?
printf '%s\n' "$t" | grep '^ok: \|^FAIL: '
[ "$rc" = 0 ] && ok "autostart offline checks all pass" || bad "autostart offline checks: $rc failed"
printf '%s\n' "$t" | grep -q "^ok: autostart: fresh unit" || bad "autostart test harness did not run"
t=$(sh "$QT" "$INIT" stick)
printf '%s\n' "$t" | grep -A1 -x ROOT_UP | grep -qx AUTOSTART && ok "init: the autostart follows the stick root" || bad "init does not start the autostart after root_up"
for f in "/bin/p2000-autostart /k612/initramfs/p2000-autostart" "/lib/p2000/carplay-outer.sh /k612/rootfs/outer/carplay-outer.sh" \
         "/lib/p2000/carplay-config.sh /k612/rootfs/outer/carplay-config.sh"; do
  set -- $f
  grep -q "^file $1 $2 " "$O/initramfs.list" && ok "initramfs has $1 (from ${2#/k612/})" || bad "initramfs lacks $1"
done
! grep -q "autostart-test\|modlist.sh" "$O/initramfs.list" && ok "initramfs carries no test harness or build helper" || bad "initramfs list includes a harness"
# Embedded modules: exactly this build's modules/ for bt, i2c, audio, media,
# with their load orders, and the linked image holds that initramfs
# (cpio -> gzip blob -> Image -> xz piggy -> zImage).
python3 - "$O" "$OUT" "$IMG" "$(dirname "$0")" <<'PY2' || fail=1
import hashlib, lzma, os, sys, zlib
O, out, img, k612 = sys.argv[1:5]
good = True
def say(c, m):
    global good
    print(("ok: " if c else "FAIL: ") + m); good = good and c
cpio = open(os.path.join(O, "usr/initramfs_data.cpio"), "rb").read()
files, i = {}, 0
dirs, orphans = set(), []
while i + 110 <= len(cpio):
    h = cpio[i:i + 110]
    if h[:6] != b"070701":
        break
    mode = int(h[14:22], 16); size = int(h[54:62], 16); nsz = int(h[94:102], 16)
    name = cpio[i + 110:i + 110 + nsz - 1].decode()
    j = (i + 110 + nsz + 3) & ~3
    if name == "TRAILER!!!":
        break
    # The kernel unpacks entries in order and never creates a missing parent:
    # an entry before its directory is silently dropped (2026-11-24: /lib/p2000
    # listed before /lib, so the autostart's helper scripts were missing).
    parent = name.rsplit("/", 1)[0] if "/" in name else ""
    if parent and parent not in dirs:
        orphans.append(name)
    if mode & 0o170000 == 0o040000:
        dirs.add(name)
    if mode & 0o170000 == 0o100000:
        files[name] = cpio[j:j + size]
    i = (j + size + 3) & ~3
say(not orphans, "every initramfs entry follows its parent directory%s" % (" (dropped at unpack: %s)" % ", ".join(orphans[:8]) if orphans else ""))
total = 0
for g in ("bt", "i2c", "audio", "media"):
    order = open(os.path.join(out, "modules", g, "load-order.txt"), "rb").read()
    emb = files.get("lib/modules/p2000/%s/load-order.txt" % g)
    names = order.decode().split()
    same = emb == order and all(files.get("lib/modules/p2000/%s/%s" % (g, m)) == open(os.path.join(out, "modules", g, m), "rb").read() for m in names)
    extra = sorted(n for n in files if n.startswith("lib/modules/p2000/%s/" % g) and n.rsplit("/", 1)[1] not in names + ["load-order.txt", "SHA256SUMS"])
    sums = files.get("lib/modules/p2000/%s/SHA256SUMS" % g, b"").decode().split("\n")
    sums_ok = sorted(l for l in sums if l) == sorted("%s  %s" % (hashlib.sha256(files["lib/modules/p2000/%s/%s" % (g, m)]).hexdigest(), m) for m in names) if same else False
    size = sum(len(files.get("lib/modules/p2000/%s/%s" % (g, m), b"")) for m in names)
    total += size
    say(same and not extra and sums_ok, "initramfs module group %s: %d modules, %d bytes, identical to this build's modules/%s (load order, SHA256SUMS)" % (g, len(names), size, g))
say(not any(n.startswith("lib/modules/p2000/latency") or n.endswith("hx170dec.ko") or "audio-bus" in n for n in files),
    "initramfs holds no hand-loaded module (latency probe, hx170dec, audio-bus)")
print("ok: embedded modules %d bytes uncompressed" % total)
for f, src in (("init", "initramfs/init"), ("bin/p2000-autostart", "initramfs/p2000-autostart"),
               ("lib/p2000/carplay-outer.sh", "rootfs/outer/carplay-outer.sh"), ("lib/p2000/carplay-config.sh", "rootfs/outer/carplay-config.sh")):
    say(files.get(f) == open(os.path.join(k612, src), "rb").read(), "built initramfs /%s is %s" % (f, src))
inc = open(os.path.join(O, "usr/initramfs_inc_data"), "rb").read()
d = zlib.decompressobj(31)
say(d.decompress(inc) == cpio, "usr/initramfs_inc_data is the gzip of that cpio (%d bytes compressed)" % len(inc))
image = open(os.path.join(O, "arch/arm/boot/Image"), "rb").read()
say(image.find(inc) >= 0, "arch/arm/boot/Image contains that initramfs")
piggy = open(os.path.join(O, "arch/arm/boot/compressed/piggy_data"), "rb").read()
x = lzma.LZMADecompressor(format=lzma.FORMAT_XZ)
say(x.decompress(piggy) == image, "piggy_data unpacks to that Image")
z = open(os.path.join(out, img), "rb").read()
say(z.find(piggy) >= 0, "%s carries that piggy_data (%d bytes of %d)" % (img, len(piggy), len(z)))
sys.exit(0 if good else 1)
PY2
grep -q "^file /init /k612/initramfs/init " "$O/initramfs.list" && ! grep -q "quiet-test" "$O/initramfs.list" &&
  ok "initramfs carries init, not its test harness" || bad "initramfs list: init missing or the test harness included"
grep -qx "echo openp2000 > /proc/sys/kernel/hostname" "$INIT" && ok "init sets the host name openp2000" || bad "init does not set the host name"
grep -qx "echo 524288 > /proc/sys/net/core/rmem_default 2>/dev/null" "$INIT" && grep -qx "echo 1048576 > /proc/sys/net/core/rmem_max 2>/dev/null" "$INIT" &&
  grep -qx 'echo "4096 262144 2097152" > /proc/sys/net/ipv4/tcp_rmem 2>/dev/null' "$INIT" &&
  ok "init sets rmem_default 512 KiB, rmem_max 1 MiB, tcp_rmem 4096 262144 2097152" || bad "init receive buffer settings differ"
grep -qx "	map=03:RotateLeft,04:RotateRight,01:Up,02:Down,0c:Left,0d:Right,05:Enter,06:Back,09:Next,08:Previous,17:Voice" "$INIT" &&
  grep -qF 'p2000.keymap=*) map=${a#p2000.keymap=};;' "$INIT" && grep -qF '"map=$map"' "$INIT" &&
  ok "MCU listener default map keeps rotation apart (RotateLeft/RotateRight) with Next/Previous/Voice; p2000.keymap= still overrides it" || bad "MCU listener key map differs"
grep -q "^CONFIG_CMA_SIZE_MBYTES=0" "$cfg" && ok "no default global CMA area (decoder pool only)" || bad "default CMA area is not 0"
grep -q "p2000,rx-only" "$O/../linux-6.12.118/drivers/tty/serial/amba-pl011.c" && ok "amba-pl011 carries the receive-only patch" || bad "amba-pl011 lacks the receive-only patch"
grep -q "^file /bin/p2000-mculisten " "$O/initramfs.list" && ok "initramfs has the MCU listener" || bad "initramfs lacks the MCU listener"
grep -q "^CONFIG_RTW88_8821CU=y" "$cfg" && grep -q "^CONFIG_USB_MUSB_ARKMICRO=y" "$cfg" && ok "USB glue and Wi-Fi driver built in, not modules" || bad "boot-critical drivers are not built in"
# Audio (research/audio-port.md): every driver a module, only the dmaengine
# core (bool) built in; what PipeWire needs from the kernel.
for s in DW_DMAC DW_DMAC_CORE SOUND SND SND_TIMER SND_PCM SND_DMAENGINE_PCM SND_SOC SND_SIMPLE_CARD SND_SIMPLE_CARD_UTILS \
         SND_SOC_ARK1668_I2S SND_SOC_ARK1668_DAC SND_SOC_ARK1668_ADC I2C_GPIO I2C_ALGOBIT; do
  grep -q "^CONFIG_$s=m" "$cfg" && ok "CONFIG_$s=m" || bad "CONFIG_$s is not a module"
done
for s in DMADEVICES DMA_ENGINE DMA_OF SND_SOC_GENERIC_DMAENGINE_PCM SND_PROC_FS SND_PCM_TIMER \
         MEMFD_CREATE SHMEM TIMERFD EVENTFD EPOLL SIGNALFD FUTEX POSIX_TIMERS INOTIFY_USER; do
  grep -q "^CONFIG_$s=y" "$cfg" && ok "CONFIG_$s=y" || bad "CONFIG_$s not built in"
done
for s in SND_DUMMY SND_OSSEMUL SND_SEQUENCER; do
  grep -q "^CONFIG_$s=y" "$cfg" && bad "CONFIG_$s is built in" || ok "CONFIG_$s not built in"
done
for sym in dw_probe do_dma_probe ark1668_i2s_drv_probe ark_sddac_probe snd_card_new snd_soc_register_card i2c_gpio_probe asoc_simple_probe simple_probe; do
  grep -q " $sym$" "$map" && bad "$sym is built into the kernel" || ok "$sym not built in (module only)"
done
grep -q " dma_async_device_register$" "$map" && ok "dmaengine core built in (DMA_ENGINE is bool)" || bad "dmaengine core missing"
for g in "audio 13" "audio-bus 2"; do
  set -- $g
  n=$(wc -l < "$OUT/modules/$1/load-order.txt" 2>/dev/null || echo 0)
  seen=" "
  for m in $(cat "$OUT/modules/$1/load-order.txt" 2>/dev/null); do
    vm=$(modinfo -F vermagic "$OUT/modules/$1/$m" 2>/dev/null | sed 's/ *$//')
    [ "$vm" = "6.12.118 mod_unload ARMv7 p2v8" ] || bad "$1/$m vermagic '$vm'"
    # every dependency loaded earlier in this group (or, for audio-bus, by
    # the i2c group, which provides nothing these need)
    for dep in $(modinfo -F depends "$OUT/modules/$1/$m" 2>/dev/null | tr ',-' ' _'); do
      case "$seen" in *" $dep "*) ;; *) bad "$1/$m needs $dep, which is not loaded before it" ;; esac
    done
    seen="$seen$(modinfo -F name "$OUT/modules/$1/$m" | tr - _) "
  done
  [ "$n" = "$2" ] && ok "$2 $1 modules built, vermagic and load order checked" || bad "expected $2 $1 modules, found $n"
done
modinfo -F alias "$OUT/modules/audio/dw_dmac.ko" 2>/dev/null | grep -q "Carkmicro,ark1668-dma" && ok "dw_dmac.ko binds arkmicro,ark1668-dma" || bad "dw_dmac.ko has no ARK1668 alias"
modinfo -F alias "$OUT/modules/audio/snd-soc-ark1668-i2s.ko" 2>/dev/null | grep -q "Carkmicro,ark1668-i2s" && ok "snd-soc-ark1668-i2s.ko binds arkmicro,ark1668-i2s" || bad "I2S module alias missing"
modinfo -F alias "$OUT/modules/audio/snd-soc-ark1668-sddac.ko" 2>/dev/null | grep -q "Carkmicro,ark1668-sddac" && ok "snd-soc-ark1668-sddac.ko binds arkmicro,ark1668-sddac" || bad "DAC module alias missing"
modinfo -F alias "$OUT/modules/audio/snd-soc-ark1668-sdadc.ko" 2>/dev/null | grep -q "Carkmicro,ark1668-sdadc" && ok "snd-soc-ark1668-sdadc.ko binds arkmicro,ark1668-sdadc" || bad "ADC module alias missing"
modinfo -F parm "$OUT/modules/audio/snd-soc-ark1668-i2s.ko" 2>/dev/null | grep -q "^pad_mux:" && ok "I2S module has pad_mux (vendor pad-mux writes, on by default)" || bad "I2S module lacks pad_mux"
grep -q "dwc_prep_dma_cyclic" "$O/../linux-6.12.118/drivers/dma/dw/core.c" && grep -q "ARK_DMA_CFGH_DST_PER" "$O/../linux-6.12.118/drivers/dma/dw/dw.c" &&
  ok "dw_dmac carries the ARK1668 variant and cyclic transfers (patch 0009)" || bad "dw_dmac lacks patch 0009"
[ -s "$OUT/w1-audio.log" ] && grep -q "warning:\|error:" "$OUT/w1-audio.log" && bad "W=1 build of the audio code warned (w1-audio.log)" || ok "W=1 build of the audio code and patched DMA files: no warnings"
file "$OUT/tools/bd37033ctl" | grep -q "ARM.*statically linked" && ok "bd37033ctl static ARM" || bad "bd37033ctl is not a static ARM binary"
want='write 0x40: 01 a4 00 00 00 80 ff ff ff ff ff ff ff 00 00 00 80 80 80 00 81
write 0x40: 06 80
write 0x40: 05 03
write 0x40: 06 80
write 0x40: 03 08
write 0x40: 20 94
write 0x40: 06 80
write 0x40: 28 71
write 0x40: 06 00'
got=$("$O/bd37033ctl-host" -n -d /nonexistent/i2c init 2>&1 | grep '^write' | sed 's/ *#.*//')
[ "$got" = "$want" ] && ok "bd37033ctl dry-run init prints the recovered stock sequence and opens nothing" || bad "bd37033ctl dry-run init output differs: $got"
got=$("$O/bd37033ctl-host" -n volume -20 2>&1 | grep '^write' | sed 's/ *#.*//')
[ "$got" = "write 0x40: 20 94" ] && ok "bd37033ctl volume -20 dB = 0x94" || bad "bd37033ctl volume mapping: $got"
"$O/bd37033ctl-host" -n probe >/dev/null 2>&1; [ $? = 2 ] && ok "bd37033ctl refuses to probe without --allow-probe" || bad "bd37033ctl probes without --allow-probe"
# Video layer dmabuf import (patch 0010, research/video-display-dmabuf.md).
L="$O/../linux-6.12.118/drivers/video/fbdev/arkmicro"
grep -q "^CONFIG_DMA_SHARED_BUFFER=y" "$cfg" && grep -q "select DMA_SHARED_BUFFER" "$L/Kconfig" &&
  ok "dma-buf core built in and selected by the LCD driver" || bad "CONFIG_DMA_SHARED_BUFFER not built in or not selected"
grep -q "ARKFB_SET_FB_DMABUF.*ARK_IOWR(64, struct ark_fb_dmabuf)" "$L/ark_lcdc_common.h" && grep -q "ark1668_dmabuf_latched(sinfo" "$L/ark1668_lcdfb.c" &&
  grep -q "dma_buf_map_attachment_unlocked" "$L/ark1668_lcdc_funcs.c" && ok "LCD driver carries the dmabuf import (patch 0010)" || bad "LCD driver lacks patch 0010"
for sym in ark1668_dmabuf_latched ark1668_dmabuf_frame ark1668_dmabuf_shutdown ark1668_lcdfb_release dma_buf_attach dma_buf_map_attachment_unlocked; do
  grep -q " $sym$" "$map" && ok "$sym present" || bad "$sym missing"
done
want='ARKFB_SET_FB_DMABUF 0xc0184f40
ARKFB_GET_FB_DMABUF 0x80184f41
sizeof 24'
got=$(cat "$O/ark-ioctls-kernel.txt" 2>/dev/null); tool=$("$O/h264sl-test-host" --print-ioctls 2>/dev/null)
[ "$got" = "$want" ] && [ "$tool" = "$want" ] && ok "ARKFB_SET/GET_FB_DMABUF numbers identical in the driver header and h264sl-test (0xc0184f40, 0x80184f41)" ||
  bad "dmabuf ioctl numbers differ: driver '$got', tool '$tool'"
file "$OUT/tools/h264sl-test" | grep -q "ARM.*statically linked" && ok "h264sl-test static ARM" || bad "h264sl-test is not a static ARM binary"
# Wireless CarPlay networking and BlueZ's AF_ALG (research/livi-services-build.md).
grep -q "^CONFIG_IPV6=y" "$cfg" && ok "CONFIG_IPV6=y (link-local, neighbour discovery, MLD)" || bad "CONFIG_IPV6 not built in"
grep -q "^CONFIG_IP_MULTICAST=y" "$cfg" && ok "CONFIG_IP_MULTICAST=y (mDNS over IPv4)" || bad "CONFIG_IP_MULTICAST not built in"
for s in IPV6_SIT IPV6_TUNNEL IPV6_MIP6 INET6_AH INET6_ESP INET6_IPCOMP XFRM NETFILTER IPV6_MULTIPLE_TABLES IPV6_GRE; do
  grep -q "^CONFIG_$s=" "$cfg" && bad "CONFIG_$s is set (IPv6 must stay minimal)" || ok "CONFIG_$s off"
done
for sym in ipv6_add_dev ndisc_send_ns igmp6_event_query ipv6_sock_mc_join ip_mc_join_group; do
  grep -q " $sym$" "$map" && ok "$sym present" || bad "$sym missing"
done
for s in CRYPTO_USER_API_HASH CRYPTO_USER_API_SKCIPHER; do
  grep -q "^CONFIG_$s=m" "$cfg" && ok "CONFIG_$s=m" || bad "CONFIG_$s is not a module"
done
for s in CRYPTO_CMAC CRYPTO_ECB CRYPTO_AES; do
  grep -q "^CONFIG_$s=[ym]" "$cfg" && ok "CONFIG_$s available (BlueZ AF_ALG, SMP)" || bad "CONFIG_$s missing"
done
grep -q "^CONFIG_CRYPTO_ECDH=[ym]" "$cfg" && ok "CONFIG_CRYPTO_ECDH available" || bad "CONFIG_CRYPTO_ECDH missing"
order=$(tr '\n' ' ' < "$OUT/modules/bt/load-order.txt" 2>/dev/null)
case "$order" in *"af_alg.ko algif_hash.ko algif_skcipher.ko "*"bluetooth.ko "*) ok "bt group loads af_alg, algif_hash, algif_skcipher (bluetoothd AF_ALG) in order" ;; *) bad "bt group lacks the AF_ALG modules in order: $order" ;; esac
[ "$(modinfo -F depends "$OUT/modules/bt/algif_hash.ko" 2>/dev/null)" = af_alg ] && [ "$(modinfo -F depends "$OUT/modules/bt/algif_skcipher.ko" 2>/dev/null)" = af_alg ] &&
  ok "algif_hash and algif_skcipher depend only on af_alg, loaded before them" || bad "algif_* dependencies differ"
# Bluetooth UART receive loss and crash visibility (research/bt-uart-rx-loss.md).
H5="$O/../linux-6.12.118/drivers/bluetooth/hci_h5.c"
[ "$(grep -c 'h5_rx_error(' "$H5")" = 6 ] && ! grep -q 'bt_dev_err(hu->hdev, "Too short H5 packet")\|BT_ERR("Invalid esc byte' "$H5" &&
  ok "hci_h5 rate-limits and counts its five receive errors (patch 0011)" || bad "hci_h5 lacks patch 0011"
strings "$OUT/modules/bt/hci_uart.ko" | grep -q "Too short H5 packet (%u receive errors)" &&
  ok "hci_uart.ko carries the counted receive error messages" || bad "hci_uart.ko lacks patch 0011"
for s in DEBUG_KERNEL SOFTLOCKUP_DETECTOR BOOTPARAM_SOFTLOCKUP_PANIC LOCKUP_DETECTOR PSTORE PSTORE_RAM PSTORE_CONSOLE; do
  grep -q "^CONFIG_$s=y" "$cfg" && ok "CONFIG_$s=y" || bad "CONFIG_$s not built in"
done
grep -q "^CONFIG_PSTORE_COMPRESS=y" "$cfg" && bad "pstore records are compressed (stock could not read them)" || ok "pstore records uncompressed"
grep -q "^CONFIG_HARDLOCKUP_DETECTOR=y" "$cfg" && bad "hard lockup detector set (no NMI on this core)" || ok "no hard lockup detector (no NMI on this core)"
for sym in watchdog_timer_fn ramoops_init pstore_register; do
  grep -q " $sym$" "$map" && ok "$sym present" || bad "$sym missing"
done
grep -q 'ramoops' "$OUT/ark1668-p2000-spike.decompiled.dts" && bad "device tree reserves a ramoops region (must stay opt-in on the command line)" ||
  ok "no ramoops region in the device tree: ramoops inert unless kboot's command line names one"
I="$O/../linux-6.12.118/drivers/tty/serial/imx.c"
grep -q '^#define ARK1668_FIFO_TL		16' "$I" && ok "imx.c ARK1668 TX trigger and DMA-mode RX trigger 16 (vendor value)" || bad "imx.c ARK1668 FIFO level changed"
# Receive trigger and receive DMA (patch 0012): interrupt mode with trigger 1
# by default, DMA opt-in; the i.MX SDMA path never runs on the ARK variant.
grep -q '^static bool ark_rx_dma;$' "$I" && grep -q '^static unsigned int ark_rxtl = 1;$' "$I" &&
  grep -q '^#define ARK1668_DMA_BURST	8$' "$I" && grep -q '!imx_uart_is_ark(sport) && !uart_console(port)' "$I" &&
  ok "imx.c ARK1668: interrupt mode with RX trigger 1 by default, DMA opt-in (burst 8), no SDMA path (patch 0012)" || bad "imx.c lacks patch 0012 or its defaults changed"
for p in ark_rx_dma ark_rxtl; do
  modinfo -F parm "$OUT/modules/bt/imx.ko" 2>/dev/null | grep -q "^$p:" && ok "imx.ko has parameter $p" || bad "imx.ko lacks parameter $p"
done
strings "$OUT/modules/bt/imx.ko" | grep -q "ARK1668 receive: interrupt mode, RX trigger %u" && strings "$OUT/modules/bt/imx.ko" | grep -q "ARK1668 receive: DMA (%s)" &&
  strings "$OUT/modules/bt/imx.ko" | grep -qx "ark_rx_stats" && ok "imx.ko announces its receive mode and has the ark_rx_stats attribute" || bad "imx.ko lacks the mode message or ark_rx_stats"
[ -s "$OUT/w1-imx.log" ] && grep -q "warning:\|error:" "$OUT/w1-imx.log" && bad "W=1 build of imx.c warned (w1-imx.log)" || ok "W=1 build of imx.c (patches 0004, 0012): no warnings"
# The tick latency probe: a group of its own, never loaded at boot.
n=$(wc -l < "$OUT/modules/latency/load-order.txt" 2>/dev/null || echo 0)
vm=$(modinfo -F vermagic "$OUT/modules/latency/p2000_latency.ko" 2>/dev/null | sed 's/ *$//')
[ "$n" = 1 ] && [ "$vm" = "6.12.118 mod_unload ARMv7 p2v8" ] && ok "latency group: p2000_latency.ko, vermagic matches" || bad "latency group: $n modules, vermagic '$vm'"
grep -q "p2000_latency" "$OUT/modules/bt/load-order.txt" "$(dirname "$0")/initramfs/init" 2>/dev/null &&
  bad "p2000_latency is loaded by default" || ok "p2000_latency is not in the bt group or the initramfs init (loaded by hand only)"
# Perf events: only in the profiling variant (research/profiling-perf.md).
if [ "$VARIANT" = perf ]; then
  for s in PERF_EVENTS ARM_PMU HW_PERF_EVENTS ARM_V7_PMU KALLSYMS KALLSYMS_ALL HIGH_RES_TIMERS; do
    grep -q "^CONFIG_$s=y" "$cfg" && ok "perf variant: CONFIG_$s=y" || bad "perf variant: CONFIG_$s not built in"
  done
  # The variant is the spike's configuration plus perf events and nothing else.
  extra=$(diff "$OUT/config-spike" "$cfg" | grep '^[<>] CONFIG_' | sed 's/^[<>] CONFIG_\([A-Z0-9_]*\)=.*/\1/' | sort -u |
          grep -vx 'PERF_EVENTS\|ARM_PMU\|HW_PERF_EVENTS\|ARM_V7_PMU\|KALLSYMS_ALL\|HAVE_HW_BREAKPOINT\|PERF_USE_VMALLOC\|MODULES_TREE_LOOKUP' | tr '\n' ' ')
  [ -s "$OUT/config-spike" ] && [ -z "$extra" ] && ok "perf variant config = spike config + perf events, ARM PMU driver, KALLSYMS_ALL (and what they select: HAVE_HW_BREAKPOINT, MODULES_TREE_LOOKUP)" ||
    bad "perf variant config differs from the spike's in more than perf events: $extra"
  for sym in sys_perf_event_open perf_event_task_tick cpu_clock_event_init task_clock_event_init perf_swevent_hrtimer \
             armv7_pmu_driver_init armv7_a5_pmu_init armpmu_register; do
    grep -q " $sym$" "$map" && ok "perf variant: $sym present" || bad "perf variant: $sym missing"
  done
  grep -q 'pmu' "$OUT/ark1668-p2000-spike.decompiled.dts" && bad "device tree has a PMU node (none is known for the ARK1668)" ||
    ok "no PMU node in the device tree: hardware events unavailable, software clocks only"
  # The opt-in PMU device tree: the default one plus an interrupt-less PMU node.
  python3 - "$OUT" <<'PY' || fail=1
import os, re, struct, sys
out = sys.argv[1]
t = open(os.path.join(out, "ark1668-p2000-spike.decompiled.dts")).read()
p = open(os.path.join(out, "ark1668-p2000-spike-perf-pmu.decompiled.dts")).read()
m = re.search(r"\n\n\tpmu \{\n(.*?)\n\t\};", p, re.S)
body = m.group(1) if m else ""
ok = m is not None and body.strip() == 'compatible = "arm,cortex-a5-pmu";' and p.replace(m.group(0), "", 1) == t
print(("ok: " if ok else "FAIL: ") + "opt-in PMU device tree = default + pmu { compatible = \"arm,cortex-a5-pmu\"; } with no interrupt")
d = open(os.path.join(out, "zImage-spike-perf"), "rb").read()
v = open(os.path.join(out, "zImage-spike-perf-pmu"), "rb").read()
_, start, end = struct.unpack_from("<III", d, 0x24)
n = end - start
same = v[:n] == d[:n] and v[n:] == open(os.path.join(out, "ark1668-p2000-spike-perf-pmu.dtb"), "rb").read()
print(("ok: " if same else "FAIL: ") + "zImage-spike-perf-pmu is the same zImage with the PMU device tree appended")
sys.exit(0 if ok and same else 1)
PY
  file "$OUT/vmlinux" | grep -q "ARM.*BuildID\[sha1\]" && ok "vmlinux (for host-side symbols) has a build ID" || bad "vmlinux missing or without a build ID"
  p="$OUT/perf"
  file "$p" | grep -q "ARM.*statically linked" && ok "perf static ARM" || bad "perf is not a static ARM binary"
  sz=$(wc -c < "$p" 2>/dev/null || echo 99999999)
  [ "$sz" -le 4194304 ] && ok "perf $sz bytes (at most 4 MiB, uploaded to RAM)" || bad "perf is $sz bytes (over 4 MiB)"
  strings "$p" | grep -qx '6\.12\.118' && ok "perf built from the 6.12.118 tree" || bad "perf version string is not 6.12.118"
  for g in media bt i2c audio audio-bus latency; do
    cmp -s "$OUT/modules/$g/load-order.txt" "${P2000_SPIKE_OUT:-$OUT/..}/modules/$g/load-order.txt" &&
      ok "perf variant module group $g: same modules and order as the spike's, rebuilt for this kernel" ||
      bad "perf variant module group $g differs from the spike's"
  done
else
  grep -q "^CONFIG_PERF_EVENTS=y" "$cfg" && bad "CONFIG_PERF_EVENTS is set in the default spike (perf is the separate k612/perf variant)" ||
    ok "CONFIG_PERF_EVENTS off (perf is the separate k612/perf variant)"
fi
[ $fail -eq 0 ] && echo VERIFIED || echo "NOT VERIFIED"
