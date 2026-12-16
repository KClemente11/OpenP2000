#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Yoni Gozman
# Checks for the install kernel (install/build.sh). Prints VERIFIED last only
# if every check passes. $1 = output directory (kernel-boot/build/k612/install),
# $2 = kernel build directory. Runs in the build container (python3, dtc,
# fdtget, unsquashfs, modinfo, patch); P2000_LIMIT overrides the size limit
# 0x3E0000; MCU_TX=1 checks zImage-install-mcutx too. VARIANT=nand checks the
# NAND-root variant (kernel-boot/build/k612/install/nand, zImage-install-nand).
OUT=$1 O=$2
MCU_TX=${MCU_TX:-0}
VARIANT=${VARIANT:-install}
case "$VARIANT" in
  install) IMG=zImage-install DTS=ark1668-p2000-install MODIMG=p2000-modules.sqsh LV=-install NANDARGS= LOGARGS="loglevel=8" ;;
  # the NAND kernel: quiet console and the measured lpj (nand.fragment, research/carplay-startup.md)
  nand) IMG=zImage-install-nand DTS=ark1668-p2000-install-nand MODIMG=p2000-modules-nand.sqsh LV=-install-nand LOGARGS="loglevel=4 lpj=2297856"
    NANDARGS=" ark_nand_ro.register_mtd=1 ubi.mtd=rootfs ubi.mtd=userdata,0,0,1 ubi.block=0,rootfs driver_async_probe=hci_uart_h5" ;;
  *) echo "FAIL: VARIANT is install or nand"; echo "NOT VERIFIED"; exit 1 ;;
esac
K612=$(cd "$(dirname "$0")/.." && pwd)
LIMIT=${P2000_LIMIT:-4063232}
fail=0
bad() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }
cfg="$OUT/config" map="$OUT/System.map"
IMGS=$IMG
[ "$MCU_TX" = 1 ] && IMGS="$IMGS $IMG-mcutx"
[ "$MCU_TX" = 1 ] || [ ! -e "$OUT/$IMG-mcutx" ] || bad "$IMG-mcutx left from another build"
for i in $IMGS; do
  [ -f "$OUT/$i" ] || bad "no $i (oversize: $(wc -c < "$OUT/$i.oversize" 2>/dev/null || echo none) bytes, limit $LIMIT)"
done
CMDLINE="console=tty0 $LOGARGS mem=180M rdinit=/init oops=panic fbcon=font:VGA8x8 cfg80211.ieee80211_regdom=00 ark1668_lcdfb.boot=0$NANDARGS"
VM="6.12.118$LV mod_unload ARMv7 p2v8"

# ---- configuration -------------------------------------------------------------------
grep -q "^CONFIG_LOCALVERSION=\"$LV\"\$" "$cfg" && grep -q "Linux/arm 6.12.118" "$cfg" && ok "Linux 6.12.118 config, LOCALVERSION $LV" || bad "not the $VARIANT config"
# What a cold boot to the CarPlay autostart needs built in (the spike's list,
# research/install-kernel-size.md for what was moved or dropped).
for s in ARCH_MULTI_V7 ARCH_ARKMICRO ARKMICRO_TIMER ARM_VIC CACHE_L2X0 ARM_APPENDED_DTB ATAGS CMDLINE_FORCE DEVMEM AUTO_ZRELADDR \
         BLK_DEV_INITRD RD_GZIP DEVTMPFS FB_SIMPLE FRAMEBUFFER_CONSOLE VT_CONSOLE AEABI KERNEL_XZ GPIO_ARKMICRO \
         USB_MUSB_HDRC USB_MUSB_HOST USB_MUSB_ARKMICRO USB_INVENTRA_DMA NOP_USB_XCEIV USB_STORAGE BLK_DEV_SD VFAT_FS \
         NLS_CODEPAGE_437 NLS_ISO8859_1 NET INET UNIX PACKET IPV6 IP_MULTICAST CFG80211 MAC80211 RTW88_8821CU UNIX98_PTYS \
         MODULES MODULE_UNLOAD FW_LOADER CMA DMA_CMA DMA_SHARED_BUFFER FB_ARK1668LCD HZ_PERIODIC HIGH_RES_TIMERS \
         SERIAL_AMBA_PL011 BLK_DEV_LOOP SQUASHFS SQUASHFS_LZ4 SQUASHFS_ZSTD SQUASHFS_XZ SQUASHFS_ZLIB OVERLAY_FS TMPFS \
         I2C SERIAL_DEV_BUS SERIAL_DEV_CTRL_TTYPORT DMADEVICES PSTORE PSTORE_RAM PSTORE_CONSOLE SOFTLOCKUP_DETECTOR \
         KALLSYMS SLUB_DEBUG DEBUG_BUGVERBOSE EPOLL SIGNALFD TIMERFD EVENTFD FUTEX SHMEM MEMFD_CREATE INOTIFY_USER POSIX_TIMERS SYSVIPC DEBUG_FS CONFIGFS_FS; do
  grep -q "^CONFIG_$s=y" "$cfg" && ok "CONFIG_$s=y" || bad "CONFIG_$s not built in"
done
# The cold-boot contract (research/cold-boot-contract.md section 1): U-Boot's
# ATAGs (64 MiB, stock bootargs) must never reach the device tree, and the
# command line is the image's, exactly.
for s in ARM_ATAG_DTB_COMPAT CMDLINE_FROM_BOOTLOADER CMDLINE_EXTEND FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER; do
  grep -qx "# CONFIG_$s is not set" "$cfg" && ! grep -q "^CONFIG_$s=" "$cfg" && ok "CONFIG_$s off" || bad "CONFIG_$s is set"
done
grep -qxF "CONFIG_CMDLINE=\"$CMDLINE\"" "$cfg" && ok "CONFIG_CMDLINE is exactly the contract's line (forced)" || bad "CONFIG_CMDLINE differs: $(grep '^CONFIG_CMDLINE=' "$cfg")"
grep -q '^CONFIG_PANIC_TIMEOUT=0$' "$cfg" && grep -q '^CONFIG_LOG_BUF_SHIFT=17$' "$cfg" && ok "PANIC_TIMEOUT 0, 128 KiB log" || bad "panic timeout or log size differ"
grep -q " p2000_coldboot_init$" "$map" && ok "cold-boot fixups built in (p2000_coldboot_init)" || bad "p2000_coldboot_init missing"
# The boot splash and the hidden console's flip (research/boot-branding.md).
for sym in splash_param_set splash_bus_notify splash_panic splash_timeout splash_decode; do
  grep -q " $sym$" "$map" && ok "boot splash: $sym in the kernel" || bad "boot splash: $sym missing"
done
python3 -I "$K612/branding/make-brand.py" check > "$OUT/branding-check.txt" 2>&1 && ok "branding: make-brand.py check (masters render to the committed previews, bootlogo.jpg and splash.oms)" ||
  { cat "$OUT/branding-check.txt"; bad "branding: make-brand.py check failed"; }
python3 -I "$K612/branding/make-bootlogo.py" check "$K612/branding/bootlogo.jpg" --png "$K612/branding/bootlogo.png" > "$OUT/bootlogo-check.txt" 2>&1 &&
  ok "branding: bootlogo.jpg passes make-bootlogo.py check (U-Boot's JPEG form, round trip $(sed -n 's/^round trip: PSNR \([0-9.]*\) dB.*/\1/p' "$OUT/bootlogo-check.txt") dB)" ||
  { cat "$OUT/bootlogo-check.txt"; bad "branding: bootlogo.jpg check failed"; }
