# USB stick hang on usb0 (MUSB, Linux 6.12.118): offline diagnosis

Date: 2026-11-22. Offline work only: no unit was touched. Nothing here has run
on hardware.

Labels: **[read]** = verified by reading source; **[built]** = verified by
compiling; **[inferred]** = reasoning, not proven.

Sources compared:

- Limcet 4.19 tree (`p2000-k419-src`, commit fee2b89e, `linux/Makefile` says
  4.19.192), `linux/drivers/usb/musb/*`, `ark1668.dtsi`, `ark1668_defconfig`.
- Pristine kernel.org **4.19.192** (the same SUBLEVEL as the vendor Makefile),
  downloaded from cdn.kernel.org; only `drivers/usb/musb` extracted.
- Pristine **6.12.118** from `p2000-k612-src` (extracted into a scratch
  directory, the volume's tree was not used).
- Ours: `k612/src/musb_ark.c`, `ark1668-p2000-spike.dts`, `inner.sh`, the
  built `build/k612/config`.

The two raw diffs are not kept in the repository; `musb-storage-hang/README.md`
says how to make them again from the public trees:

- `limcet-4.19-vs-4.19.192.diff`: every vendor change to the
  MUSB core (Kconfig, Makefile, musb_core.[ch], musb_host.[ch], musbhsdma.c,
  musb_regs.h, musb_gadget.c).
- `4.19.192-vs-6.12.118-host-dma.diff`: mainline evolution of
  musb_host.c and musbhsdma.c between the two releases.

## Summary

The 6.12 port runs the unmodified mainline host/DMA code. Limcet's 4.19 core
differs from upstream 4.19.192 in ways that matter for storage writes: it
never uses Inventra DMA **mode 1** for host TX (one packet per DMA, max 1 KiB
per channel), it keeps the other `TXCSR` bits when the PIO path queues a
packet, it falls back to PIO properly when an RX DMA cannot be programmed, and
it uses 4 DMA channels. Mainline 4.19 → 6.12 changed nothing relevant in these
paths. The best match for "transfer starts, never completes, no interrupts,
resets do not help" is that a multi-packet bulk OUT (any write of 1 KiB or
more: page writeback, FAT updates) goes through mode 1 and wedges. All reads
then queue behind it, and every SCSI retry resubmits the same write. The
earlier MUSB_PIO_ONLY result fits the second vendor change: a multi-kilobyte
write never reached the stick.

Changes made (compile-checked, not run):

- `patches/0006-usb-musb-host-ark1668-vendor-tx-rx.patch` (new): single-packet
  TX DMA, PIO TXCSR read-modify-write, RX DMA→PIO fallback, RX overflow clamp.
- `patches/0007-usb-musb-musbhsdma-ark1668-channels.patch` (new): 4 channels,
  max_len 0x400.
- `src/musb_ark.c`: the transceiver and GPIOs are now taken in the glue's
  probe, not in `ark_musb_init()`, so that `musb-hdrc` can be unbound and
  bound again. Before this, the second bind failed with -EBUSY on the GPIOs.
  The glue also logs HWVers, ConfigData, EPInfo and RAMInfo at init.
- `inner.sh` needs two lines (see "Build integration"). Not edited here.

## 1. Vendor changes to the MUSB core (Limcet 4.19 vs upstream 4.19.192)

Files with **no** change: `musb_dma.h`, `musb_io.h`, `musb_virthub.c`,
`musb_debugfs.c`, `musb_debug.h`, `musb_gadget_ep0.c`, `musb_trace.h` [read].
`musbhsdma.h` exists in the vendor tree but no `.c` file includes it, so it is
a leftover (upstream 4.19 merged it into musbhsdma.c) [read].

### musbhsdma.c (2 changes) [read]

| vendor line | change | purpose |
|---|---|---|
| 54 | `MUSB_HSDMA_CHANNELS 8 → 4` | The ARK DMA block evidently implements 4 channels. The DT comment `//dma_channels = <2>` agrees that the count is a hardware property. |
| 123 | `channel->max_len 0x100000 → 0x400` | Caps one DMA programming at 1 KiB. Only host TX uses max_len (mainline `musb_tx_dma_set_mode_mentor`, 6.12 musb_host.c:581). |

### musb_host.c (`NICHOLAS_ADD` blocks and others) [read]

DMA and CSR handling (**prime suspects**):

- **TX DMA one packet at a time** (vendor 883-903, 1511-1518): `musb_ep_program`
  passes `load_count` (≤ one packet / FIFO) to `musb_tx_dma_program` instead of
  `len`. `musb_host_tx` limits each further segment to `maxpacket` (or
  `max_packet_sz_tx` with bulk split). Because `length ≤ pkt_size`,
  `musb_tx_dma_set_mode_mentor` always picks **mode 0**. So the vendor never
  runs a multi-packet mode-1/AUTOSET TX.
- **PIO TX keeps TXCSR bits** (vendor 1586-1593): `musb_host_tx`'s PIO path
  writes `readw(TXCSR) | WZC | TXPKTRDY` instead of `WZC | TXPKTRDY`. The
  mainline write clears `TXCSR.MODE` (0x2000), `DMAENAB` and `FRCDATATOG`. The
  vendor also moved `MUSB_TXCSR_MODE` up among the other TXCSR bits in
  musb_regs.h, which is cosmetic.
- **RX DMA fallback** (vendor 2099-2110): if `musb_rx_dma_in_inventra_cppi41()`
  fails, `dma = NULL` so that the packet is unloaded by PIO. Mainline only
  prints "error: rx_dma failed". The local `dma` stays non-NULL, the
  `if (!dma)` PIO branch is skipped, and the packet stays in the FIFO with
  REQPKT clear. Nothing completes the URB and no interrupt follows.
- **RX length clamp** (vendor 1827-1831): `if (length > urb->transfer_buffer_length)
  length = ...` before `channel_program`. This stops the DMA from writing an
  over-long packet past the URB buffer.
