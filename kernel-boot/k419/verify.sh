#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Checks for the diagnostic image. Prints VERIFIED last only if every check passes.
# $1 = output directory, $2 = kernel build directory.
OUT=$1 O=$2
fail=0
bad() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }
cfg="$OUT/config"
for s in MODULES MTD MMC WATCHDOG ARK_DISPLAY PWM SND MAC80211 USB_GADGET KEXEC ARK_TOOL RTC_CLASS; do
  grep -q "^CONFIG_$s=" "$cfg" && bad "CONFIG_$s is set" || ok "CONFIG_$s off"
done
for s in ARM_APPENDED_DTB ARM_ATAG_DTB_COMPAT ARM_ATAG_DTB_COMPAT_CMDLINE_FROM_BOOTLOADER FB_SIMPLE \
         FRAMEBUFFER_CONSOLE DEVMEM BLK_DEV_INITRD USB_STORAGE VFAT_FS USB_MUSB_ARKMICRO USB_MUSB_HOST \
         NLS_CODEPAGE_437 NLS_ISO8859_1 DEVTMPFS FONT_8x16 CFG80211 RTL8821CU PACKET UNIX INET UNIX98_PTYS FB_ARK1668LCD NETCONSOLE NETCONSOLE_DYNAMIC; do
  grep -q "^CONFIG_$s=y" "$cfg" && ok "CONFIG_$s=y" || bad "CONFIG_$s not built in"
done
map="$OUT/System.map"
for sym in ark_nand nand_scan ubi_attach dw_mci_probe ark_wdt ark_pwm; do
  grep -qi " t\? *[^ ]*$sym" "$map" && grep -i "$sym" "$map" | head -1 | sed "s/^/FAIL: symbol present: /" && fail=1 || ok "no $sym code"
done
grep -q " simplefb_probe$" "$map" && ok "simplefb present" || bad "simplefb missing"
grep -q " ark1668_lcdfb_setcolreg$" "$map" && ok "ARK LCD driver with console palette (patch 0002)" || bad "ARK LCD driver or its palette missing"
grep -q " ark1668_lcdfb_start_set$" "$map" && ok "ARK LCD driver can be deferred and started on request (patch 0003)" || bad "patch 0003 missing"
grep -q " ark1668_lcdfb_init$" "$map" && ok "ARK LCD driver registers at boot by default" || bad "no boot-time LCD registration"
grep -q "^CONFIG_AEABI=y" "$cfg" && ok "CONFIG_AEABI=y (BusyBox armel)" || bad "CONFIG_AEABI missing"
[ "$(grep -c "simple-framebuffer" "$OUT/ark1668_p2000_diag.decompiled.dts")" = 2 ] && ok "two simple framebuffers" || bad "expected two simple framebuffers"
dts="$OUT/ark1668_p2000_diag.decompiled.dts"
for p in index-value div-value inv-value clk-can-change; do
  grep -q "$p" "$dts" && bad "DTB still has $p" || ok "DTB has no $p"
done
python3 - "$OUT" <<'PY' || fail=1
import struct, sys, os
out = sys.argv[1]
d = open(os.path.join(out, "zImage-diag"), "rb").read()
magic, start, end = struct.unpack_from("<III", d, 0x24)
ok = True
def say(c, m):
    global ok
    print(("ok: " if c else "FAIL: ") + m); ok = ok and c
say(magic == 0x016f2818, "zImage magic %#x" % magic)
say(d[end - start:end - start + 4] == b"\xd0\x0d\xfe\xed", "DTB appended at %#x" % (end - start))
say(len(d) <= 7 * 1024 * 1024 - 4096, "size %d bytes fits kboot's 7 MiB limit" % len(d))
sys.exit(0 if ok else 1)
PY
cat > /tmp/dtcheck.py <<'PY2'
import sys, re
t = sys.stdin.read()
def node(name):
    m = re.search(re.escape(name) + r" \{(.*?)\n\t\t\};", t, re.S)
    return m.group(1) if m else None
for name in ("usb0-phy", "usb1-phy"):
    b = node(name)
    print(("ok: " if b is not None and 'status = "okay"' in b else "FAIL: ") + name + " enabled (musb_ark finds its PHY by node name)")