[ -f "$OUT/w1-coldboot.log" ] && [ ! -s "$OUT/w1-coldboot.log" ] && ok "W=1 build of coldboot.c: no warnings" || bad "W=1 build of coldboot.c warned or did not run"
# The MCU transmit gate (patches/install-mcu-tx-gate.patch) in every install kernel.
[ -f "$OUT/w1-pl011.log" ] && [ ! -s "$OUT/w1-pl011.log" ] && ok "W=1 build of amba-pl011.c with the transmit gate: no warnings" || bad "W=1 build of amba-pl011.c warned or did not run"
[ "$(cat "$OUT/pl011-gate-count.txt" 2>/dev/null || echo 0)" -gt 0 ] && ok "the built amba-pl011.c holds the transmit gate ($(cat "$OUT/pl011-gate-count.txt") p2000_tx_gate lines)" || bad "amba-pl011.c built without the transmit gate"
for sym in p2000_tx_gate_store p2000_tx_gate_show pl011_gate_timeout; do
  grep -q " $sym$" "$map" && ok "transmit gate: $sym in the kernel" || bad "transmit gate: $sym missing"
done
grep -qx "0 failed" "$OUT/mcu-ready-test.txt" 2>/dev/null && [ "$(grep -c '^ok' "$OUT/mcu-ready-test.txt")" -ge 34 ] &&
  ok "p2000-mcu-ready host test: $(grep -c '^ok' "$OUT/mcu-ready-test.txt") checks pass" || bad "p2000-mcu-ready host test failed or missing"
grep -qx "0 failed" "$OUT/dsp-test.txt" 2>/dev/null && [ "$(grep -c '^ok' "$OUT/dsp-test.txt")" -ge 120 ] &&
  ok "openp2000-dsp host test: $(grep -c '^ok' "$OUT/dsp-test.txt") checks pass" || bad "openp2000-dsp host test failed or missing"
OFF_MTD=MTD
[ "$VARIANT" = nand ] && OFF_MTD=
for s in SMP SWAP $OFF_MTD MMC THUMB2_KERNEL USB_GADGET MODVERSIONS MODULE_SIG MODULE_FORCE_LOAD FW_LOADER_USER_HELPER MUSB_PIO_ONLY \
         PERF_EVENTS IO_URING AIO COREDUMP RD_BZIP2 RD_LZMA RD_LZO ETHTOOL_NETLINK INET_DIAG; do
  grep -q "^CONFIG_$s=" "$cfg" && bad "CONFIG_$s is set" || ok "CONFIG_$s off"
done
# The NAND-root variant (research/install-nand-kernel.md): the read-only
# driver, UBI and ubiblock built in; nothing that could write a flash format.
if [ "$VARIANT" = nand ]; then
  for s in MTD MTD_RAW_NAND MTD_NAND_CORE MTD_NAND_ARK_RO MTD_UBI MTD_UBI_BLOCK SQUASHFS_ZSTD SQUASHFS_LZ4 SQUASHFS_XZ BLK_DEV \
           UBIFS_FS UBIFS_FS_ADVANCED_COMPR UBIFS_FS_LZO; do
    grep -q "^CONFIG_$s=y" "$cfg" && ok "nand: CONFIG_$s=y" || bad "nand: CONFIG_$s not built in"
  done
  # UBIFS only to read the stock volumes (research/cold-start-credentials.md): LZO only, no xattrs,
  # no authentication, no atime, no encryption.
  for s in MTD_UBI_FASTMAP MTD_UBI_GLUEBI MTD_UBI_NVMEM UBIFS_FS_ZLIB UBIFS_FS_ZSTD UBIFS_FS_XATTR UBIFS_FS_AUTHENTICATION \
           UBIFS_ATIME_SUPPORT FS_ENCRYPTION JFFS2_FS MTD_BLOCK MTD_CMDLINE_PARTS MTD_OF_PARTS MTD_PARTITIONED_MASTER \
           MTD_NAND_NANDSIM MTD_OOPS MTD_PSTORE MTD_SWAP MTD_NAND_ECC_SW_BCH MTD_SPI_NOR MTD_SPI_NAND MTD_PHYSMAP MTD_UBI_FAULT_INJECTION; do
    grep -q "^CONFIG_$s=" "$cfg" && bad "nand: CONFIG_$s is set" || ok "nand: CONFIG_$s off"
  done
  for sym in ark_nfc_probe ark_mtd_erase_refused ubiblock_create ubi_attach_mtd_dev ubi_init_attach ubifs_mount ubifs_recover_leb; do
    grep -q " $sym$" "$map" && ok "nand: $sym in the kernel" || bad "nand: $sym missing"
  done
  # The write path for p2000-state only (research/persistent-state.md): present, and its
  # guard's host test (inner.sh, extracted from the driver source) passed.
  for sym in ark_nand_write_page ark_mtd_erase_state ark_mtd_write_oob_state ark_mtd_markbad_state ark_nfc_waitfunc ark_state_write_set ark_addon_write_set; do
    grep -q " $sym$" "$map" && ok "nand: $sym in the kernel" || bad "nand: $sym missing"
  done
  # Off by default: every partition registered without MTD_WRITEABLE (no add_flags anywhere), the
  # guard closed at registration, and the switch not on the command line (it refuses a boot value too).
  drv=$OUT/ark_nand_ro.c.built
  [ "$(grep -c '^	ARK_PART(' "$drv")" = 15 ] && grep -q 'mask_flags = MTD_WRITEABLE }' "$drv" && ! grep -q 'add_flags' "$drv" &&
    grep -q 'nfc->wg.enabled = false;	/\* until state_write=1 at run time \*/' "$drv" && grep -q 'module_param_cb(state_write, &ark_state_write_ops, &state_write, 0600);' "$drv" &&
    grep -q 'module_param_cb(addon_write, &ark_addon_write_ops, &addon_write, 0600);' "$drv" && grep -q 'nfc->wg.addon_enabled = false;' "$drv" &&
    ! grep -q 'state_write\|addon_write\|addon_split' "$cfg" &&
    ok "nand: NAND writing off at boot: 14 stock/state entries + p2000-addon (mtd14, with the split) all registered read-only, guard closed, state_write and addon_write only at run time (root, 0600), not on the command line" ||
    bad "nand: the p2000-state/p2000-addon write switches are not off by default"
  grep -qx "[0-9]* ok, 0 failed" "$OUT/wguard-test.txt" 2>/dev/null && [ "$(grep -c '^ok' "$OUT/wguard-test.txt")" -ge 30 ] &&
    ok "nand: write guard host test: $(grep -c '^ok' "$OUT/wguard-test.txt") checks pass (program/erase reach the chip only inside p2000-state)" ||
    bad "nand: write guard host test failed or missing"
  for sym in jffs2_fill_super; do
    grep -q " $sym$" "$map" && bad "nand: $sym built in" || ok "nand: $sym not built in"
  done
  grep -qxF "CONFIG_INITRAMFS_SOURCE=\"$O/initramfs.list\"" "$cfg" && ok "nand: the initramfs is this tree's list ($O)" || bad "nand: INITRAMFS_SOURCE is another tree's"
  cmp -s "$OUT/ark_nand_ro.c.built" "$K612/nand/ark_nand_ro.c" && ok "nand: the built-in driver is nand/ark_nand_ro.c byte for byte" ||
    bad "nand: built driver source differs from nand/ark_nand_ro.c (rebuild)"
  [ -f "$OUT/w1-ark_nand_ro.log" ] && [ ! -s "$OUT/w1-ark_nand_ro.log" ] && ok "nand: W=1 build of ark_nand_ro.c: no warnings" || bad "nand: W=1 build of ark_nand_ro.c warned or did not run"
  cmp -s "$OUT/nand.fragment.applied" "$K612/install/nand.fragment" && ok "nand: nand.fragment applied is the checked-in one" ||
    bad "nand: nand.fragment changed since the build (rebuild)"
  # The module groups built into the NAND kernel (install/nand-builtin.fragment): applied as
  # checked in; the Bluetooth core, its UART transport and the RTL8761B firmware in the image.
  if [ -f "$K612/install/nand-builtin.fragment" ]; then
    cmp -s "$OUT/nand-builtin.fragment.applied" "$K612/install/nand-builtin.fragment" && ok "nand: nand-builtin.fragment applied is the checked-in one" ||
      bad "nand: nand-builtin.fragment changed since the build or was not applied (rebuild)"
    for s in BT BT_BREDR BT_LE BT_RTL BT_HCIUART BT_HCIUART_SERDEV BT_HCIUART_3WIRE BT_HCIUART_RTL SERIAL_IMX SERIAL_MCTRL_GPIO CRYPTO_ECDH CRYPTO_DRBG; do
      grep -q "^CONFIG_$s=y" "$cfg" && ok "nand: CONFIG_$s=y (built in)" || bad "nand: CONFIG_$s not built in"
    done
    for sym in bt_init hci_register_dev hci_uart_init h5_serdev_probe btrtl_setup_realtek imx_uart_probe __start_builtin_fw; do
      grep -q " $sym$" "$map" && ok "nand: $sym in the kernel" || bad "nand: $sym missing"
    done
    grep -qxF 'CONFIG_EXTRA_FIRMWARE="rtl_bt/rtl8761b_fw.bin rtl_bt/rtl8761b_config.bin"' "$cfg" && grep -qxF "CONFIG_EXTRA_FIRMWARE_DIR=\"$O/p2000-fw\"" "$cfg" &&
      ok "nand: EXTRA_FIRMWARE = the two RTL8761B files, from this tree's p2000-fw" || bad "nand: EXTRA_FIRMWARE: $(grep '^CONFIG_EXTRA_FIRMWARE' "$cfg" | tr '\n' ' ')"
    grep -q '^CONFIG_BT_DEBUGFS=' "$cfg" && bad "nand: CONFIG_BT_DEBUGFS is set" || ok "nand: CONFIG_BT_DEBUGFS off"
    # i2c, audio and media built in too (research/install-kernel-size.md section 11).
    for s in I2C_DESIGNWARE_CORE I2C_DESIGNWARE_PLATFORM I2C_CHARDEV DW_DMAC_CORE DW_DMAC SOUND SND SND_TIMER SND_PCM SND_DMAENGINE_PCM \
             SND_SOC SND_SIMPLE_CARD_UTILS SND_SIMPLE_CARD SND_SOC_ARK1668_I2S SND_SOC_ARK1668_DAC SND_SOC_ARK1668_ADC SND_PROC_FS \
             MEDIA_SUPPORT MEDIA_CONTROLLER VIDEO_DEV V4L2_MEM2MEM_DEV V4L2_H264 VIDEOBUF2_CORE VIDEOBUF2_V4L2 \
             VIDEOBUF2_DMA_CONTIG VIDEO_HANTRO VIDEO_HANTRO_ARKMICRO LD_DEAD_CODE_DATA_ELIMINATION; do
      grep -q "^CONFIG_$s=y" "$cfg" && ok "nand: CONFIG_$s=y (built in)" || bad "nand: CONFIG_$s not built in"
    done
    for sym in dw_i2c_plat_probe i2cdev_attach_adapter dw_probe ark_dma_probe alsa_sound_init snd_soc_register_card simple_probe \
               ark1668_i2s_drv_probe ark_sddac_probe ark_sdadc_probe __media_device_register __video_register_device v4l2_m2m_init \
               hantro_probe ark1668_vdec_hw_init; do
      grep -q " $sym$" "$map" && ok "nand: $sym in the kernel" || bad "nand: $sym missing"
    done
    # p2000-mculisten with nolibc (inner.sh): the host test on the host build, and where the
    # container ran ARM code, the same test on the ARM binary and the comparison with the
    # spike's glibc binary.
    t=$OUT/mculisten-test.txt
    if [ "$(grep -cx '0 failed' "$t" 2>/dev/null)" -ge 1 ] && grep -q '^host build:$' "$t"; then
      if grep -q '^ARM nolibc build: not run' "$t"; then ok "nand: p2000-mculisten host test passes (ARM binary not run here: no ARM execution)"
      elif [ "$(grep -cx '0 failed' "$t")" = 2 ] && grep -qx 'RESULT same' "$t"; then
        ok "nand: p2000-mculisten (nolibc): host test passes on the host and the ARM build; ARM build behaves as the spike's glibc build"
      else bad "nand: p2000-mculisten ARM test incomplete ($t)"; fi
    else bad "nand: p2000-mculisten test failed or missing ($t)"; fi
  fi