- `musb_rx_reinit` (vendor 557-590): for a shared-FIFO endpoint that was last
  used for TX, it clears `MODE` separately and clears DMAENAB/AUTOSET before
  DMAMODE. It flushes the RX FIFO only for non-shared FIFOs. This only applies
  to hw_ep 3/4 (FIFO_RXTX in fifo mode 2).
- `musb_ep_program` RX (vendor 945-950): ORs `RXCSR_CLRDATATOG` when the toggle
  is 0. This is redundant with the `musb_h_flush_rxfifo(.., CLRDATATOG)` in
  `musb_rx_reinit`.
- `musb_ep_program` TX (vendor 862-875): an extra `musb_ep_select`, and
  TXINTERVAL is written before TXMAXP. No functional effect: the index is
  already selected [inferred].

NAK limit, error handling and timeouts:

- **Mass-storage NAK limit** (vendor 24, 2436-2462): when interface 0 is class
  0x08, `qh->intv_reg = UDISK_INTERVAL (0x10)`: a NAK limit of 2^15 µframes
  (about 4 s) on bulk RX and TX. Mainline uses 0, which disables the limit, so
  a device NAKing forever produces no interrupt.
- RX three-strikes (`H_ERROR`, vendor 1924-1955) on a "U disk": clears ERROR,
  flushes the FIFO, sets REQPKT again, keeps RXINTERVAL and returns
  `-ETIMEDOUT`. For other devices ("phone") it ignores the error and retries.
- RX NAK timeout / `DATAERROR` (vendor 1973-1992): clears REQPKT, then
  DATAERROR, flushes the FIFO and sets REQPKT again. Mainline only clears
  DATAERROR.
- TX three-strikes (vendor 1343-1360): sets TXPKTRDY again, `-ETIMEDOUT` for a
  U disk, ignored for a phone.
- RX/TX error paths write `qh->intv_reg` back instead of 0 into
  RXINTERVAL/TXINTERVAL. EP0 error path: NAKLIMIT0 = `qh->intv_reg`.
- `musb_schedule`: `best_diff 4096 → 8192`, an epnum < `MUSB_C_NUM_EPS` guard,
  and the bulk mux NAK timeout only for IN (`is_in && qh->dev`).
- `musb_start_urb`: guard `epnum >= MUSB_C_NUM_EPS`. `musb_h_tx_flush_fifo`:
  extra `dev_alert`. Two `rx_count > 512` alerts.
- `musb_dma_channel_release()` (vendor 714-739): releases every hw_ep's DMA
  channels. It is called on every CONNECT (musb_core.c 1152-1154).
- **Controller recovery**: `hc_driver.reset_usb_controller =
  musb_reset_usb_controller` arms a 3 s timer. That runs
  `musb_recovery_usb_proc`, which does `set_mode(PERIPHERAL)`, 1 s,
  `set_mode(OTG)`: a controller soft reset plus a VBUS power cycle, skipped
  while the port is enabled. The hook is a vendor usbcore extension, called
  from `hub_port_init()` failures. It does not exist in mainline.

### musb_core.c [read]

- Upstream's split `musb_handle_intr_*` helpers are `#if 0`'d and replaced by
  the older inline `musb_stage0_irq` body. That is mostly equivalent; CONNECT
  additionally releases all DMA channels.
- VBUSERROR, BABBLE or `devctl == 0x98` in A_HOST set `reset_mode = MUSB_OTG`.
  `musb_irq_work` then does a full PERIPHERAL→OTG reset (with the VBUS cycle).
- `irq_work` is scheduled with `schedule_work` instead of
  `schedule_delayed_work(…, 1000 ms)`.
- New `recovery_usb_work` and `musb_reset_timer` (see above).

### musb_core.h, musb_host.h, Kconfig, Makefile, musb_gadget.c [read]

New fields for the above, `musb_to_hcd()`, the glue's Kconfig/Makefile hooks,
`USB_INVENTRA_DMA` allowed for the ARK glue, and a gadget isochronous TXCSR
fix (not used by the host).

**FIFO tables, DMA address/count registers and their alignment rule
(`hwvers >= 0x720 && addr % 4`), interrupt order and the ISR itself are
unchanged** [read].

## 2. Our glue vs the vendor glue

| item | vendor (4.19) | ours (6.12) | matters? |
|---|---|---|---|
| quirks / DMA ops | `MUSB_INDEXED_EP \| MUSB_DMA_INVENTRA`, `musbhs_dma_controller_*`, fifo_mode 2 | same | no [read] |
| DMA interrupt | 2nd IRQ resource named "dma" (DT `interrupt-names`). The 4.19 **upstream** `musbhs_dma_controller_create` requests it itself (4.19 musbhsdma.c:427) | same, resource handed over by name | no: separate line in both [read] |
| ISR | `musb_readb` INTRRX/INTRTX/INTRUSB, `musb_interrupt`. VBUS-error workaround inside `if(0)` (dead). CPPI branch dead (no CPPI) | same minus the dead code | no [read] |
| `dma_off` | only feeds two `dev_warn`s in enable/disable | dropped | no [read] |
| OTG timer | armed only for OTG port mode (`is_otg_enabled`); host port: never | dropped | no [read] |
| enable mask | INTRRXE/INTRTXE = bits 1-4, INTRUSBE 0xf7 | same | no (see below) [read] |
| set_mode(HOST) | soft reset bit 5 of 0xE4900074, INTRUSBE 0xf4, DEVCTL 0x99, VBUS 0/10 ms/1, 300 ms | same | no [read] |
| child dma_mask | static u64 32-bit mask | `&coherent_dma_mask` = 32-bit | equivalent [read] |
| config | num_eps, ram_bits, multipoint from DT; `dma`/`dma_channels` `#if 0` | same values (6, 12, multipoint) | no [read] |
| GPIO/PHY lifetime | legacy `devm_gpio_request` on the parent in init | was the same (devm on the parent in init) → rebind -EBUSY | **fixed in this change** |