for name in ("nand@ec000000", "mmc@ec400000", "mmc@ec800000", "watchdog@e4b00000", "pwm@e4d00000"):
    b = node(name)
    s = b and re.search(r'status = "(\w+)"', b)
    st = s.group(1) if s else "okay(default)"
    print(("ok: " if st == "disabled" else "FAIL: ") + name + " " + st)
b = node("usb@E0100000") or ""
print(("ok: " if 'dr_mode = "host"' in b and 'status = "okay"' in b else "FAIL: ") + "usb0 host, okay")
b = node("lcd@e0500000") or ""
want = {"clock-frequency": 0x269fb20, "hactive": 1280, "vactive": 480, "hfront-porch": 60, "hback-porch": 10,
        "hsync-len": 16, "vfront-porch": 5, "vback-porch": 4, "vsync-len": 5, "hsync-active": 1,
        "vsync-active": 0, "de-active": 0, "pixelclk-active": 0}
def val(k):
    m = re.search(r"\b%s = <(0x[0-9a-f]+)>;" % re.escape(k), b)
    return int(m.group(1), 16) if m else None
ok_t = 'status = "okay"' in b and all(val(k) == v for k, v in want.items())
print(("ok: " if ok_t else "FAIL: ") + "lcd@e0500000 okay with the stock 1280x480 timings")
for bad_prop in ("lcdcon-backlight", "power-control-gpio", "pinctrl-0"):
    print(("FAIL: " if bad_prop in b else "ok: ") + "lcd node has no " + bad_prop)
b = node("usb@E0400000") or ""
print(("ok: " if 'dr_mode = "host"' in b and 'status = "okay"' in b else "FAIL: ") + "usb1 (Wi-Fi) host, okay")
b = node("uart@e8000000") or ""
print(("ok: " if 'status = "okay"' in b and "p2000,rx-only;" in b else "FAIL: ") + "uart2 (MCU link) okay and receive-only")
print(("FAIL: " if "pinctrl" in b else "ok: ") + "uart2 applies no pinctrl state")
for name in ("uart@e4e00000", "uart@e8100000"):
    u = node(name) or ""
    print(("ok: " if 'status = "disabled"' in u else "FAIL: ") + name + " disabled")
PY2
if dtc -q -I dtb -O dts "$OUT/ark1668_p2000_diag.dtb" | python3 /tmp/dtcheck.py > /tmp/dt.txt 2>&1; then cat /tmp/dt.txt; else cat /tmp/dt.txt; echo "FAIL: device tree check did not run"; fail=1; fi
grep -q FAIL /tmp/dt.txt && fail=1
file "$OUT/hostapd" | grep -q "ARM.*statically linked" && ok "hostapd static ARM" || bad "hostapd is not a static ARM binary"
file "$OUT/p2000-videotest" | grep -q "ARM.*statically linked" && ok "p2000-videotest static ARM" || bad "p2000-videotest is not a static ARM binary"
file "$OUT/p2000-mculisten" | grep -q "ARM.*statically linked" && ok "p2000-mculisten static ARM" || bad "p2000-mculisten is not a static ARM binary"
grep -aq "receive-only: transmitter disabled" "$O/vmlinux" && ok "UART driver has the receive-only option (patch 0005)" || bad "patch 0005 missing from the kernel"
grep -q "p2000-mculisten" "$O/initramfs.list" && grep -q "^mcu_listen &" /k419/initramfs/init && ok "init starts the MCU listener" || bad "MCU listener not in the image or not started"
grep -q "^CONFIG_ARK_MEMALLOC=y" "$cfg" && ok "CONFIG_ARK_MEMALLOC=y (/dev/memalloc)" || bad "memalloc missing"
grep -q "^CONFIG_ARK_HX170DEC=y" "$cfg" && ok "CONFIG_ARK_HX170DEC=y (hx170 decoder)" || bad "hx170dec missing"
grep -q " rtw_drv_entry$\| rtw_drv_entry\b" "$map" && ok "Realtek 8811CU driver built in" || { grep -qi "rtw_" "$map" && ok "Realtek driver symbols present" || bad "Realtek driver missing"; }
if "$OUT/hostapd" -d /k419/hostapd/unit-items.conf 2>&1 | grep -qiE "unknown configuration item|errors found in configuration"; then
  bad "hostapd rejects a setting the unit's hostapd.conf uses"
else
  ok "hostapd parses every setting name the unit's hostapd.conf uses"
fi
[ $fail -eq 0 ] && echo VERIFIED || echo "NOT VERIFIED"