fi
# Group modules this configuration builds in (inner.sh leaves them out of the group):
# none in the install variant; in the NAND variant only crc16 (UBIFS selects CRC16).
# With install/nand-builtin.fragment every module of the four groups (all load orders empty).
NAND_DROPPED=bt/crc16.ko
[ -f "$K612/install/nand-builtin.fragment" ] &&
  NAND_DROPPED="audio/dw_dmac.ko audio/dw_dmac_core.ko audio/snd-pcm-dmaengine.ko audio/snd-pcm.ko audio/snd-soc-ark1668-i2s.ko audio/snd-soc-ark1668-sdadc.ko audio/snd-soc-ark1668-sddac.ko audio/snd-soc-core.ko audio/snd-soc-simple-card-utils.ko audio/snd-soc-simple-card.ko audio/snd-timer.ko audio/snd.ko audio/soundcore.ko bt/af_alg.ko bt/algif_hash.ko bt/algif_skcipher.ko bt/bluetooth.ko bt/btrtl.ko bt/crc16.ko bt/drbg.ko bt/ecc.ko bt/ecdh_generic.ko bt/hci_uart.ko bt/imx.ko bt/rfcomm.ko bt/serial_mctrl_gpio.ko i2c/i2c-designware-core.ko i2c/i2c-designware-platform.ko i2c/i2c-dev.ko media/hantro-vpu.ko media/mc.ko media/v4l2-h264.ko media/v4l2-jpeg.ko media/v4l2-mem2mem.ko media/v4l2-vp9.ko media/videobuf2-common.ko media/videobuf2-dma-contig.ko media/videobuf2-memops.ko media/videobuf2-v4l2.ko media/videobuf2-vmalloc.ko media/videodev.ko"
if [ "$VARIANT" = nand ]; then
  [ "$(sort "$OUT/modules/builtin-dropped.txt" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')" = "$NAND_DROPPED" ] && grep -q '^CONFIG_CRC16=y' "$cfg" &&
    ok "nand: left out of the groups as built in: $NAND_DROPPED; no other module" || bad "nand: unexpected built-in group modules: $(cat "$OUT/modules/builtin-dropped.txt" 2>/dev/null | tr '\n' ' ')"
  [ "$VARIANT" != nand ] || [ ! -f "$K612/install/nand-builtin.fragment" ] ||
    { for g in bt i2c audio media; do
        [ -f "$OUT/modules/$g/load-order.txt" ] && [ ! -s "$OUT/modules/$g/load-order.txt" ] && [ -f "$OUT/modules/$g/SHA256SUMS" ] && [ ! -s "$OUT/modules/$g/SHA256SUMS" ] &&
          ok "nand: $g group empty (load order and SHA256SUMS)" || bad "nand: $g group not empty: $(cat "$OUT/modules/$g/load-order.txt" 2>/dev/null | tr '\n' ' ')"
      done
      grep -q '^CONFIG_BT_RFCOMM=y' "$cfg" && grep -q '^CONFIG_CRYPTO_USER_API_HASH=y' "$cfg" && grep -q '^CONFIG_CRYPTO_USER_API_SKCIPHER=y' "$cfg" &&
        ok "nand: rfcomm and AF_ALG built in" || bad "nand: rfcomm/AF_ALG not built in"; }
else
  [ -f "$OUT/modules/builtin-dropped.txt" ] && [ ! -s "$OUT/modules/builtin-dropped.txt" ] &&
    ok "no group module is built into this kernel" || bad "group modules built in: $(cat "$OUT/modules/builtin-dropped.txt" 2>/dev/null | tr '\n' ' ')"