Interrupt masks [read]: `musb_start()` (6.12 musb_core.c:1183) calls
`musb_enable_interrupts()` (epmask = 0x1f for fifo mode 2: ep0-4), then
`musb_platform_enable()`, which overwrites INTRTXE/INTRRXE with 0x1e (bit 0,
EP0, clear). This lasts only until the CONNECT interrupt:
`musb_handle_intr_connect()` (musb_core.c:884-895) rewrites INTRTXE = epmask,
INTRRXE = epmask & ~1, INTRUSBE = 0xf7, as the vendor's inline CONNECT
handler did. `musb_ep_program()` also restores `musb->intrtxe` after every TX
setup (musb_host.c:729/836). With fifo mode 2, `nr_endpoints` = 5 (hw_ep 1-4).
No endpoint or EP0 interrupt is lost after connect, and the 4.19 glue behaved
the same way. Not a suspect.

dma_mask [read]: the child has no of_node, so `platform_dma_configure` does
nothing. It gets dma-direct with `dma_coherent = false`, so streaming
mappings do cache maintenance. `HCD_DMA` (6.12 musb_host.c, hc_driver flags)
maps URBs against `musb->controller` with the 32-bit mask. This is fine.

## 3. Mainline 4.19.192 → 6.12.118 in the paths that matter

[read, `4.19.192-vs-6.12.118-host-dma.diff`]