fi
MODS_M="MEDIA_SUPPORT VIDEO_DEV VIDEO_HANTRO BT SERIAL_IMX SND SND_SOC DW_DMAC I2C_DESIGNWARE_PLATFORM I2C_CHARDEV"
# the NAND kernel builds all of them in (checked above)
NANDBI=
[ "$VARIANT" = nand ] && [ -f "$K612/install/nand-builtin.fragment" ] && NANDBI=1 MODS_M=
for s in $MODS_M; do
  grep -q "^CONFIG_$s=m" "$cfg" && ok "CONFIG_$s=m" || bad "CONFIG_$s is not a module"
done
if [ -f "$OUT/config.fragment.expect" ]; then
  n=0
  while IFS= read -r line; do
    n=$((n + 1))
    case "$line" in
      "# CONFIG_"*) s=${line#"# "}; s=${s%" is not set"}; ! grep -q "^$s=" "$cfg" || bad "config.fragment: $s is set" ;;
      *) grep -qxF "$line" "$cfg" || bad "config.fragment: '$line' not in the config" ;;
    esac
  done < "$OUT/config.fragment.expect"
  ok "config.fragment: $n settings checked"
  cmp -s "$OUT/config.fragment.applied" "$K612/install/config.fragment" && ok "config.fragment applied is the checked-in one" ||
    bad "config.fragment changed since the build (rebuild)"
else
  [ -f "$K612/install/config.fragment" ] && bad "config.fragment exists but was not applied (rebuild)" || ok "no config.fragment"
fi
for sym in ark_timer_init vic_of_init l2x0_of_init simplefb_probe ark_gpio_probe musb_ark_probe rtw_8821cu_driver ark1668_lcdfb_probe \
           squashfs_lz4_comp_ops ramoops_init dma_buf_attach; do
  grep -q " $sym$" "$map" && ok "$sym present" || bad "$sym missing"
done
if [ -z "$NANDBI" ]; then
  for sym in video_register_device __media_device_register; do
    grep -q " $sym$" "$map" && bad "$sym built in (the media core must be a module)" || ok "$sym not built in"
  done
fi

# ---- image, device tree, initramfs, modules image ------------------------------------
python3 - "$OUT" "$O" "$IMGS" "$K612" "$LIMIT" "$VM" "$CMDLINE" "$VARIANT" "$MODIMG" "$DTS" <<'PY' || fail=1
import hashlib, lzma, os, re, struct, subprocess, sys, tarfile, tempfile, zlib
out, O, imgs, k612, limit, vm, cmdline, variant, modimg, dtsname = sys.argv[1:11]
nand = variant == "nand"
limit = int(limit)
good = True
def say(c, m):
    global good
    print(("ok: " if c else "FAIL: ") + m); good = good and c