- musb_host.c: toggle save/restore moved behind `musb->io.get_toggle/set_toggle`
  (defaults are identical to 4.19's open-coded versions).
  `musb_advance_schedule` reloads `qh` after giveback. `musb_h_disable` clears
  `hw_ep->{in,out}_qh`. The RX three-strikes error now returns `-ESHUTDOWN`
  (was `-EPROTO`) and calls `musb_platform_clear_ep_rxintr` (a no-op without a
  glue hook). usb-storage maps both to `USB_STOR_XFER_ERROR` (6.12
  transport.c `interpret_urb_result`, default case), so the effect is the
  same. `HCD_DMA` flag added. **TX mode-1 logic, RX mode-0 logic, the
  "rx_dma failed" bug and the PIO TXCSR write are byte-identical to 4.19**.
- musbhsdma.c: the register defines moved to musb_dma.h, the irq handler
  became exported, the INTR read became `musb_clearb` (defaults to
  `musb_readb`, i.e. the same read-to-clear), and a `_noirq` constructor was
  added. Logic unchanged.
- musb_core.c: `musb_clearb/clearw` (default = read), `musb_set_host/peripheral`
  helpers (unused by us), quirk_retries refactor, `pm_runtime_resume_and_get`,
  sysfs via dev_groups. `use_dma` is unchanged (module param, 0644).
  `MUSB_PRESERVE_SESSION` exists in both and we do not set it in either.
- `musb_default_*` helpers: `ep_offset` indexed = 0x10+off, flat =
  0x100+0x10*ep+off, busctl = 0x80+8*ep, fifo = 0x20+4*ep. Same as 4.19.
- Runtime PM: our config has `CONFIG_PM` unset, so there is no autosuspend of
  musb, the root hub or the stick (`usbcore.autosuspend` is meaningless) [read].
- Init order (both releases): `musb_core_init()` (FIFO sizing,
  musb_core.c:2498) runs **before** `set_mode(MUSB_HOST)` (2536), whose
  sys-register soft reset therefore comes after FIFO programming. This is the
  same in 4.19 and the vendor kernel worked, so it is probably harmless. The
  plan below reads the FIFO registers to confirm it [inferred].

Conclusion of 3: no mainline change explains the regression. The difference is
Limcet's patches.

## 4. Ranked causes

### 1. Host TX DMA mode 1 (multi-packet, DMAMODE+AUTOSET) on bulk OUT [inferred, strongest]

How it happens (mainline, [read]): `musb_tx_dma_set_mode_mentor`
(musb_host.c:572-605) picks mode 1 whenever a TX segment is longer than one
packet and allows up to 1 MiB. A storage write is an exact multiple of 512,
so `dma_controller_irq` (musbhsdma.c:266) does nothing to TXCSR
(`actual_len % max_packet_sz == 0`). The URB then depends on `musb_host_tx`'s
mode-1 teardown (clear DMAENAB/DMAMODE, "DMA complete but FIFO not empty →
return") and on a later TX endpoint interrupt. If the ARK core does not raise
that interrupt, or does not send the last AUTOSET packet, nothing more
happens. That is the observed symptom: no mc and no dma interrupts, the SCSI
timeout fires after 30 s, abort, port reset, and the SCSI layer resubmits the
same WRITE, which hangs again. Every queued READ waits behind it (the CBW of a
read is a 31-byte mode-0 TX on the same endpoint).

Evidence:

- The vendor deliberately removed mode 1 for host TX and capped channels at
  1 KiB [read].
- What worked on 6.12 were single-sector writes (23-byte file, log lines that
  dirty one 512-byte buffer). Each of those is one packet, so mode 0.
  Large reads (squashfs superblock, 171 MB image mounted) never use TX mode 1
  [inferred from the read paths].
- The first failures came after a period of logging, when FAT metadata or a
  data writeback spans two or more sectors [inferred].
- The Wi-Fi controller survives hours of mode-1 TX. Most Wi-Fi URBs end in a
  short packet, for which `dma_controller_irq` sets TXPKTRDY itself and
  switches to mode 0. Exact 512-multiples (the storage case) are rare there
  [inferred].

Fix: 0006 parts 1-2 (single-packet mode-0 TX DMA, as in the vendor's
musb_host.c 883-903 and 1511-1518), and 0007's max_len 0x400 as a backstop.
Cost: one DMA and one TX interrupt per 512 bytes of OUT data. The vendor ran
the same scheme, and RX in mainline is already one packet per DMA.

### 2. PIO TX path clears TXCSR.MODE [inferred, strong]

How it happens (mainline musb_host.c:1457-1459, [read]): every PIO packet
after the first is queued with `writew(TXCSR, WZC | TXPKTRDY)`. That clears
MODE (and DMAENAB, FRCDATATOG). Mentor documents MODE as relevant only for
shared FIFOs, but the vendor changed this line to a read-modify-write.

Evidence: on 6.12 with MUSB_PIO_ONLY, tiny writes worked but a
multi-kilobyte write never reached the stick. The first packet goes through
`musb_h_tx_start()`, which is a read-modify-write; only the second and later
packets go through this line [read + inferred]. The earlier rtw88 "chip setup
-16" under PIO also involves multi-packet bulk OUT (firmware download)
[inferred]. With DMA this path runs only as the fallback, but it decides the
`use_dma=0` A/B test below.

Fix: 0006 part 3 (vendor musb_host.c 1586-1593).

### 3. RX DMA failure leaves the packet in the FIFO [read, conditional]

How it happens (mainline musb_host.c:1936-1941): after
`musb_rx_dma_in_inventra_cppi41()` fails, `dma` stays non-NULL, so the PIO
unload is skipped. The packet stays, REQPKT is clear, and no interrupt
follows. That matches the symptom. It triggers only when
`dma_channel_program` refuses, i.e. `hwvers >= 0x720` (RTL 1.800) and
`dma_addr % 4`. `musb_map_urb_for_dma` bounces unaligned linear buffers for
such cores, but `transfer_dma + actual_length` can still be unaligned. Look
for "error: rx_dma failed" in old logs.

Fix: 0006 part 5 (vendor 2106-2108), with a ratelimited warning.

### 4. RX DMA can overrun the URB buffer [read, latent]

How it happens (mainline musb_host.c:1645): `length = rx_count` (up to 512)
is DMAed at `transfer_dma + actual_length`, even when the URB has less room.
An example is the 13-byte CSW read into usb-storage's 64-byte `iobuf` while a
confused stick sends a 512-byte data packet. That silently corrupts kernel
memory and could cause any later misbehaviour.

Fix: 0006 part 4 clamps to the room left and reports `-EOVERFLOW`, as the PIO
path does. The vendor clamps to the URB length.

### 5. DMA channels 4-7 [inferred, weak for this case]

With one stick, mainline uses channels 0/1 (allocated per URB and released
when the endpoint queue empties, musb_host.c:330-346). It reaches channel 4+
only with five or more concurrently busy endpoint directions. Cheap to carry
(0007), and separate in case the rtw88 controller needs more than 4 channels.

### Not carried, and why

- Vendor NAK limit 0x10 for class-08 devices plus the RX/TX error re-arm:
  this changes behaviour on a NAKing device, not on a wedged controller, and
  its phone/U-disk split is ad hoc. Revisit if the hang persists after 0006
  and the trace shows a device that NAKs forever.
- Vendor controller recovery (VBUS cycle on `hub_port_init` failure): this
  needs a usbcore hook that mainline lacks. Here the port resets succeed, so
  the hook would not fire anyway.
- `musb_dma_channel_release` on CONNECT: mainline already releases channels
  per URB. It only matters for leaks.

## 5. Patches

> Superseded in part by section 8. 0006/0007 are now conditional on the
> per-controller quirk `MUSB_ARK_VENDOR_XFERS`. The snippets below show the
> first, unconditional version. The patch files hold the current one.

### Build integration (inner.sh, not edited)

Add after the `USB_INVENTRA_DMA` hook (after the `grep -q 'USB_MUSB_POLARFIRE_SOC || USB_MUSB_ARKMICRO$'` line):

```sh
# Limcet 4.19's MUSB host/DMA behaviour for the ARK1668 (research/musb-storage-hang.md).
(cd "$S" && git apply /k612/patches/0006-usb-musb-host-ark1668-vendor-tx-rx.patch) || { echo "0006 does not apply" >&2; exit 1; }
(cd "$S" && git apply /k612/patches/0007-usb-musb-musbhsdma-ark1668-channels.patch) || { echo "0007 does not apply" >&2; exit 1; }
```

Optional diagnostics in the config list (see 6): `USB_MON`.

### 0006 (musb_host.c)

```diff
@@ musb_ep_program
+		/*
+		 * ARK1668: one packet per DMA (mode 0), never a multi-packet
+		 * mode 1 transfer, as Limcet's 4.19 core did ("load_count"
+		 * instead of "len").
+		 */
 		if (dma_channel && musb_tx_dma_program(dma_controller,
-					hw_ep, qh, urb, offset, len))
+					hw_ep, qh, urb, offset, load_count))
 			load_count = 0;
@@ musb_host_tx, not done yet
 				length = urb->transfer_buffer_length - offset;
+				/* ARK1668: one packet per DMA, see musb_ep_program() */
+				if (can_bulk_split(musb, qh->type))
+					length = min_t(size_t, length,
+						       hw_ep->max_packet_sz_tx);
+				else
+					length = min_t(size_t, length,
+						       qh->maxpacket);
 				transfer_pending = true;
@@ musb_host_tx, PIO
+	tx_csr = musb_readw(epio, MUSB_TXCSR);
 	musb_writew(epio, MUSB_TXCSR,
-			MUSB_TXCSR_H_WZC_BITS | MUSB_TXCSR_TXPKTRDY);
+			tx_csr | MUSB_TXCSR_H_WZC_BITS | MUSB_TXCSR_TXPKTRDY);
@@ musb_rx_dma_in_inventra_cppi41
 		length = rx_count;
 		buf = urb->transfer_dma + urb->actual_length;
+		if (length > urb->transfer_buffer_length - urb->actual_length) {
+			length = urb->transfer_buffer_length - urb->actual_length;
+			if (urb->status == -EINPROGRESS)
+				urb->status = -EOVERFLOW;
+		}
@@ musb_host_rx
 				goto finish;
-			else
-				dev_err(musb->controller, "error: rx_dma failed\n");
+			dev_warn_ratelimited(musb->controller,
+					     "ep%d rx dma failed, using PIO\n", epnum);
+			dma = NULL;
```

(Full file with comments: `patches/0006-usb-musb-host-ark1668-vendor-tx-rx.patch`.)

### 0007 (musbhsdma.c)

```diff
-#define MUSB_HSDMA_CHANNELS		8
+/* ARK1668: 4 channels, as in Limcet's 4.19 core */
+#define MUSB_HSDMA_CHANNELS		4
-			channel->max_len = 0x100000;
+			/* ARK1668: 1 KiB, as in Limcet's 4.19 core */
+			channel->max_len = 0x400;
```

### musb_ark.c (in place)

The transceiver (`devm_usb_get_phy_by_phandle`) and the `pwr`/`id` GPIOs
moved from `ark_musb_init()` to `musb_ark_probe()`, stored in `struct
ark_glue`. `ark_musb_init()` sets `musb->xceiv = glue->phy` and logs `MUSB RTL
x.yyy (HWVers), ConfigData, EPInfo, RAMInfo`. These are read-only ID
registers; `musb_read_configdata` writes INDEX=0 before the core sets up any
endpoint. The bare 0x01/BIT(3) became `MUSB_POWER`/`MUSB_POWER_RESET`. The
GPIOs now go high/low at glue probe time instead of slightly later; the VBUS
cycle in `set_mode` is unchanged.

### Compile evidence [built]

A scratch docker volume `p2000-musb-scratch` held pristine 6.12.118 from the
`p2000-k612-src` tarball, plus the mach-arkmicro and musb hooks exactly as in
inner.sh and `build/k612/config` → `olddefconfig` (ARCH_ARKMICRO,
USB_MUSB_ARKMICRO, USB_INVENTRA_DMA, USB_MUSB_HOST = y). It was built with
image `p2000-k419:0.3` (arm-linux-gnueabihf-gcc 12.2.0), `ARCH=arm
CROSS_COMPILE=arm-linux-gnueabihf- make W=1 drivers/usb/musb/`:

- baseline (pristine core + the committed glue): 0 warnings;
- `git apply --check` + apply 0006 and 0007 cleanly, new glue: `musb_host.o`,
  `musbhsdma.o` and `musb_ark.o` rebuilt with **0 warnings**. A V=1 rebuild
  confirmed `-Wextra -Wmissing-declarations -Wmissing-prototypes` on all three.

Not done: a full zImage link and a run on the unit.

## 6. On-unit diagnostic plan (if the cause is still uncertain)

Never read these registers on a live controller (they **clear on read**):
INTRTX 0x02, INTRRX 0x04, INTRUSB 0x0A, DMA INTR 0x200, and the FIFOs
0x20-0x3C (a read pops data). Everything listed below is safe to read [read:
musb_regs.h, musbhsdma.c, the default clear-on-read `musb_clearb/w`].

**Do not `cat /sys/kernel/debug/usb/musb-hdrc.*/regdump` while the port is in
use.** Its "TxMaxPp/TxCSRp/RxMaxPp/RxCSR/RxCount" entries read the bare
offsets 0x00-0x08 from the controller base. That is
FADDR/POWER, **INTRTX**, **INTRRX**, INTRTXE, INTRRXE, not the endpoint CSRs
(musb_debugfs.c:26-31, 84-104). Reading it can swallow a pending endpoint
interrupt and cause exactly this hang. Its DMA_* lines are fine.

### A. Cheap evidence from the current build (no rebuild)

1. `dmesg | grep -iE "rx_dma failed|three-strikes|Could not flush|VBUS|Babble|musb"`.
   Any "rx_dma failed" points straight at cause 3.
2. At the moment of the hang:
   - `cat /sys/block/sda/inflight` shows reads and writes in flight. A write
     there supports cause 1.
   - `cat /sys/block/sda/stat` and `cat /sys/block/sda/device/{state,timeout,max_sectors}`.
3. `grep -E "musb|e01" /proc/interrupts`, twice, with `date` between, within
   one 30 s reset window. During a reset cycle the EP0 enumeration must raise
   mc interrupts (no "descriptor read" errors are logged), so a counter that
   stays static across a reset means the samples were taken between resets.
4. Registers via BusyBox `devmem` (`CONFIG_DEVMEM=y`, `STRICT_DEVMEM` unset in
   the built config, so the claimed region is readable). Base `B=0xE0100000`:

```sh
B=0xE0100000
r() { devmem $(($B + $1)) $2; }
echo POWER $(r 0x01 8) INTRTXE $(r 0x06 16) INTRRXE $(r 0x08 16) INTRUSBE $(r 0x0B 8) \
     FRAME $(r 0x0C 16) INDEX $(r 0x0E 8) DEVCTL $(r 0x60 8) HWVERS $(r 0x6C 16) \
     EPINFO $(r 0x78 8) RAMINFO $(r 0x79 8)
for c in 0 1 2 3 4 5 6 7; do          # DMA channel n: CNTL/ADDR/COUNT, safe to read
  echo DMA$c CNTL $(r $((0x204 + 16*c)) 16) ADDR $(r $((0x208 + 16*c)) 32) COUNT $(r $((0x20C + 16*c)) 32)
done
for e in 1 2 3 4; do                   # multipoint target address, RqPktCount
  echo EP$e TXFADDR $(r $((0x80 + 8*e)) 8) RXFADDR $(r $((0x84 + 8*e)) 8) RQPKTCOUNT $(r $((0x300 + 4*e)) 16)
done
```

   Indexed endpoint registers. Save INDEX, select, read, then restore:

```sh
old=$(r 0x0E 8)
for e in 0 1 2 3 4; do
  devmem $(($B + 0x0E)) 8 $e
  echo EP$e TXMAXP $(r 0x10 16) TXCSR $(r 0x12 16) RXMAXP $(r 0x14 16) RXCSR $(r 0x16 16) \
       RXCOUNT $(r 0x18 16) TXTYPE $(r 0x1A 8) TXINTV $(r 0x1B 8) RXTYPE $(r 0x1C 8) \
       RXINTV $(r 0x1D 8) TXFIFOSZ $(r 0x62 8) RXFIFOSZ $(r 0x63 8) TXFIFOADD $(r 0x64 16) RXFIFOADD $(r 0x66 16)
done
devmem $(($B + 0x0E)) 8 $old
```

   Writing INDEX is the only write. It is safe on this kernel: SMP is off and
   every driver access to the indexed window runs under `musb->lock` with
   IRQs off and selects its endpoint first, so a userspace store cannot land
   inside such a sequence. Restore the old value anyway [read + inferred].
   As a write-free alternative, the flat registers `0x100 + 0x10*e + off`
   (e.g. TXCSR of ep2 at 0x122) can be used once a comparison against the
   indexed values for the currently selected ep shows that the ARK implements
   them [inferred: Mentor provides both, the vendor used indexed].

   How to read the result. The stick normally sits on hw_ep 2 (fifo mode 2:
   ep1 is the reserved bulk_ep, ep2 has 512-byte TX/RX FIFOs).
   - TXCSR with DMAENAB|DMAMODE|AUTOSET (0x1400/0x9400) set, or TXPKTRDY or
     FIFONOTEMPTY (0x0003) stuck, plus a channel with CNTL bit 0 set and
     transmit bit 1 set, a non-zero COUNT, or an ADDR short of its end →
     cause 1.
   - RXCSR with RXPKTRDY (0x0001) and no REQPKT (0x0020) → cause 3.
   - RXCSR REQPKT set, no DMAENAB, RXCOUNT 0, the FRAME counter advancing →
     the device NAKs (a device-side wedge).
   - FIFOSZ/FIFOADD differing from what `fifo_setup()` programs (ep1-2 TX
     and RX: 512 B → FIFOSZ 0x06; ep3: the table's 960 becomes 64 B → 0x03,
     because `fifo_setup` sizes with `ffs()`, the lowest set bit; ep4: 1024 B
     → 0x07) → the `set_mode` soft reset wiped the FIFO setup.

### B. A/B tests without rebuilding

- **Reads only vs one 2-packet write**, on a fresh boot with nothing mounted
  read-write:
  - `dd if=/dev/sda of=/dev/null bs=64k count=3000 iflag=direct` reads
    about 190 MB. Reads never use TX mode 1.
  - Then a write that leaves the stick unchanged: read 1 KiB, write the same
    bytes back. Use LBA 64-65, inside the usual gap before a partition
    starting at 2048; check `fdisk -l` first.

```sh
dd if=/dev/sda of=/tmp/s bs=512 count=2 skip=64 iflag=direct
dd if=/tmp/s of=/dev/sda bs=1024 count=1 seek=32 oflag=direct conv=fsync   # 1024 B = 2 packets → mode 1
```

    If the reads pass and the 1 KiB write hangs, cause 1 is confirmed. Repeat
    with `bs=512 count=2` (two single-packet commands): it should pass.
- **`musb_hdrc.use_dma`** exists in 6.12 [read: musb_core.c:1793-1797,
  `module_param(use_dma, bool, 0644)`]. It is consulted only when a
  musb-hdrc instance probes (`if (use_dma && dev->dma_mask)`, 2475). On the
  command line it switches **both** controllers to PIO, and the Wi-Fi was
  unreliable under PIO. The per-port way needs the glue change in this commit
  (rebind):

```sh
ls -l /sys/bus/platform/devices/ | grep musb-hdrc     # the one under e0100000.usb is usb0
echo 0 > /sys/module/musb_hdrc/parameters/use_dma
echo musb-hdrc.N.auto > /sys/bus/platform/drivers/musb-hdrc/unbind   # unmount sda first
echo musb-hdrc.N.auto > /sys/bus/platform/drivers/musb-hdrc/bind     # set_mode resets + VBUS-cycles
echo 1 > /sys/module/musb_hdrc/parameters/use_dma                    # Wi-Fi keeps DMA on later probes
```

  Expect PIO multi-packet writes to fail without 0006 (cause 2) and to work
  with it. An unbind/bind with DMA on also shows whether a controller soft
  reset clears a wedge.
- `max_sectors` (`/sys/block/sda/device/max_sectors`) can only lower the
  transfer size to 8 sectors (4 KiB). Smaller values are rejected
  (`blk_validate_limits`: `max_hw_sectors < PAGE_SECTORS`). It cannot avoid
  mode 1 and is not a useful switch here [read].
- `usbcore.autosuspend=-1`: no effect, because `CONFIG_PM` is off [read].
- `usb-storage.quirks=VID:PID:flags`: nothing in the flag set changes the
  host-controller DMA. `m` (64-sector max) and `u` (ignore UAS) do not touch
  the suspect paths. Not useful [inferred].

### C. Debug options worth a rebuild (sizes are estimates [inferred])

- `CONFIG_USB_MON=y` (about 20-30 KB): `/sys/kernel/debug/usb/usbmon/1u` (bus
  of the stick) shows every URB submit and complete. The last `S` without a
  `C` names the stuck URB: direction, endpoint and length. This is the single
  most useful option.
- `CONFIG_FTRACE` + `CONFIG_ENABLE_DEFAULT_TRACERS`/event tracing (several
  hundred KB of image, plus the ring buffer, e.g. `trace_buf_size=1M` on the
  command line). It enables `/sys/kernel/tracing/events/musb/`: `musb_log`
  (every `musb_dbg` line, which in 6.12 are tracepoints, not printk),
  `musb_isr`, `musb_urb_*`, and `musb_readb/w`/`musb_writeb/w` (every
  register access with caller). Enabling `musb_writew` plus `musb_urb_*` up
  to the hang gives the exact TXCSR/RXCSR sequence. There is no
  `CONFIG_USB_MUSB_DEBUG` in 6.12; it was replaced by these tracepoints
  [read: musb_trace.c, musb_trace.h].
- `CONFIG_USB_STORAGE_DEBUG=y` (small): usb-storage logs every command and
  result (`usb_stor_dbg`). It is very verbose on the console, so use it for
  one short repro only.
- `CONFIG_SCSI_LOGGING=y` (small): `scsi_logging_level` for SCSI command and
  timeout tracing.
- Already present: `/sys/kernel/debug/usb/devices` (DEBUG_FS=y) and the musb
  `regdump` (unsafe while active, see above).

## 7. What to test first on the unit

1. On the **current** image, run the read-only/1 KiB write-back A/B from 6.B
   (no rebuild). Capture `/sys/block/sda/inflight` and the register dump from
   6.A at the hang.
2. Build with 0006+0007 and the new glue. Repeat 1, then the original
   workload: logging to FAT, the squashfs loop mount, `cp` of a large file to
   the stick and back with `cmp`. Watch for "rx dma failed, using PIO". Check
   that the Wi-Fi (usb1, also affected by 0006/0007) still runs for hours.
3. If it still hangs: add `USB_MON`, then FTRACE if needed. Then decide on the
   vendor NAK-limit and error re-arm logic (section 4, not carried).

## 8. Unit result (image b4fcecc1) and the per-controller rework

### What happened

The unconditional 0006+0007 and the new glue were built into image b4fcecc1
and run once. The log is in `kernel-boot/build/k612/logs/run21-usbfix-wifi-stall/`.

- **usb0 (stick):** fixed. Logging, 144 multi-kilobyte files over 6 minutes
  and a loop-mounted 171 MB squashfs with about 60 s of heavy reads ran with
  no storage error. The unpatched image failed within about 100 s.
- **usb1 (RTL8811CU, rtw88, AP mode):** worked for about 87 s, then stopped
  receiving for good:
  - wlan0 RX stayed at 309 from 87.7 s on;
  - no kernel message of any kind;
  - the "mc" interrupt went on at about 70/s;
  - the "dma" interrupt stopped (3830 at 87.7 s, then only +2 now and then).

New hardware facts from the glue's init line, "RTL 2.000 (HWVers 0800),
ConfigData db, EPInfo 55, RAMInfo 4c" on both controllers [read: musb_regs.h
bit layout]:

- **ConfigData 0xdb**: DYNFIFO is **0**. The FIFOs are fixed in silicon, so
  `ep_config_from_hw()` is used and the fifo_mode 2 table in sections 2 and 6
  does not apply. MPRXE and MPTXE are both set, so `can_bulk_split()` is true
  and `musb_ep_program` uses `hw_ep->max_packet_sz_tx` for a TX load.
- **EPInfo 0x55**: 5 TX and 5 RX endpoints besides EP0.
- **RAMInfo 0x4c**: RamBits 12, and **4 DMA channels** (bits 7:4). This
  confirms the vendor's `MUSB_HSDMA_CHANNELS 4`. Mainline's 8 would program
  channel registers that do not exist if five channels were ever busy at once.
- **RTL 2.000 >= 1.800**: the "unaligned DMA address" refusal in
  `dma_channel_program` is active.

### Most likely mechanism of the Wi-Fi stall

Not a musb change, most likely [inferred, about 70 % confidence]. rtw88
loses its receive URBs silently when an atomic order-4 allocation fails under
memory pressure. The memory pressure exists only because the stick now works.

- rtw88 6.12.118 posts `RTW_USB_RXCB_NUM` = 4 RX URBs of
  `RTW_USB_MAX_RECVBUF_SZ` = 32768 bytes (rtw88/usb.h:33,40), only at probe
  (`rtw_usb_setup_rx`, usb.c:967). After a completion,
  `rtw_usb_read_port_complete` (usb.c:754) resubmits through
  `rtw_usb_rx_resubmit` (usb.c:730). That call does
  `alloc_skb(32768, GFP_ATOMIC)` and on failure **returns silently without
  resubmitting** [read].
- 32768 bytes + skb_shared_info exceeds `KMALLOC_MAX_CACHE_SIZE` (8 KiB), so
  it is a page allocation of order 4 (64 KiB contiguous) [read: slab.h].
  `kmalloc_reserve()` (net/core/skbuff.c) tries it with `__GFP_NOWARN`. The
  retry without NOWARN happens only if `gfp_pfmemalloc_allowed()`, which is
  false in hard-IRQ context (`__gfp_pfmemalloc_flags`, mm/page_alloc.c). musb
  completes URBs from its hard IRQ (no `HCD_BH`) [read]. So the failure is
  silent.
- An RX URB that completes with an error status (-EOVERFLOW, -EPROTO,
  -EPIPE, -ESHUTDOWN and others) is also freed and not resubmitted, with no
  message (usb.c:773-791) [read].
- After four lost URBs, bulk IN is never requested again. RX DMA interrupts
  stop, as observed (dma1 flat at 3830). The remaining ~70/s "mc" interrupts
  fit rtw88's periodic register access over EP0 control transfers, which
  never use DMA [inferred].
- The timing matches memory [read: snapshots]. The unit has 180 MB with
  80 MiB in CMA, which non-movable allocations cannot use. MemFree fell
  steadily with stick reading: 143 MB at 52 s, 61 MB at 71 s, 17 MB at 81 s,
  11.4 MB at 84 s, **7.7 MB at 87.7 s when RX stopped**, 4.7 MB at 98 s.
  CmaFree accounts for about 8.8 MB of MemFree later on, so ordinary free
  memory was near zero and fragmented by page cache. The unpatched image never
  read the stick long enough to fill the page cache.

Why the musb changes are less likely [read + inferred]:

- 0006 RX clamp: it can only fire when `rx_count` exceeds the room left in
  the URB. With a 32768-byte URB and at most 512-byte packets, the room is
  always a multiple of 512 until a short packet ends the URB, so it cannot
  fire for rtw88.
- 0006 RX PIO fallback: it prints "error: rx_dma failed" (dev_err, kept in
  both versions). No message was seen.
- 0006 per-load TX changes the TX side only. TX kept completing (TX packets
  292 → 295).
- 0007's 4-channel limit matches the hardware (RAMInfo). Mainline's 8 could
  only differ when five or more channels are busy, and then mainline would
  program a nonexistent channel and hang that endpoint itself.
- What is left for 0006/0007: a PIO fallback on channel exhaustion (no
  message) combined with an unknown ARK PIO RX problem, or a TX-side wedge
  that starves rtw88. Neither fits as well as the memory evidence.

How to confirm or exclude on the unit (no rebuild):

- At the stall, record `/proc/buddyinfo` and `/proc/pagetypeinfo`: Normal
  zone order ≥ 4 counts at 0 support the allocation theory.
- Rebind `rtw_8821cu` (`echo 2-1:1.0 > /sys/bus/usb/drivers/rtw_8821cu/unbind`,
  then `bind`; restart hostapd). If RX returns until the next memory
  squeeze, the URBs were lost rather than the controller wedged.
- Mitigation to try:
  - `echo 16384 > /proc/sys/vm/min_free_kbytes` (or higher) before the stick
    workload, so kswapd keeps free memory and higher orders available;
  - `echo 1 > /proc/sys/vm/compact_memory` before a heavy load.
  If the stall goes away with this, the cause is confirmed.
- A durable fix belongs in rtw88: preallocate and reuse the RX skbs, or retry
  the resubmit from a workqueue with GFP_KERNEL. I believe upstream rtw88
  later moved to reusing preallocated RX skbs for this reason; check the
  rtw88 history after 6.12 before porting [inferred, not checked].

### The rework: vendor behaviour per controller

The evidence still supports separating the two controllers, and the
coordinator asked for it:

- **0006** adds the quirk bit `MUSB_ARK_VENDOR_XFERS` (BIT(10), musb_core.h)
  and the helper `musb_ark_vendor_xfers(musb)`, i.e.
  `musb->ops->quirks & MUSB_ARK_VENDOR_XFERS`, so it is per instance through
  that instance's ops. All five musb_host.c changes are behind it.
- **0007** limits allocation to 4 channels and sets max_len 0x400 only when
  the quirk is set. Otherwise it keeps 8 and 0x100000. It depends on 0006 for
  the quirk, so apply 0006 first.
- **musb_ark.c** has two `musb_platform_ops`, built by one macro and
  identical except for the quirk bit. The probe picks the vendor one when
  the node has `arkmicro,vendor-transfers` and logs "vendor (Limcet 4.19)
  host transfer behaviour".

**Without the quirk the core behaves exactly as mainline 6.12.118**, checked
by reading the diff:

| change | without the quirk |
|---|---|
| `musb_ep_program` TX | programs `len` |
| `musb_host_tx` segment | length unchanged |
| PIO TXCSR write | writes `0 \| WZC \| TXPKTRDY`, the identical value |
| RX clamp | skipped |
| `dma = NULL` fallback | skipped; the mainline `dev_err` is kept in both modes |
| `dma_channel_allocate` | loops over `MUSB_HSDMA_CHANNELS` (8) and sets 0x100000 |

The only extra work is reading `musb->ops->quirks`.

Nothing is left unconditional. The RX clamp and the PIO fallback are real
fixes, but each one changes what a driver sees (an -EOVERFLOW status, or a
PIO-unloaded packet), and rtw88 drops an RX URB for good on any error status.
So they follow the switch too.

Device tree, `usb@e0100000` node only:

```dts
		arkmicro,vendor-transfers;
```

(The `usb@e0400000` node stays without it.)

Suggested verify.sh check, next to the existing `usb@e0[14]00000` test:

```python
say(len(usb) == 2 and "arkmicro,vendor-transfers;" in usb[0] and "arkmicro,vendor-transfers" not in usb[1],
    "vendor MUSB transfers on usb0 (e0100000) only")
```

`re.findall` returns the nodes in source order, so e0100000 comes first. A
second check against the patched tree:
`grep -q MUSB_ARK_VENDOR_XFERS "$O/../linux-6.12.118/drivers/usb/musb/musbhsdma.c"`.
That path follows the existing amba-pl011 check on line 111.

Compile evidence [built]: pristine 6.12.118 plus the committed glue gave a
W=1 baseline with 0 warnings. With the reworked 0006 and 0007 applied by
`git apply` in that order and the new glue, `make W=1 drivers/usb/musb/`
rebuilt all musb objects with **0 warnings**. Same toolchain image and
config as section 5; not run on hardware.

### If it fails again

- **usb1 stalls on the mainline path (no property):** check `/proc/buddyinfo`,
  MemFree versus CmaFree, and whether a `rtw_8821cu` rebind restores RX (the
  allocation theory above). If memory was plentiful: usbmon (`CONFIG_USB_MON`)
  shows whether 4 IN URBs are still submitted on bus 2. Register dump per
  6.A on base 0xE0400000: is RXCSR REQPKT set on the IN endpoint? Is a DMA
  channel busy? With mainline's 8 channels, a channel ≥ 4 programmed (DMA
  CNTL at 0x244+ non-zero) means the 5-busy-channel case on hardware that has
  only 4.
- **usb0 fails on the vendor path:**
  - "error: rx_dma failed" in dmesg means the PIO fallback ran;
  - `/sys/block/sda/inflight` shows which direction is stuck;
  - the register dump per 6.A shows TXCSR DMAMODE/AUTOSET. The vendor path
    still uses mode 1 for a TX load that exceeds one packet when the
    endpoint's fixed FIFO is larger than 512 (bulk split, `can_bulk_split`
    true on this core), so a stuck DMAMODE there points at that case.
- **Both controllers share no state in the patches:** the quirk lives in each
  instance's ops, and musbhsdma keeps its state per controller structure. The
  only process-wide state touched is the core's existing `musb_readb/writeb`
  function pointers and `use_dma`, which the patches do not change [read].