def rd(p): return open(p, "rb").read()
def fdt(dtb, node, prop, t="s"):
    r = subprocess.run(["fdtget", "-t", t, dtb, node, prop], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None
ms = hashlib.sha256(rd(os.path.join(out, modimg))).hexdigest()
zproper = rd(os.path.join(O, "arch/arm/boot/zImage"))
zs = hashlib.sha256(zproper).hexdigest()
ts = open(os.path.join(out, "ark1668-p2000-spike.decompiled.dts")).read()
say(rd(os.path.join(out, "ark1668-p2000-spike.dtb")) == rd(os.path.join(k612, "..", "build", "k612", "ark1668-p2000-spike.dtb"))
    if os.path.exists(os.path.join(k612, "..", "build", "k612", "ark1668-p2000-spike.dtb")) else True,
    "spike device tree of this tree identical to the spike build's")
# Values read on the unit after stock Linux (research/cold-boot-contract.md
# section 2): every fixup must be a no-op on them, except OSD1's address.
STOCK = {"sys": {0x044: 0xffffffff, 0x048: 0xffffffff, 0x04c: 0xffffffff, 0x050: 0xffffffff, 0x074: 0xffffffff,
                 0x078: 0xfffffffb, 0x064: 0x002101de, 0x06c: 0x00080000, 0x054: 0x58c10095, 0x060: 0x04100001,
                 0x1c0: 0x11111111, 0x1c4: 0x11111111, 0x1c8: 0x11111111, 0x1cc: 0x00001111, 0x1e0: 0x000a5555,
                 0x1e4: 0x3f140000, 0x1ec: 0x00000bbf, 0x1f0: 0x555547ec},
         "lcdc": {0x074: 0x000260ff, 0x060: 0x03000204, 0x064: 0x00033001, 0x068: 0x03020100, 0x06c: 0x00033004,
                  0x004: 0x03600081}}
dtbs = {}
for img in imgs.split():
    p = os.path.join(out, img)
    if not os.path.exists(p):
        p += ".oversize"
    d = rd(p)
    magic, start, end = struct.unpack_from("<III", d, 0x24)
    n = end - start
    name = dtsname + ("-mcutx" if img.endswith("mcutx") else "")
    dtbp = os.path.join(out, name + ".dtb")
    dtbs[img] = dtbp
    say(magic == 0x016f2818, "%s: zImage magic %#x" % (img, magic))
    say(len(d) <= limit, "%s: size %d bytes <= %d (%#x), %d to spare" % (img, len(d), limit, limit, limit - len(d)))
    say(len(d) <= 0x400000, "%s: within the 4 MiB kernel partition" % img)
    say(d[:n] == zproper, "%s: zImage proper is the build's arch/arm/boot/zImage" % img)
    say(d[n:n + 4] == b"\xd0\x0d\xfe\xed" and d[n:] == rd(dtbp), "%s: appended device tree is %s.dtb (%d bytes)" % (img, name, len(d) - n))
    say(fdt(dtbp, "/", "p2000,zimage-sha256") == zs, "%s: p2000,zimage-sha256 = SHA-256 of the zImage proper (%s)" % (img, zs[:16]))
    say(fdt(dtbp, "/", "p2000,modules-sha256") == ms, "%s: p2000,modules-sha256 = SHA-256 of %s (%s)" % (img, modimg, ms[:16]))
    if nand:
        say(fdt(dtbp, "/nand-controller@ec000000", "compatible") == "arkmicro,ark-nand-ro" and
            fdt(dtbp, "/nand-controller@ec000000", "reg", "x") == "ec000000 1000" and
            subprocess.run(["fdtget", "-l", dtbp, "/nand-controller@ec000000"], capture_output=True, text=True).stdout.split() == [] and
            fdt(dtbp, "/nand-controller@ec000000", "nand-on-flash-bbt") is None,
            "%s: nand-controller@ec000000 (arkmicro,ark-nand-ro, 4 KiB), no child or flash-BBT property" % img)
        say(fdt(dtbp, "/", "p2000,kernel-id") == open(os.path.join(out, "p2000-kernel-id")).read().strip(),
            "%s: p2000,kernel-id = this build's kernel id" % img)
        say(len(re.findall(r'compatible = "arkmicro,ark-nand-ro"', open(os.path.join(out, name + ".decompiled.dts")).read())) == 1,
            "%s: exactly one NAND controller node" % img)
    tail = d[-65536:].replace(b"\0", b"\n").decode("latin1")
    say(zs in tail and ms in tail, "%s: both ids findable in the last 64 KiB (stick hygiene, make-stick.sh)" % img)
    t = open(os.path.join(out, name + ".decompiled.dts")).read()
    say(fdt(dtbp, "/coldboot", "compatible") == "p2000,ark1668-coldboot" and
        subprocess.run(["fdtget", "-l", dtbp, "/coldboot"], capture_output=True, text=True).stdout.split() == ["sys", "uart2", "lcdc", "gpio"] and
        fdt(dtbp, "/coldboot", "p2000,dry-run") is None,
        "%s: /coldboot with sys, uart2, lcdc, gpio in that order, not a dry run" % img)
    fbs = re.findall(r"framebuffer@([0-9a-f]+) \{(.*?)\n\t\};", t, re.S)
    say(len(re.findall(r'"simple-framebuffer"', t)) == 1 and len(fbs) == 1 and fbs[0][0] == "b658000" and "reg = <0xb658000 0x258000>;" in fbs[0][1],
        "%s: exactly one simple-framebuffer (the hidden console), at 0x0B658000 (0x258000 bytes)" % img)
    # The boot splash (research/boot-branding.md): branding/splash.oms, drawn into the
    # first half (where OSD1 points), the console flip to the second half on OSD1's
    # address register, a 60 s deadline; the old stripe is gone.
    oms = rd(os.path.join(k612, "branding", "splash.oms"))
    pimg = subprocess.run(["fdtget", "-t", "bx", dtbp, "/coldboot", "p2000,splash-image"], capture_output=True, text=True).stdout.split()
    say(bytes(int(b, 16) for b in pimg) == oms and oms[:4] == b"OMS1" and struct.unpack_from("<HH", oms, 4) == (1280, 480) and len(oms) <= 32768,
        "%s: /coldboot p2000,splash-image = branding/splash.oms (OMS1 1280x480, %d bytes, sha256 %s)" % (img, len(oms), hashlib.sha256(oms).hexdigest()[:16]))
    say(fdt(dtbp, "/coldboot", "p2000,splash", "x") == "b400000 500 1e0 1400" and fdt(dtbp, "/coldboot", "p2000,splash-console", "x") == "b658000 e0500080" and
        fdt(dtbp, "/coldboot", "p2000,splash-timeout-ms", "u") == "60000" and fdt(dtbp, "/coldboot", "p2000,stripe") is None,
        "%s: splash at 0x0B400000 1280x480/5120, console 0x0B658000 via OSD1 address 0xE0500080, 60 s deadline, no stripe" % img)
    lw = [int(v, 16) for v in (fdt(dtbp, "/coldboot/lcdc", "p2000,rmw", "x") or "").split()]
    say((0x80, 0xffffffff, 0x0b400000) in list(zip(lw[0::3], lw[1::3], lw[2::3])),
        "%s: the lcdc block points OSD1 at the splash buffer (0x0B400000)" % img)
    # The PL310 as stock 3.4 sets it (research/l2-cache-cold-boot.md). Expected on the first
    # cold boot: "L2C-310 I prefetch enabled, offset 1 lines", "dynamic clock gating enabled,
    # standby mode enabled", "AUX_CTRL 0x26020000" (0x2e020000 after kboot: bit 27, non-secure
    # interrupt access, is stock's and has no device-tree property; no effect on speed).
    l2 = "/cache-controller@70000000"
    say(fdt(dtbp, l2, "compatible") == "arm,pl310-cache" and fdt(dtbp, l2, "prefetch-instr", "x") == "1" and
        fdt(dtbp, l2, "prefetch-data", "x") == "0" and fdt(dtbp, l2, "arm,prefetch-offset", "x") == "0" and
        fdt(dtbp, l2, "arm,tag-latency", "x") == "1 1 1" and fdt(dtbp, l2, "arm,data-latency", "x") == "1 1 1" and
        fdt(dtbp, l2, "arm,dynamic-clock-gating", "x") == "1" and fdt(dtbp, l2, "arm,standby-mode", "x") == "1" and
        fdt(dtbp, l2, "arm,double-linefill") is None and fdt(dtbp, l2, "arm,early-bresp-disable") is None,
        "%s: L2 (PL310) as stock: I prefetch on, D prefetch off, offset 0, tag/data latency 1/1/1, clock gating and standby on" % img)
    say(fdt(dtbp, "/watchdog@e4b00000", "compatible") == "arkmicro,ark-wdt", "%s: watchdog@e4b00000 for ark-restart" % img)
    say(fdt(dtbp, "/memory@0", "reg", "x") == "0 b400000", "%s: memory 0..0x0B400000 (180 MiB)" % img)
    say(fdt(dtbp, "/chosen", "bootargs") == cmdline, "%s: /chosen/bootargs documents the forced command line" % img)
    say(fdt(dtbp, "/coldboot/uart2", "p2000,require", "x") == "e4900044 ffffffff ffffffff e4900048 ffffffff ffffffff e490004c ffffffff ffffffff e4900050 ffffffff ffffffff e4900074 ffffffff ffffffff e4900078 fffffffb fffffffb"
        and fdt(dtbp, "/coldboot/lcdc", "p2000,require", "x") == "e4900050 10 10",
        "%s: uart2 touched only with every clock gate open and reset released, lcdc only with the LCD gate open" % img)
    for blk, stock in STOCK.items():
        w = [int(v, 16) for v in (fdt(dtbp, "/coldboot/" + blk, "p2000,rmw", "x") or "").split()]
        bad = [(o, m, v) for o, m, v in zip(w[0::3], w[1::3], w[2::3]) if o in stock and (stock[o] & ~m | v) != stock[o]]
        unk = sorted(set("%#x" % o for o in w[0::3] if o not in stock))
        say(len(w) % 3 == 0 and w and not bad, "%s: every %s fixup with a recorded stock value is a no-op on it%s%s"
            % (img, blk, " (NOT: %s)" % ["%#x" % b[0] for b in bad] if bad else "",
               "; no stock value recorded for %s" % ", ".join(unk) if unk else ""))
    rmw = fdt(dtbp, "/coldboot/uart2", "p2000,rmw", "x").split()
    rxonly = fdt(dtbp, "/serial@e8000000", "p2000,rx-only") is not None
    txgate = fdt(dtbp, "/serial@e8000000", "p2000,tx-gate") is not None
    # The transmit gate (research/mcu-ready-and-restart.md section 8): rx-only in
    # every tree; p2000,tx-gate only in the mcutx trees, and on no other node.
    say(rxonly, "%s: MCU UART keeps p2000,rx-only" % img)
    say(t.count("p2000,tx-gate") == (1 if img.endswith("mcutx") else 0),
        "%s: p2000,tx-gate %s" % (img, "on serial@e8000000 only" if img.endswith("mcutx") else "nowhere"))
    if img.endswith("mcutx"):
        say(rxonly and txgate and rmw[-3:] == ["30", "ffffffff", "301"],
            "%s: MCU UART gated (p2000,rx-only and p2000,tx-gate, control 0x301)" % img)
        ti = open(os.path.join(out, dtsname + ".decompiled.dts")).read().split("\n")
        tm = t.split("\n")
        only_i = sorted(set(ti) - set(tm)); only_m = sorted(set(tm) - set(ti))
        say(len(tm) == len(ti) + 1 and len(only_i) == 2 and len(only_m) == 3 and any(l.strip() == "p2000,tx-gate;" for l in only_m)
            and all(("model" in l or "p2000,rmw" in l) for l in only_i) and any("0x301>;" in l for l in only_m)
            and all(("model" in l or "p2000,rmw" in l or l.strip() == "p2000,tx-gate;") for l in only_m),
            "%s: device tree = the install one plus p2000,tx-gate, uart2 control 0x301 and the model name" % img)
    else:
        say(rxonly and not txgate and rmw[-3:] == ["30", "ffffffff", "201"], "%s: MCU UART receive-only (p2000,rx-only, no gate, control 0x201)" % img)
img0 = imgs.split()[0]
d = rd(os.path.join(out, img0) if os.path.exists(os.path.join(out, img0)) else os.path.join(out, img0 + ".oversize"))
n = struct.unpack_from("<III", d, 0x24)[2] - struct.unpack_from("<III", d, 0x24)[1]
dtb = d[n:]

# initramfs cpio
cpio = rd(os.path.join(O, "usr/initramfs_data.cpio"))
files, kinds, i, dirs, orphans = {}, {}, 0, set(), []
while i + 110 <= len(cpio):
    h = cpio[i:i + 110]
    if h[:6] != b"070701":
        break
    mode = int(h[14:22], 16); size = int(h[54:62], 16); nsz = int(h[94:102], 16)
    name = cpio[i + 110:i + 110 + nsz - 1].decode()
    j = (i + 110 + nsz + 3) & ~3
    if name == "TRAILER!!!":
        break
    # The kernel unpacks in order and never creates a missing parent: an entry
    # before its directory is dropped (2026-11-24, research/autostart.md).
    parent = name.rsplit("/", 1)[0] if "/" in name else ""
    if parent and parent not in dirs:
        orphans.append(name)
    kinds[name] = mode & 0o170000
    if mode & 0o170000 == 0o040000:
        dirs.add(name)
    if mode & 0o170000 == 0o100000:
        files[name] = cpio[j:j + size]
    i = (j + size + 3) & ~3
say(not orphans, "every initramfs entry follows its parent directory%s" % (" (dropped at unpack: %s)" % ", ".join(orphans[:8]) if orphans else ""))
say(kinds.get("dev/console") == 0o020000, "initramfs has /dev/console")
pinit = os.path.join(tempfile.mkdtemp(), "init")
r = subprocess.run(["patch", "-s", "-o", pinit, os.path.join(k612, "initramfs/init"), os.path.join(k612, "install/init.patch")], capture_output=True)
if nand:
    r2 = subprocess.run(["patch", "-s", "-o", pinit + "-nand", pinit, os.path.join(k612, "install/init-nand.patch")], capture_output=True)
    say(r.returncode == 0 and r2.returncode == 0 and files.get("init") == rd(pinit + "-nand"),
        "initramfs /init is initramfs/init + install/init.patch + install/init-nand.patch")
    extra = (("bin/p2000-autostart", "install/p2000-autostart-nand"), ("lib/p2000/p2000-autostart-install.sh", "install/p2000-autostart"),
             ("lib/p2000/nand-root.sh", "install/nand-root.sh"), ("lib/p2000/flash-carry.sh", "install/flash-carry.sh"),
             ("lib/p2000/diag.sh", "install/diag.sh"), ("lib/p2000/wifi-watch.sh", "install/wifi-watch.sh"),
             ("bin/p2000-state", "install/p2000-state"), ("lib/p2000/addon-root.sh", "install/addon-root.sh"),
             ("bin/p2000-ssh", "install/p2000-ssh"), ("lib/p2000/bootlog.sh", "install/bootlog.sh"),
             ("bin/p2000-bootlog", "install/p2000-bootlog"), ("bin/p2000-wifi-country", "install/p2000-wifi-country"))
else:
    say(r.returncode == 0 and files.get("init") == rd(pinit), "initramfs /init is initramfs/init + install/init.patch")
    extra = (("bin/p2000-autostart", "install/p2000-autostart"),)
for f, src in extra + (("lib/p2000/stick-hygiene.sh", "install/stick-hygiene.sh"),
               ("lib/p2000/p2000-autostart.sh", "initramfs/p2000-autostart"), ("bin/p2000-root", "initramfs/p2000-root"),
               ("bin/hostapd", "install/hostapd-wait"),
               ("lib/p2000/carplay-outer.sh", "rootfs/outer/carplay-outer.sh"), ("lib/p2000/carplay-config.sh", "rootfs/outer/carplay-config.sh")):
    say(files.get(f) == rd(os.path.join(k612, src)), "initramfs /%s is %s" % (f, src))
for f in ("bin/busybox", "bin/p2000-mculisten", "etc/passwd", "etc/group", "lib/firmware/regulatory.db", "lib/firmware/regulatory.db.p7s"):
    say(len(files.get(f, b"")) > 0, "initramfs has /%s" % f)
say(hashlib.sha256(files.get("lib/firmware/rtw88/rtw8821c_fw.bin", b"")).hexdigest() == "2ef409bc418549fcf294061dd0cae1fc22fd9da79b60524950b25de18732f3f0",
    "initramfs has the Wi-Fi firmware (rtw88 is built in and loads it at boot)")
say(not any(n.startswith("lib/firmware/rtl_bt") for n in kinds), "no Bluetooth firmware in the initramfs (it is in %s)" % modimg)
if nand:
    # No program in the initramfs that writes a flash format (BusyBox applets).
    bbp = tempfile.mkdtemp() + "/busybox"; open(bbp, "wb").write(files.get("bin/busybox", b"")); os.chmod(bbp, 0o755)
    r = subprocess.run([bbp, "--list"], capture_output=True, text=True)
    apps = set(r.stdout.split())
    writers = {"nandwrite", "nanddump", "flash_erase", "flash_eraseall", "flashcp", "flash_lock", "flash_unlock", "ubiformat", "ubimkvol",
               "ubirmvol", "ubirsvol", "ubiupdatevol", "ubiattach", "ubidetach", "mtd_debug"}
    say(r.returncode == 0 and len(apps) > 100 and not (apps & writers),
        "nand: BusyBox has no MTD/UBI writing applet (%d applets; ubirename is there and ends in EROFS, eba.c:1202)" % len(apps)
        if r.returncode == 0 else "nand: BusyBox --list could not run here")
    say("ubirename" in apps or r.returncode != 0, "nand: BusyBox applet list as expected")
    # The flash state's tool (nand/p2000-statefs.c): static ARM, no interpreter, small.
    sf = files.get("bin/p2000-statefs", b"")
    say(sf[:4] == b"\x7fELF" and sf[18:20] == b"\x28\x00" and b"/lib/ld-linux" not in sf and 0 < len(sf) <= 65536,
        "nand: initramfs /bin/p2000-statefs is a static ARM binary (%d bytes)" % len(sf))
    # The addon tool (ota/p2000-ota.c, Monocypher): static ARM, small.
    so = files.get("bin/p2000-ota", b"")
    say(so[:4] == b"\x7fELF" and so[18:20] == b"\x28\x00" and b"/lib/ld-linux" not in so and 0 < len(so) <= 65536,
        "nand: initramfs /bin/p2000-ota is a static ARM binary (%d bytes)" % len(so))
    # The host key tool (install/p2000-sshkey.c, Monocypher): static ARM, small.
    sk = files.get("bin/p2000-sshkey", b"")
    say(sk[:4] == b"\x7fELF" and sk[18:20] == b"\x28\x00" and b"/lib/ld-linux" not in sk and 0 < len(sk) <= 32768,
        "nand: initramfs /bin/p2000-sshkey is a static ARM binary (%d bytes)" % len(sk))
    # The MCU listener, nolibc (inner.sh): the build's own binary, static ARM, small.
    sm = files.get("bin/p2000-mculisten", b"")
    say(sm == rd(os.path.join(O, "p2000-initramfs/p2000-mculisten")) and sm[:4] == b"\x7fELF" and sm[18:20] == b"\x28\x00" and
        b"/lib/ld-linux" not in sm and b"GLIBC" not in sm and 0 < len(sm) <= 32768,
        "nand: initramfs /bin/p2000-mculisten is this build's nolibc static ARM binary (%d bytes)" % len(sm))
say(not any(re.search(r"(test|modlist)\.sh$|quiet-test|autostart-test", n) for n in kinds), "initramfs carries no test harness or build helper")
kid = rd(os.path.join(out, "p2000-kernel-id"))
say(files.get("etc/p2000-kernel-id") == kid and re.fullmatch(rb"[0-9a-f]{64}\n", kid) is not None, "initramfs /etc/p2000-kernel-id = %s" % kid.decode().strip()[:16])
groups = ("bt", "i2c", "audio", "media")
for g in groups:
    p = "lib/modules/p2000/%s/" % g
    mine = sorted(n[len(p):] for n in files if n.startswith(p))
    say(mine == ["SHA256SUMS", "load-order.txt"] and files[p + "load-order.txt"] == rd(os.path.join(out, "modules", g, "load-order.txt"))
        and files[p + "SHA256SUMS"] == rd(os.path.join(out, "modules", g, "SHA256SUMS")),
        "initramfs group %s: load order and SHA256SUMS only (no .ko)" % g)
xorder = rd(os.path.join(out, "modules/extra/load-order.txt")).decode().split()
xp = "lib/modules/p2000/extra/"
xin = sorted(n[len(xp):] for n in files if n.startswith(xp))
say(xin == (sorted(xorder + ["SHA256SUMS", "load-order.txt"]) if xorder else []) and
    all(files[xp + m] == rd(os.path.join(out, "modules/extra", m)) for m in xorder),
    "initramfs extra group: %s" % (", ".join(xorder) if xorder else "none (no extra-modules.txt entries)"))
say(not any(n.endswith(".ko") and not n.startswith(xp) for n in files), "no other .ko in the initramfs")
# chain: cpio -> initramfs_inc_data -> Image -> piggy_data (xz) -> zImage
inc = rd(os.path.join(O, "usr/initramfs_inc_data"))
if inc[:2] == b"\x1f\x8b":
    say(zlib.decompressobj(31).decompress(inc) == cpio, "usr/initramfs_inc_data is the gzip of that cpio (%d bytes)" % len(inc))
else:
    say(inc == cpio, "usr/initramfs_inc_data is that cpio, uncompressed (%d bytes)" % len(inc))
image = rd(os.path.join(O, "arch/arm/boot/Image"))
say(image.find(inc) >= 0, "arch/arm/boot/Image contains that initramfs")
piggy = rd(os.path.join(O, "arch/arm/boot/compressed/piggy_data"))
say(lzma.LZMADecompressor(format=lzma.FORMAT_XZ).decompress(piggy) == image, "piggy_data (xz) unpacks to that Image")
say(d.find(piggy) >= 0, "zImage carries that piggy_data")
# NAND kernel with install/nand-builtin.fragment: the pinned RTL8761B files are in the Image
# (EXTRA_FIRMWARE; hci_uart's setup runs at boot, before any root file system).
if nand and os.path.exists(os.path.join(k612, "install", "nand-builtin.fragment")):
    for f, h in (("rtl8761b_fw.bin", "4c50dac2714bad1a75944d1b770304fa3fbf84cd898942489c7eb2ef497ad53b"),
                 ("rtl8761b_config.bin", "6ddeb15f23588053e00cb08d25588bd7cf98d60fa93d9478efcef4ae8064a7ac")):
        fp = os.path.join(O, "p2000-fw", "rtl_bt", f)
        fb = rd(fp) if os.path.exists(fp) else b""
        say(hashlib.sha256(fb).hexdigest() == h and image.find(fb) >= 0,
            "nand: built-in firmware rtl_bt/%s (pinned hash, %d bytes) is in the Image" % (f, len(fb)))
if nand:
    # ark_addon_decide is static with one caller and is inlined (no symbol): the split code is proved
    # by its probe message in the Image (the format string of the dev_info in ark_nfc_probe).
    say(image.find(b"rootfs split: rootfs (mtd6) 688 blocks") >= 0,
        "nand: the rootfs split code (ark_addon_decide, inlined) is in the Image: its probe message is present")
print("ok: sizes: " + img0 + " %d = decompressor %d + piggy_data %d + device tree %d; initramfs cpio %d, %d in the Image; Image %d"
      % (len(d), n - len(piggy), len(piggy), len(dtb), len(cpio), len(inc), len(image)))

# p2000-modules.sqsh
tmp = tempfile.mkdtemp()
sq = os.path.join(out, modimg)
r = subprocess.run(["unsquashfs", "-no-progress", "-d", os.path.join(tmp, "x"), sq], capture_output=True, text=True)
say(r.returncode == 0, "%s unpacks" % modimg)
info = subprocess.run(["unsquashfs", "-s", sq], capture_output=True, text=True).stdout
say("Compression lz4" in info and "Block size 65536" in info, "p2000-modules.sqsh: lz4, 64 KiB blocks")
x = os.path.join(tmp, "x")
have = sorted(os.path.relpath(os.path.join(a, f), x) for a, _, fs in os.walk(x) for f in fs)
want = ["p2000-kernel-id", "firmware/rtl_bt/rtl8761b_config.bin", "firmware/rtl_bt/rtl8761b_fw.bin", "bin/hostapd", "bin/p2000-mcu-ready", "bin/openp2000-dsp"]
order = []
for g in groups:
    names = rd(os.path.join(out, "modules", g, "load-order.txt")).decode().split()
    want += ["%s/%s" % (g, m) for m in names + ["load-order.txt", "SHA256SUMS"]]
    same = all(rd(os.path.join(x, g, m)) == rd(os.path.join(out, "modules", g, m)) for m in names + ["load-order.txt", "SHA256SUMS"])
    sums = sorted(l for l in rd(os.path.join(x, g, "SHA256SUMS")).decode().split("\n") if l)
    real = sorted("%s  %s" % (hashlib.sha256(rd(os.path.join(x, g, m))).hexdigest(), m) for m in names)
    size = sum(len(rd(os.path.join(x, g, m))) for m in names)
    say(same and sums == real, "p2000-modules.sqsh group %s: %d modules, %d bytes, identical to modules/%s, SHA256SUMS right" % (g, len(names), size, g))
    order += [(g, m) for m in names]
# ELF32 little-endian ARM (e_machine 40), no program interpreter (static)
def static_arm(b):
    return b[:4] == b"\x7fELF" and b[4] == 1 and struct.unpack_from("<H", b, 18)[0] == 40 and \
        not any(struct.unpack_from("<I", b, struct.unpack_from("<I", b, 28)[0] + k * struct.unpack_from("<H", b, 42)[0])[0] == 3
                for k in range(struct.unpack_from("<H", b, 44)[0]))
hp = os.path.join(x, "bin/hostapd")
hb = rd(hp)
say(hb == rd(os.path.join(O, "p2000-initramfs/hostapd")) and os.access(hp, os.X_OK) and static_arm(hb),
    "p2000-modules.sqsh bin/hostapd: the spike's static ARM hostapd (%d bytes), executable" % len(hb))
mp = os.path.join(x, "bin/p2000-mcu-ready")
say(os.path.exists(mp) and os.access(mp, os.X_OK) and static_arm(rd(mp)),
    "p2000-modules.sqsh bin/p2000-mcu-ready: static ARM, executable (%d bytes)" % (len(rd(mp)) if os.path.exists(mp) else 0))
dp = os.path.join(x, "bin/openp2000-dsp")
say(os.path.exists(dp) and os.access(dp, os.X_OK) and static_arm(rd(dp)),
    "p2000-modules.sqsh bin/openp2000-dsp: static ARM, executable (%d bytes)" % (len(rd(dp)) if os.path.exists(dp) else 0))
say(sorted(want) == have, "p2000-modules.sqsh holds exactly the four groups, the Bluetooth firmware, hostapd, p2000-mcu-ready, openp2000-dsp and the id%s"
    % ("" if sorted(want) == have else " (extra: %s; missing: %s)" % (sorted(set(have) - set(want)), sorted(set(want) - set(have)))))
say(rd(os.path.join(x, "p2000-kernel-id")) == kid, "%s id = the initramfs id" % modimg)
if nand:
    # The root image's copy: usr/lib/p2000-kmod/<id>/ with exactly the same files.
    tp = os.path.join(out, "p2000-kmod-nand.tar")
    pre = "usr/lib/p2000-kmod/%s/" % kid.decode().strip()
    with tarfile.open(tp) as t:
        mem = t.getmembers()
        tf = {m.name[len(pre):]: t.extractfile(m).read() for m in mem if m.isfile() and m.name.startswith(pre)}
        okn = all(m.name == pre.rstrip("/") or m.name.startswith(pre) for m in mem) and all(m.isfile() or m.isdir() for m in mem)
        okm = all(m.uid == 0 and m.gid == 0 and m.mtime == 0 for m in mem)
        exe = {m.name[len(pre):] for m in mem if m.isfile() and m.mode & 0o111}
    say(okn and okm and sorted(tf) == have and all(tf[f] == rd(os.path.join(x, f)) for f in have) and exe == {"bin/hostapd", "bin/p2000-mcu-ready", "bin/openp2000-dsp"},
        "nand: p2000-kmod-nand.tar = %s + exactly the files of %s (root:root, time 0, three executables)" % (pre, modimg))
for f, h in (("rtl8761b_fw.bin", "4c50dac2714bad1a75944d1b770304fa3fbf84cd898942489c7eb2ef497ad53b"),
             ("rtl8761b_config.bin", "6ddeb15f23588053e00cb08d25588bd7cf98d60fa93d9478efcef4ae8064a7ac")):
    say(hashlib.sha256(rd(os.path.join(x, "firmware/rtl_bt", f))).hexdigest() == h, "Bluetooth firmware %s (pinned hash) at firmware/rtl_bt/" % f)
# vermagic and load order across the groups (bt, i2c, audio, media, as the autostart loads them)
loaded = set()
for g, m in order + [("extra", m) for m in xorder]:
    p = os.path.join(out, "modules", g, m)
    v = subprocess.run(["modinfo", "-F", "vermagic", p], capture_output=True, text=True).stdout.strip()
    deps = [s.replace("-", "_") for s in subprocess.run(["modinfo", "-F", "depends", p], capture_output=True, text=True).stdout.strip().split(",") if s]
    name = subprocess.run(["modinfo", "-F", "name", p], capture_output=True, text=True).stdout.strip().replace("-", "_")
    miss = [s for s in deps if s not in loaded]
    if v != vm or miss:
        say(False, "%s/%s: vermagic '%s', dependencies not loaded before it: %s" % (g, m, v, miss))
    loaded.add(name)
say(True, "%d modules: vermagic '%s', each one's dependencies loaded before it" % (len(order) + len(xorder), vm))
sys.exit(0 if good else 1)
PY

# ---- init and autostart: shared tests, install init, install steps -------------------
INIT="$K612/initramfs/init"
sh -n "$INIT" && sh -n "$K612/initramfs/p2000-autostart" && sh -n "$K612/install/p2000-autostart" && sh -n "$K612/install/hostapd-wait" &&
  sh -n "$K612/install/stick-hygiene.sh" && ok "init, the shared and the install autostart, hostapd-wait, stick-hygiene parse" || bad "syntax error"
t=$(sh "$K612/initramfs/autostart-test.sh" "$K612/initramfs" 2>&1); rc=$?
[ "$rc" = 0 ] && printf '%s\n' "$t" | grep -q "^ok: autostart: fresh unit" && ok "shared autostart offline checks pass" ||
  { printf '%s\n' "$t" | grep '^FAIL'; bad "shared autostart offline checks: $rc failed"; }
t=$(sh "$K612/install/init-test.sh" "$K612" 2>&1); rc=$?
printf '%s\n' "$t" | grep '^ok: \|^FAIL: '
[ "$rc" = 0 ] && printf '%s\n' "$t" | grep -q "^ok: install init: update hygiene" && ok "install init offline checks pass" || bad "install init offline checks: $rc failed"
t=$(sh "$K612/install/autostart-test.sh" "$K612" 2>&1); rc=$?
printf '%s\n' "$t" | grep '^ok: \|^FAIL: '
[ "$rc" = 0 ] && printf '%s\n' "$t" | grep -q "^ok: install: fresh unit" && ok "install autostart offline checks pass" || bad "install autostart offline checks: $rc failed"
if [ "$VARIANT" = nand ]; then
  sh -n "$K612/install/nand-root.sh" && sh -n "$K612/install/addon-root.sh" && sh -n "$K612/install/flash-carry.sh" && sh -n "$K612/install/p2000-autostart-nand" &&
    sh -n "$K612/install/p2000-state" && sh -n "$K612/install/diag.sh" && sh -n "$K612/install/wifi-watch.sh" && sh -n "$K612/install/p2000-ssh" &&
    sh -n "$K612/install/bootlog.sh" && sh -n "$K612/install/p2000-bootlog" && sh -n "$K612/install/p2000-wifi-country" &&
    ok "nand: nand-root.sh, flash-carry.sh, diag.sh, bootlog.sh, wifi-watch.sh, the NAND autostart, p2000-state, p2000-bootlog, p2000-ssh and p2000-wifi-country parse" || bad "nand: syntax error"
  t=$(sh "$K612/install/nand-test.sh" "$K612" 2>&1); rc=$?
  printf '%s\n' "$t" | grep '^ok: \|^FAIL: '
  [ "$rc" = 0 ] && printf '%s\n' "$t" | grep -q "^ok: nand: NAND root first" && printf '%s\n' "$t" | grep -q "^ok: nand: flash carry: cold start" &&
    printf '%s\n' "$t" | grep -q "^ok: nand: flash carry: none of the fake secrets" && ok "nand: NAND init, flash carry and autostart offline checks pass" ||
    bad "nand: NAND init and autostart offline checks: $rc failed"
  t=$(sh "$K612/install/wifi-country-test.sh" "$K612" 2>&1); rc=$?
  printf '%s\n' "$t" | grep '^ok: \|^FAIL: '
  [ "$rc" = 0 ] && printf '%s\n' "$t" | grep -q "^ok: 5 GHz only for AU, NZ, US" && printf '%s\n' "$t" | grep -q "^ok: the install and NAND kernels start in the worldwide domain 00" &&
    ok "nand: Wi-Fi country table and its use by the flash carry offline checks pass" || bad "nand: Wi-Fi country offline checks: $rc failed"
  t=$(sh "$K612/install/wifi-country-apply-test.sh" "$K612" 2>&1); rc=$?
  printf '%s\n' "$t" | grep '^ok: \|^FAIL: '
  [ "$rc" = 0 ] && printf '%s\n' "$t" | grep -q "^ok: apply: no phone on the Wi-Fi" && printf '%s\n' "$t" | grep -q "^ok: apply: a phone on the Wi-Fi: later" &&
    ok "nand: the setup's live Wi-Fi country switch (p2000-wifi-country) offline checks pass" || bad "nand: p2000-wifi-country offline checks: $rc failed"
  t=$(sh "$K612/install/wifi-test.sh" "$K612" 2>&1); rc=$?
  printf '%s\n' "$t" | grep '^ok: \|^FAIL: '
  [ "$rc" = 0 ] && printf '%s\n' "$t" | grep -q "^ok: wifi: good boot" && printf '%s\n' "$t" | grep -q "^ok: wifi: cap" &&
    printf '%s\n' "$t" | grep -q "^ok: diag: no planted secret" && ok "nand: Wi-Fi watcher and diagnostic record offline checks pass" ||
    bad "nand: Wi-Fi watcher and diagnostic record offline checks: $rc failed"
  t=$(sh "$K612/install/bootlog-test.sh" "$K612" 2>&1); rc=$?
  printf '%s\n' "$t" | grep '^ok: \|^FAIL: '
  [ "$rc" = 0 ] && printf '%s\n' "$t" | grep -q "^ok: bootlog: a healthy boot" && printf '%s\n' "$t" | grep -q "^ok: bootlog: no planted secret" &&
    ok "nand: boot history and failed-boot records (bootlog.sh, p2000-bootlog) offline checks pass" ||
    bad "nand: boot history and record offline checks: $rc failed"
  t=$(sh "$K612/install/ssh-access-test.sh" "$K612" 2>&1); rc=$?
  printf '%s\n' "$t" | grep '^ok: \|^FAIL: '
  [ "$rc" = 0 ] && printf '%s\n' "$t" | grep -q "^ok: ssh: a new unit: SSH off by default" && printf '%s\n' "$t" | grep -q "^ok: ssh: no password, hash or private key" &&
    ok "nand: SSH access (p2000-ssh, p2000-sshkey) offline checks pass" || bad "nand: SSH access offline checks: $rc failed"
fi
[ $fail -eq 0 ] && echo VERIFIED || echo "NOT VERIFIED"
