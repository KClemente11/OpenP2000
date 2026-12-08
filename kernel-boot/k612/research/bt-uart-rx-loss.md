# Bluetooth UART receive loss and the freeze after it (6.12, offline analysis)

Date: 2026-11-22. Offline work only: the unit was not contacted. Nothing in
this note has run on hardware.

Labels: **[H]** observed on the unit (logs given to this session),
**[R]** read in source, disassembly or stock files, **[B]** built and checked
by `verify.sh`, **[I]** inferred, not proven.

Sources: the build's 6.12.118 tree in the `p2000-k612-src` volume (all
patches applied, line numbers below are of that tree before patch 0011);
the Limcet 4.19 tree (`p2000-k419-src`, `fee2b89e`,
`linux/drivers/tty/serial/ark_hsuart.c`, `linux/arch/arm/boot/dts/ark1668.dtsi`);
the stock 3.4 `kernel-boot/build/vendor/Image` (VA = file offset +
0x80008000) with its kallsyms; the stage-2 `board.md` (limcet-p305 worktree,
`validation/stage2-board-20261119/board.md` section 1.3); the run log
`kernel-boot/build/k612/logs/livi-first-start-kmsg.log` and the UART register
dumps `uart5-before-imx.txt` / `uart5-after-imx.txt`, `bt-pair-1.txt`.

## 1. Summary

| Question | Answer | Confidence |
| --- | --- | --- |
| How does our port receive? | PIO only. One interrupt per 16 received bytes (`UFCR` RXTL 16) or per aging-timer expiry; the handler drains the FIFO until `UTS.RXEMPTY`. No DMA (no `dmas` property), no flow control (RX/TX pads only). [R] | high |
| Why are bytes lost? | With RXTL 16 and a 32-byte FIFO, only 16 bytes = **107 us** at 1.5 Mbaud separate the interrupt from an overrun. Any interrupt-off or higher-priority-handler window longer than that loses bytes; H5 then drops the frame ("Too short") and the frames after it ("Out-of-order") until the controller retransmits. The stock kernel did not run this port by PIO: it used **RX DMA** (request line 16). [R+I] | high for the mechanism; the specific window that caused the first loss on 2026-11-22 is not identified |
| A demonstrable window far above 107 us | Every kernel message at `loglevel=8` is written to fbcon with **interrupts disabled** (`kernel/printk/printk.c:3074-3088`), and fbcon on our framebuffer redraws the whole 1280x480x32 screen per scrolled line (`SCROLL_REDRAW`: `ark1668_lcdfb.c:46,1174` sets `FBINFO_HWACCEL_NONE`, `fbcon.c:1993-1999`). Estimated tens of ms per line, i.e. kilobytes of UART data. Each H5 error message therefore causes further loss. [R; duration I] | high that it is interrupt-off; duration not measured |
| Why did the unit die? | **Not established.** No candidate has direct evidence; the stick log loses the tail and nothing else was recorded. Ranked candidates in section 3. | - |
| What changed | Patch 0011 (hci_h5: rate-limited, counted receive errors); soft lockup detector with panic; pstore/ramoops built in but inert unless the kboot command line names a region. [B] Second round (section 8): patch 0012, imx.c receive trigger as a module parameter (default now 1) and opt-in receive DMA, receive counters in sysfs; the `dmas` property on the UART node; a tick latency probe module. Built, not run. [B] | - |

## 2. Why bytes are lost on receive

### 2.1 Our receive path (6.12 `imx.c` with patch 0004)

- `imx_uart_startup()` without DMA: `UCR1.RRDYEN` and `UCR2.ATEN` set
  (`imx.c:1604-1611`), `UCR4.OREN` set (`:1561-1566`), RXTL from
  `imx_uart_setup_ufcr()`, forced to 16 for the ARK variant
  (`ARK1668_FIFO_TL`, `:1382-1383`) [R].
- `imx_uart_int()` (`:1020-1099`): RRDY or AGTIM -> clear AGTIM (w1c) and
  `__imx_uart_rxint()`, which pops characters until `UTS.RXEMPTY`
  (`imx_uart_rx_pop()`, `:881-893`, `:906`). ORE is counted
  (`icount.overrun`) and cleared (`:1090-1094`) [R].
- DMA: `imx_uart_dma_init()` (`:1409-1469`) is tried at every open; it needs
  both an `rx` and a `tx` channel. Our node has no `dmas`, so it fails and
  the port stays PIO [R].
- Headroom: interrupt at 16 bytes, overrun at 33. 17 byte times = 113 us at
  1.5 Mbaud (6.67 us per 10-bit character; 8E1 is 11 bits, 7.3 us, so about
  120 us). Mainline i.MX uses RXTL 8 (about 170 us headroom) but always
  with SDMA there [R+I].

What the run shows [H]: pairing traffic (430 events, 142 ACL each way)
gave 0 errors (`bt-pair-2.txt`). Under sustained ACL toward the unit the
errors come in groups every 150-450 ms: one "Too short" (a frame lost a
byte) followed by 2-3 "Out-of-order" frames 7-25 ms apart (about 1 KiB
frames at 6.8 ms each, already sent by the controller inside its window),
then silence while the retransmission succeeds. That is the signature of
one isolated byte loss per group, not of continuous overrun. Whether the
losses were hardware overruns (`oe:`) or software drops (`bo:`) was not
read; section 5 reads both.

### 2.2 What the vendor does

- **Limcet 4.19 `ark_hsuart.c`** [R]: PL011-derived driver. Startup writes
  `UFCR = (16 << 10) | (5 << 7) | 16` (RX/TX trigger 16, RFDIV /1),
  `UCR2 = IRTS | CTS | TXEN | RXEN | SRST`, enables RX-ready, aging
  ("RXTIMEOUT", `UCR2` bit 3) and the error interrupts, incl. ORE via
  `UCR4` bit 1 (`:1546-1588`, `:237-259`). Its interrupt handler loops at
  most 256 passes (`ARK_ISR_PASS_LIMIT`, `:1385-1429`). It has a full RX
  DMA path (`dma_probe` `:436-547`, `dma_rx_trigger_dma` `:841-881`,
  `dma_rx_irq` `:942-987`, `dma_rx_callback` `:989-1034`): two 4 KiB
  `slave_sg` ping-pong buffers, `src_maxburst = fifosize >> 2 = 8`, and on
  the aging interrupt it **pauses** the channel, reads the residue with
  `device_tx_status`, disables `UCR1.RXDMAEN`, terminates, pushes the DMA'd
  bytes, drains the FIFO remainder by PIO and restarts on the other buffer.
  It refuses DMA if the controller reports
  `DMA_RESIDUE_GRANULARITY_DESCRIPTOR`. The 4.19 `ark1668.dtsi` uart5 node
  has no `dmas`, so the 4.19 image ran PIO (and saw no errors at light
  load, `bluetooth-audio-mfi.md` section 2.4).
- **Stock 3.4** [R, `Image`]: the same driver compiled in
  (`ark1680_hsuart_dma_rx_irq` 0x8031cac8, `_dma_rx_callback` 0x8031cc0c,
  `_dma_rx_trigger_dma` 0x8031bc60, `_dma_probe` 0x8031d4a4). Platform data
  at 0x805f6754 (hsuart1): `dma_filter` 0x80018730, `dma_rx_param`
  0x805f676c, `dma_tx_param` NULL. The `dw_dma_slave` at 0x805f676c:
  `dma_dev` 0x805f4598, `cfg_hi` **0x802**, `cfg_lo` 0, `src_master` **0**,
  `dst_master` **1** (bytes at 0x805f6778: `00 01`). 0x802 = `FIFO_MODE`
  (bit 1) | `SRC_PER` 16 in bits 11:7. hsuart0's RX slave (0x805f678c) is
  0x702 = request 14, same masters. Two TX slaves exist in the table
  (0x805f677c `0x11002` = DST_PER 17, 0x805f679c `0xf002` = DST_PER 15) but
  the platform data points at neither. So stock receives Bluetooth by DMA
  on request 16, peripheral on master 0, memory on master 1, and transmits
  by PIO. This matches `board.md` section 1.3 "DMA".

### 2.3 Can `imx.c`'s DMA path use our dw_dmac? No, not as it stands

`imx.c`'s DMA is written for the i.MX SDMA UART script [R]:

1. It requires a TX channel (`:1446-1452`); stock never used one.
2. RX is one cyclic transfer (`imx_uart_start_rx_dma()`, `:1300-1335`) whose
   callback assumes the SDMA script closes a buffer descriptor when the line
   goes idle (comment `:1242-1251`); with dw_dmac a callback comes only when
   a whole period (default `PAGE_SIZE / 4` = 1 KiB, 16 periods,
   `:2374-2375`) is full. Short H5 frames (acks, events) would sit in the
   ring until 1 KiB more arrives: H5's 250 ms ack timer and link setup
   would fail.
3. It sets `UCR1.ATDMAEN` (`:1479`), so the aging timer raises a DMA
   request while fewer than `src_maxburst` (8) bytes are in the FIFO; a
   DesignWare burst then reads the empty FIFO. SDMA checks per byte, dw does
   not [I from the DW handshake model].

What patch 0009 provides, checked in the built tree [R]:

| Need | Patch 0009 / mainline dw | Usable? |
| --- | --- | --- |
| request line 16, peripheral master 0 | 5-bit `SRC_PER` at 11:7 (`ARK_DMA_CFGH_SRC_PER`), `FIFO_MODE` always, peripheral side only (`ark_dma_initialize_chan`): CFG_HI would be exactly stock's 0x802. DT cells are `<request m_master p_master>` (`of.c:28-31`): **`dmas = <&dma 16 1 0>`**, as the I2S capture node (`<&dma 23 1 0>`). | yes |
| cyclic RX | `dwc_prep_dma_cyclic` (one LLI per period, block interrupt per period, `tasklet_hi`) | yes |
| residue while running | cyclic: `dwc_cyclic_residue()` from the channel's DAR, byte-exact. `slave_sg` (the stock scheme): mainline `dwc_get_sent()` = CTL_HI.BLOCK_TS progress (`core.c:293-300`, `:380`), not verified to update on this silicon (0009 chose DAR for cyclic for that reason) | cyclic yes; slave_sg unproven |
| `residue_granularity` | reports `BURST` (`core.c:1587`), so neither imx.c nor a stock-style check would refuse | yes |
| pause / resume | mainline `dwc_pause` = CH_SUSP then wait for FIFO_EMPTY, at most 20 x 2 us (`core.c:1099-1122`); cyclic `tx_status` returns `DMA_PAUSED` | yes |
| terminate | `dwc_terminate_all` also clears the cyclic state and block mask | yes |
| synchronize | `dwc_synchronize` = `tasklet_kill`, only on the ARK compatible | yes |

### 2.4 Proposed RX DMA for the ARK variant (implemented in patch 0012, section 8; the built design differs in details listed there)

A rx-only path inside patch 0004, off unless the node has `dmas`/`rx` and
`dw_dmac.ko` is bound (otherwise `dma_request_chan` defers and the port
stays PIO):

- DT: `dmas = <&dma 16 1 0>; dma-names = "rx";` on `hsuart1`.
- Keep `dma_is_enabled` 0 so every TX path stays PIO; a separate
  `ark_rx_dma` flag. Do not request `tx`.
- Startup: RXTL 16, `src_maxburst` 8 (stock), `UCR1.RXDMAEN` on, `RRDYEN`
  off, `ATEN` on (aging **interrupt**, no `ATDMAEN`), `OREN` on. Cyclic ring
  of 4 x 1 KiB (`DMA_DEV_TO_MEM`, 1-byte width, `dma_sync_*` as imx.c does).
- One drain routine under the port lock, called from the period callback
  and from the AGTIM interrupt: `dmaengine_pause()`, read the residue, push
  ring bytes from the last tail to the head (wrap-aware), and on AGTIM also
  clear `RXDMAEN`, drain the FIFO remainder (< 8 bytes) by PIO, set
  `RXDMAEN`, then `dmaengine_resume()`. Pausing first keeps the order: bytes
  in the ring always precede bytes left in the FIFO.
- `stop_rx`/`start_rx`/`set_termios` (115200 to 1.5 Mbaud during `btrtl`
  setup)/`shutdown` need ARK branches; `shutdown` terminates and syncs.
- Tolerates latency up to one ring (4 KiB = 27 ms at 1.5 Mbaud) instead of
  107 us. About 150-250 lines; first test with a DTB variant or a module
  parameter, since only hardware can show whether the ARK UART's request
  line behaves like i.MX `RRDY` (asserted at RXTL) under dw handshaking.

### 2.5 Mitigations available without DMA

- Keep kernel messages off fbcon during Bluetooth traffic: `dmesg -n 1`
  (panic, oops and soft-lockup output raise the console level themselves
  through `console_verbose()`, so they still reach the screen), or unbind
  the framebuffer vtcon as `unit.sh livi-612` does (then a panic is not
  visible). Removing `loglevel=8` from kboot's command line is the same
  thing permanently; that is `unit.sh`, outside this change.
- Patch 0011 bounds the cost of the H5 errors themselves (below).
- RXTL 8 instead of 16 would raise the headroom from about 113 to 167 us at
  twice the interrupt rate; useless against millisecond windows, so not
  changed. (Superseded: the stress test showed fewer losses at RXTL 1, now
  the default through `ark_rxtl`, section 8.)
- A lower operating speed would need the 4-byte baud entry in
  `rtl8761b_config.bin` changed; the chip side is unproven, not done.

## 3. Why the unit died: candidates, ranked

Facts [H]: the log ends 1.5 s after the first error (548.49 s); no ping, no
SSH, screen frozen; `oops=panic`, `CONFIG_PANIC_TIMEOUT=0` (a panic halts
forever); `PREEMPT_NONE`, UP, `HZ_PERIODIC` 100 Hz [R: config]. The stick
FAT is mounted `-o sync` and written one line per write by a shell loop
reading `/proc/kmsg` (`initramfs/init:178,195-198`), so a lost tail means
that **userspace stopped running** (or the stick write blocked), not that
lines sat in a page cache. Init's own snapshot loop stops after 150 passes
(`init:206`), so no snapshot exists near 546 s. Stick (usb0) and Wi-Fi
(usb1) are on different MUSB controllers (DTS), so losing both points to a
system-wide stop, not one USB port.

1. **A panic or oops whose text nobody saw** (medium-low, no evidence
   either way). `oops=panic` + `PANIC_TIMEOUT 0` gives exactly "no ping,
   frozen screen". If fbcon was bound (headless LIVI run, init's heartbeat
   goes to the console) the panic text would be on the panel; if the vtcon
   was unbound it would not. **What the panel showed is the cheapest
   missing fact.** Corrupted frames reaching the HCI core are possible but
   rare: mainline H5 never checks the optional CRC (`h5_rx_crc` just
   completes, `hci_h5.c:426-431`) and the host does not request one
   (`h5_cfg_field`, `:142-146`); a lost SLIP escape byte (0xDB) keeps the
   length and changes one data byte, which the header checksum does not
   cover. L2CAP/RFCOMM length and FCS checks catch most of it [R+I].
2. **Interrupt-off livelock driven by console output** (low-medium as the
   killer, high as an amplifier). Each H5 error is a `bt_dev_err`
   (`hci_h5.c:459,465,498,537,574`) printed from the `flush_to_ldisc`
   worker straight to fbcon with interrupts off (section 1). On UP with
   `PREEMPT_NONE` the console owner prints every pending record before it
   returns (`console_trylock_spinning` path, no `cond_resched`), so while
   messages keep coming the CPU spends most of its time interrupt-off in
   fbcon. Userspace (the stick logger) starves first. Would explain the
   lost tail; does not by itself explain no ping for minutes.
3. **Interrupt storm on the Bluetooth UART** (low). Every source our
   handler leaves enabled is cleared: AGTIM w1c (`imx.c:1061`), ORE w1c
   (`:1092`), RRDY by draining (`:906`), TRDY by `stop_tx` clearing
   `TRDYEN` (`:447-448`). Sources it does not handle are disabled by the
   register values read on the unit after probe: `UCR3 0x480` (no
   PARERREN/FRAERREN/DTREN/AWAKEN/RXDSEN), `UCR4 0x6002` (OREN and CTSTL
   only: no BKEN, WKEN, ENIRI, TCEN), `UCR1 0x0001` (no TXMPTYEN, IDEN,
   ADEN, RTSDEN), `UCR2 0x4127` (no ESCI, RTSEN) [H: register dumps, with
   the RXDMUXSEL fix]. Sticky status that exists (`USR2 BRCD`, `USR1
   FRAMERR`, `USR2 WAKE` in the dump) has no enable. The ORE path was
   exercised repeatedly if the losses were overruns, without a storm at
   the first one. A storm would have been immediate, not 1.5 s later.
4. **Atomic memory exhaustion** (low). `h5_rx_pkt_start()` allocates
   `bt_skb_alloc(H5_MAX_LEN)` = about 4.5 KiB, a kmalloc-8k (order-1)
   `GFP_ATOMIC` allocation, for every received frame (`hci_h5.c:496`),
   while rtw88 needs 32 KiB atomic receive buffers (order 3) as the phone
   joins Wi-Fi; `min_free_kbytes` is 16 MiB (`init:114`). A failure would
   print "Can't allocate mem for new packet" or a page allocation failure;
   none in the (truncated) log.
5. **An unrelated event in the same second** (unknown). In the CarPlay
   sequence the iAP2 exchange over RFCOMM is followed by the phone joining
   the access point (rtw88 on usb1, DHCP, mDNS); or the "sustained ACL" is
   A2DP from the phone to the car-kit profile, which starts PipeWire's
   Bluetooth playback and the audio DMA. The same latency source could have
   caused both the UART loss and the stop.

Nothing in `hci_h5`'s error paths, the RTL8761B match (patch 0005: only an
OF id with the rtl8723bs data) or serdev's receive path
(`ttyport_receive_buf`, `hci_uart_receive_buf` return the full count) is
wrong on reading [R]. The H5 retransmit timer and `h5_peer_reset` were not
reached (no "Peer device has reset" line).

## 4. Making the next failure visible

| Option | Works across this death? | Done |
| --- | --- | --- |
| Logger `sync` per line | Already the case (`-o sync`, one write per line). A lost tail means the logger did not run, so this cannot help. | no change |
| Panic text on fbcon | Yes if fbcon is bound and the death is a panic: `PANIC_TIMEOUT 0` leaves it on the panel. Photograph it. Keep the vtcon bound for these tests and use `dmesg -n 1`. | operator step |
| Soft lockup detector + panic | Turns a CPU that runs no task for 20 s into a panic with a backtrace, which then shows on fbcon and is dumped to ramoops. The detector's hrtimer runs from the tick (timer is VIC low 7, served before the UART's 28 by `vic_handle_irq`'s lowest-bit-first loop), so an interrupt storm or an interrupts-mostly-off livelock is caught; a CPU spinning with interrupts permanently off is not (no NMI on this core, no hard lockup detector). `softlockup_panic=0` on the command line keeps the report without the panic. Also brings `DETECT_HUNG_TASK` (120 s report, no panic). | **yes** [B] |
| pstore/ramoops, console record | Only if (a) a physical region exists that 6.12 does not use, and (b) U-Boot, the stock kernel and kboot do not overwrite it before it is read, and (c) the reset that follows the death keeps DRAM powered. None of this is known. Read back either from stock with `dd if=/dev/mem` (stock BusyBox has `dd`/`devmem`; the region lies outside stock's `mem=180M` System RAM, so `STRICT_DEVMEM`, if set, should not block it) or by kbooting 6.12 again with the same parameters and reading `/sys/fs/pstore/console-ramoops-0`. The console record is written as each message is printed, so it also holds the lines the stick logger lost, even without a panic. | **built in, inert**: active only with `ramoops.mem_address=`/`mem_size=` on kboot's command line [B] |
| netconsole to a laptop on the AP | Lines are sent from the printk path with interrupts off; survives as long as the Wi-Fi path does. Built in already (`NETCONSOLE_DYNAMIC`), set up over configfs. Adds interrupt-off time per line. | already available |

ramoops parameters to try (all assumptions to verify, section 5 step 1):
`ramoops.mem_address=0x0be00000 ramoops.mem_size=0x100000
ramoops.console_size=0x80000 ramoops.record_size=0x20000 ramoops.mem_type=1`.
0x0BE00000 is the first byte after the 10 MiB framebuffer at 0x0B400000;
whether DRAM extends there and whether anything else uses it is unknown.
Records are uncompressed (`PSTORE_COMPRESS` off) so that the text is
readable raw: the console buffer starts with the signature `DBGC`
(0x43474244), then start and size words, then the ring of text.

## 5. On-unit test procedure (cheapest first)

Each step that changes state is marked **[STATE]**; owner approval per step
as usual. Steps 0-1 need no new image.

0. Ask what the panel showed at the freeze (photo if any). Read-only.
1. Under stock, read-only: `cat /proc/iomem`; `devmem 0x0be00000 32`,
   `devmem 0x0bf00000 32` twice a minute apart. Shows whether the region
   exists and whether something rewrites it. **[STATE]** later: boot the new
   image once with the ramoops parameters, write a marker
   (`echo p2000-ramoops-marker > /dev/kmsg`), let the unit reset the usual
   way, and under stock
   `dd if=/dev/mem bs=4096 skip=$((0x0be00000/4096)) count=256 2>/dev/null | strings | grep -m3 -e DBGC -e p2000-ramoops-marker`.
   Only if the marker survives is ramoops worth using.
2. **[STATE]** kboot `zImage-spike` (`d604f5c4...`), load the **new** `bt`
   module group (both `bluetooth.ko` and `hci_uart.ko` changed; the kernel's
   `task_struct` layout changed with `DETECT_HUNG_TASK`, so no module from an
   earlier build may be loaded), power hci0 (`btmgmt power on` or
   `hciconfig hci0 up`). Keep fbcon bound, then `dmesg -n 1`.
3. Counters before and after every load step, read-only:
   - `cat /proc/tty/driver/IMX-uart` line 1 (`ttymxc1`): `rx:`, `oe:`
     (ORE interrupts plus characters flagged overrun, so one event can count
     twice), `fe:`, `pe:`, `brk:`, `bo:` (tty buffer full). Fields that are
     0 are not printed.
   - `hciconfig -a hci0`: RX `errors:` = frames dropped by H5 (patch 0011),
     RX bytes, events, acl.
   - `grep e4800000 /proc/interrupts` (interrupts per received byte: about
     1/16 under load).
   - `dmesg | grep -c 'receive errors'` and the last such line (it carries
     the running total even when messages were suppressed).
4. **[STATE]** Receive load without a phone: each Read Local Name returns a
   252-byte Command Complete event (about 1.9 ms of back-to-back bytes at
   1.5 Mbaud). Four parallel loops keep the controller busy:
   `for j in 1 2 3 4; do (i=0; while [ $i -lt 1000 ]; do hcitool -i hci0 cmd 0x03 0x0014 >/dev/null; i=$((i+1)); done) & done; wait`
   Read-only command, no radio activity. Then counters (step 3).
   - 4a: as above, console quiet (`dmesg -n 1`). Expect `errors:0`, no
     `oe:`.
   - 4b: same while forcing console output with interrupts off:
     `dmesg -n 8; (while :; do echo p2000-console-load > /dev/kmsg; done) & L=$!`
     ... run the loops ... `kill $L; dmesg -n 1`. If 4b loses bytes and 4a
     does not, console printing is confirmed as a loss source.
   - 4c: same as 4a while reading the stick (`dd if=/dev/sda of=/dev/null bs=64k count=2000`)
     and while Wi-Fi carries traffic, to look for other latency sources.
5. **[STATE]** With the paired phone in range, sustained ACL both ways
   without the CarPlay stack: `l2ping -i hci0 -s 600 -c 2000 -f <phone>`
   (needs the phone to answer L2CAP echo; most do). Then A2DP playback from
   the phone, if PipeWire's Bluetooth module is up. Counters.
6. **[STATE]** Repeat the LIVI first start only after 4-5 are understood:
   fbcon bound, `dmesg -n 1`, camera on the panel, ramoops active if step 1
   proved it, soft lockup panic on. After a freeze: photo, wait 30 s (a
   soft lockup panics after 20 s), photo again.

## 6. Changes in this round

- `patches/0011-bluetooth-hci_h5-ratelimit-and-count-rx-errors.patch` (new,
  applied by `inner.sh` after 0005): the five per-frame receive errors use
  `bt_dev_err_ratelimited` (10 per 5 s, shared BT ratelimit) and increment
  `hdev->stat.err_rx`; each message carries the running total [B].
- `inner.sh`: `DEBUG_KERNEL`, `SOFTLOCKUP_DETECTOR`,
  `BOOTPARAM_SOFTLOCKUP_PANIC` (with them `DETECT_HUNG_TASK` 120 s,
  `SCHED_DEBUG`, `DEBUG_MISC`), `PSTORE`, `PSTORE_RAM`, `PSTORE_CONSOLE`,
  `PSTORE_COMPRESS` off. No ramoops node in the DT [B].
- `verify.sh`: checks for all of the above, that no ramoops region is in
  the device tree, that `CONFIG_HARDLOCKUP_DETECTOR` is off, and that the
  ARK FIFO level is still 16 [B].
- Build: `VERIFIED`; `zImage-spike` sha256
  `d604f5c405aa9fdd96621e98cb2d6b1450ff2e4c14717c1781ffb351b1f96b02`,
  4,382,841 bytes (was `8802f77b...`, 4,362,953); `zImage-spike-i2cgpio2`
  `5dae4472...`. Module bytes changed only in `modules/bt`:
  `bluetooth.ko` (task_struct layout) and `hci_uart.ko` (patch 0011);
  `bt/load-order.txt` and every other group (`media`, `i2c`, `audio`,
  `audio-bus`, `hx170dec`, `memalloc`) are byte-identical [B].

## 7. Assumed, not proven

- That the losses are UART overruns rather than tty-buffer drops (`oe:` vs
  `bo:` were not read on 2026-11-22).
- The duration of an fbcon line with interrupts off on the unit (estimated
  tens of ms from the full-screen redraw; not measured).
- Whether fbcon was bound and visible during the LIVI run.
- That the ARK UART raises its RX DMA request like i.MX `RRDY` (at RXTL)
  and that dw burst handshaking with burst 8 below RXTL 16 is safe (stock
  used exactly these values, so likely). Patch 0012 depends on it; the
  full list is in section 8.4.
- That CTL_HI progress is unusable for `slave_sg` residue on this DMAC
  (why section 2.4 uses cyclic with DAR residue).
- Everything about the ramoops region: DRAM size, users of 0x0BE00000+,
  survival across the reset path.
- That the soft lockup detector's timer is served during a UART interrupt
  storm (inferred from `vic_handle_irq` serving the lowest pending bit
  first and the ARK timer being VIC low 7).

## 8. Second round: selectable receive trigger, receive DMA, latency probe

Offline, 2026-11-22 (after the stress test of section 5 step 4 was run with
RXTL 16 and RXTL 1, `docs/KERNEL_612.md`). The unit was not contacted;
nothing below has run on hardware.

### 8.1 What was built [B]

- `patches/0012-serial-imx-ark1668-rx-dma-and-rx-trigger.patch` (new,
  applied by `inner.sh` right after 0004). Only ports with
  `arkmicro,ark1668-uart` change; for real i.MX the one shared line, the
  SDMA init at startup, is now skipped for the ARK variant only. Module
  parameters of `imx.ko`, read at every port startup (so they also work
  through `/sys/module/imx/parameters/` before hci_uart binds again):

  | Mode | `insmod imx.ko ...` | Receive |
  | --- | --- | --- |
  | (a) as before | `ark_rxtl=16` | interrupt every 16 bytes or aging |
  | (b) **default** | (nothing) = `ark_rxtl=1` | interrupt per byte or aging (`UFCR` 0x4281, as set with `devmem` in the stress test) |
  | (c) DMA | `ark_rx_dma=1` | cyclic DMA on the "rx" channel, burst 8 at RXTL 16, aging interrupt; `ark_rxtl` ignored |

  One line at port startup: `ARK1668 receive: interrupt mode, RX trigger N`,
  `ARK1668 receive: DMA (dma0chanN), ring 16 x 1024 bytes, burst 8 at RX
  trigger 16, aging interrupt`, or `DMA requested but unavailable (<errno>),
  interrupt mode, RX trigger N` (no `dmas` in the device tree: `-ENODEV`;
  dw_dmac not bound: `-EPROBE_DEFER`).
- Counters: `/sys/bus/platform/devices/e4800000.serial/ark_rx_stats`
  (read: `mode`, `rx_trigger`, `dma_bytes`, `pio_bytes`, `poll_bytes`,
  `rx_irqs`, `aging`, `periods`, `overruns`, `line_errors`, `tty_drops`,
  `max_service`; any write clears them). `/proc/tty/driver/IMX-uart` keeps
  its meaning (`rx` now includes DMA'd bytes).
- Device tree: `dmas = <&dma 16 1 0>; dma-names = "rx";` on `hsuart1`.
  Cells checked against the dw `of_xlate` (`of.c:28-31`: request,
  m_master, p_master) and the I2S capture node (`<&dma 23 1 0>`, memory on
  master 1, peripheral on 0): request 16 with peripheral master 0 and
  memory master 1 is stock's hsuart1 RX slave (CFG_HI 0x802, src/dst
  master 0/1, section 2.2). `dmas` is an *optional* fw_devlink supplier
  (`of/property.c:1442,1512`: skipped unless `fw_devlink.strict=1`), so the
  port does not wait for dw_dmac and modes (a)/(b) are unaffected [R].
- `modules/p2000_latency.c`, module group `latency` (section 8.3).
- `verify.sh`: the DMA cells and the phandle, the defaults (DMA off, RXTL 1,
  burst 8, no SDMA path on ARK), both parameters in `imx.ko`, the mode
  messages and the attribute, a W=1 build of `imx.c` without warnings
  (`w1-imx.log`), the latency group (one module, vermagic) and that it is
  neither in the `bt` group nor in the initramfs `init`.

### 8.2 Receive DMA design and why [R = read in the vendor 4.19 driver or patch 0009; I = inferred]

- **Residue.** For a running cyclic transfer patch 0009's `dwc_tx_status()`
  returns `total_len - (DAR - start)` from the channel's DAR
  (`dwc_cyclic_residue()`), under `dwc->lock`, and `DMA_PAUSED` after
  `dmaengine_pause()`. The cyclic LLIs are byte wide on both sides
  (`dwc_prep_dma_cyclic` uses the peripheral width for source and
  destination), so DAR moves per byte: the residue is byte exact. No change
  to 0009 was needed [R].
- **Trigger and burst: RXTL 16, burst 8 (stock).** The vendor driver's
  only RX DMA configuration is `src_maxburst = fifosize >> 2 = 8` with
  `UFCR` RXTL 16, `RXDMAEN` on, `RRDYEN` off, the aging timer
  (`UCR2.ATEN`, "RXTIMEOUT") as an interrupt, no `ATDMAEN`
  (`ark_hsuart.c:518-524,874-878,1558,1584-1587`) [R]. If the request
  follows i.MX `RRDY` (level >= RXTL), every burst starts with at least 16
  bytes in the FIFO, so a burst of 8 cannot read an empty FIFO even if the
  request is seen one burst late; at most 15 bytes stay when the line goes
  quiet. Burst 1 with RXTL 1 was rejected: the DMA would empty the FIFO at
  once, the aging timer (which needs data in the FIFO) would never fire, and
  short H5 frames would wait in the ring for a timer [I].
- **The tail of a burst.** The aging interrupt handler (port lock held,
  interrupts off): `dmaengine_pause()` (CH_SUSP, then up to 40 us for the
  channel FIFO to drain to memory), clear `UCR1.RXDMAEN`, push the ring up
  to DAR, read the FIFO remainder by PIO with per-character flags
  (`__imx_uart_rxint`), count frame/parity/break from the sticky `USR1`/
  `USR2` flags (DMA'd bytes carry none), set `RXDMAEN`,
  `dmaengine_resume()`. Ring bytes always precede FIFO bytes, so order is
  kept. Difference from the vendor: it terminated the transfer and started
  a new one on the other buffer; this resumes the same ring (no descriptor
  allocation in the interrupt). That is safe if no burst is in flight at
  the pause: at an aging interrupt the level has been below RXTL, i.e. the
  request off, for 8 character times (53 us), and fewer than 16 bytes can
  arrive during the pause-and-drain window (under 50 us), so the request
  cannot rise in it [I].
- **Other pushes.** The DMA period callback (dw's `tasklet_hi`, every 1 KiB)
  and a 20 ms timer push the ring up to DAR and never touch the FIFO.
  `poll_bytes` counts bytes the timer saw first; it should stay near 0
  (each test burst ends with an aging interrupt).
- **Races.** Callback, poll and aging handler all run under the port lock
  with interrupts off; on this single non-preemptible CPU none can
  interleave with another. `ark_rx_tail` only moves forward and the push is
  computed from DAR each time, so whoever runs next pushes what the previous
  one left; nothing is pushed twice. Lock order is port lock -> `dwc->lock`
  everywhere (dw invokes the callback after dropping its lock). Nothing
  sleeps in interrupt context: pause busy-waits at most 40 us,
  `tty_flip_buffer_push` queues work.
- **Paths.** Startup (process context): request "rx", slave config (source
  `URXD0`, 1 byte, burst 8), 16 KiB coherent ring (`dma_alloc_coherent` on
  the DMA device; uncached, no cache maintenance needed), prepare, submit
  and issue the cyclic transfer; under the lock, after the soft reset, set
  `RXDMAEN` and `ATEN` and start the poll. `OREN` stays on in both modes
  (overruns counted in `overruns` and `oe:`). `stop_rx` clears `RXDMAEN`
  too; `start_rx` sets `RXDMAEN`/`ATEN` instead of `RRDYEN`. `set_termios`
  keeps UCR1 and the RXTL field, so a baud change (115200 -> 1.5 Mbaud in
  btrtl setup) does not disturb the ring. `flush_buffer` is a no-op on ARK
  (no TX channel). Shutdown: clear the flag and `RXDMAEN` under the lock,
  stop the poll, `dmaengine_terminate_sync()`, free the ring, release the
  channel. No suspend handling (nothing suspends on this unit).
- **Ring.** 16 x 1 KiB (imx.c's defaults, `fsl,dma-info` would override):
  109 ms at 1.5 Mbaud before the DMA overwrites unread data. An overwrite
  is not detectable by the counters; it would show as H5 errors with
  `overruns` 0.
- **Known pre-existing risk (patch 0009, not new):** `dmaengine_synchronize`
  is `tasklet_kill()` of the controller's single tasklet, also run by
  `dma_release_channel()`; on UP it holds the tasklet's SCHED bit for a few
  instructions, and a DMA interrupt in exactly that window would lose its
  tasklet run, leaving channel interrupts masked (audio would stop). Only
  at channel release (port close, audio close) [R+I].

### 8.3 Latency probe [B]

`modules/p2000_latency.c` (group `latency`, built W=1 `-Werror`, never
loaded by default). It reads timer 0, the tick (24-bit down counter at
81 MHz, reload `TMOD` = 810000, `src/timer-arkmicro.c`): `TMOD - TCNT` is
the time since the last tick expiry, to 12 ns.

- **hard**: an hrtimer in hard mode. Without `HIGH_RES_TIMERS` the kernel
  runs those from inside the tick interrupt (`run_local_timers ->
  hrtimer_run_queues`, `kernel/time/timer.c:2466`), so the reading is the
  tick's interrupt latency: interrupts disabled somewhere, or another
  handler running (handlers do not nest), plus the fixed path to the
  callback (shown by `min`). The eight worst samples carry the interrupted
  PC (`get_irq_regs()`): where interrupts were enabled again, i.e. the end
  of the interrupts-off section, or, if another handler held the CPU, the
  code that handler interrupted.
- **soft**: a `timer_list` from the timer softirq: the above plus
  `tasklet_hi` work (the DMA driver's) run before it.
- `cat /proc/p2000_latency`: per sampler count, min/mean/max, how many
  samples were later than 50/100/200/500/1000/5000 us, the largest interval
  between samples (delays over one period wrap the counter; this catches
  them), intervals over 15 ms, and expiries already pending at the sample
  (TSTA bit 0, assuming the timer driver's reading of it). Any write clears.
- **Cannot see**: windows that do not cover a tick expiry. A window of
  length L covers one with probability L/10 ms and is then seen as a
  lateness uniform in [0, L]: counts estimate the fraction of time the CPU
  is held off, and the max approaches the longest window only with many
  samples (one 300 us window per 10 ms is seen 3% of the time). Time the
  UART waits *behind* the tick handler (timer is VIC low 7, served before
  the UART's 28) is not seen. No NMI: a CPU that never re-enables
  interrupts is not seen at all (the soft lockup detector covers that
  partly). The probe adds a few microseconds to every tick.

### 8.4 Assumptions only hardware can confirm

1. **How the ARK UART raises its RX DMA request.** Assumed: like i.MX
   `RRDY`, asserted while the FIFO level is >= RXTL, dropped as soon as it
   is below. If it is asserted per byte (level >= 1), bursts of 8 read an
   empty FIFO: garbage bytes, H5 errors without `oe:`. If it is raised only
   by the aging timer or not at all without `ATDMAEN`, nothing is DMA'd:
   `dma_bytes` 0, overruns climb, H5 setup fails.
2. That the aging timer fires in DMA mode for data left below RXTL (i.MX:
   8 idle characters, level < RXTL). The vendor relied on it. If not:
   `aging` stays 0, the tail of every frame stays in the FIFO, H5 fails.
3. That CH_SUSP drains the dw channel FIFO to memory (FIFO_EMPTY within
   40 us; mainline gives up silently after that), so DAR is exact when the
   FIFO remainder is read. Stock 3.4's pause waited for FIFO_EMPTY with no
   limit and worked; the vendor 4.19 limit is 40 us [R: `ark-dma.c:1035-1050`].
   If bytes stayed in the channel FIFO they would land in the ring after
   the PIO bytes: reordered data, H5 errors.
4. That no burst is in flight at an aging interrupt (follows from 1 and 2).
5. That bytes are in memory when DAR has passed them (ring uncached; the
   `readl` of DAR is followed by a barrier).
6. Request line 16, peripheral master 0, memory master 1, default handshake
   polarity (stock `cfg_lo` 0): from stock's platform data, never run on
   6.12.
7. That `UFCR` RXTL written at startup behaves like the `devmem` write of
   the stress test (same register value, 0x4281).
8. Probe: `TCNT` of timer 0 readable while running, `TMOD` = reload, TSTA
   bit 0 = expiry pending.

### 8.5 On-unit procedure, cheapest first

Owner approval per step as usual; **[STATE]** marks steps that change
state; everything else is read-only. All steps phone-free, console quiet
(`dmesg -n 1`), fbcon bound. `S=/sys/bus/platform/devices/e4800000.serial/ark_rx_stats`.
The stress test is section 5 step 4a:
`for j in 1 2 3 4; do (i=0; while [ $i -lt 1000 ]; do hcitool -i hci0 cmd 0x03 0x0014 >/dev/null; i=$((i+1)); done) & done; wait`.
Counters before and after each run: `cat $S`, `cat /proc/tty/driver/IMX-uart`
(`oe:`, `bo:`, `fe:`), `hciconfig -a hci0` (RX `errors:`).

1. **[STATE]** kboot the new `zImage-spike` (section 8.6) and load the new
   `bt` group (`unit.sh bt-612`, plain `insmod`: mode (b)). Only `imx.ko`
   changed in that group, but modules of different builds must not be
   mixed: load the whole group from this build. Expect in `dmesg`:
   `ARK1668 receive: interrupt mode, RX trigger 1`; `cat $S` shows
   `mode interrupt`, `rx_trigger 1`. `hciconfig hci0 up` **[STATE]**.
2. **[STATE]** `insmod p2000_latency.ko` (group `latency`), then
   `echo 0 > /proc/p2000_latency; echo 0 > $S`. Idle 60 s, `cat
   /proc/p2000_latency` (baseline: `min` = fixed path; `later than 100us`
   should be near 0 idle).
3. **[STATE]** Mode (b) stress test with the probe loaded. Expect about the
   measured 20 overruns per 4000 bursts. Read `/proc/p2000_latency`: the
   `later than 200us` count against the overrun count says whether tick
   hold-offs of that size are frequent enough to explain them; the worst
   PCs name the code that had interrupts off (or that a long handler
   interrupted). Repeat with `dd if=/dev/sda of=/dev/null bs=64k count=2000`
   and with Wi-Fi traffic running to see which load moves the tail.
4. **[STATE]** (optional reference) mode (a): `echo 16 >
   /sys/module/imx/parameters/ark_rxtl; rmmod hci_uart; insmod
   hci_uart.ko; hciconfig hci0 up` (bluetoothd stopped first if it runs).
   Expect about 105 per 4000. Set it back to 1 the same way.
5. **[STATE]** Mode (c): load only `dw_dmac_core.ko` and `dw_dmac.ko` from
   the `audio` group (no sound card needed), then `echo 1 >
   /sys/module/imx/parameters/ark_rx_dma; rmmod hci_uart; insmod
   hci_uart.ko` (equivalently from scratch: `insmod imx.ko ark_rx_dma=1`
   before `hci_uart.ko`). Expect `ARK1668 receive: DMA (dma0chanN) ...` and
   `mode dma`, `rx_trigger 16` in `$S`. If hci0 does not come up within a
   few seconds, read `$S` and `dmesg` at once, then return to (b):
   `echo 0 > /sys/module/imx/parameters/ark_rx_dma; rmmod hci_uart; insmod
   hci_uart.ko`.
6. **[STATE]** Mode (c) stress test, with and without the probe and the
   step 3 loads.

What results mean, mode (c):

| Observation | Meaning |
| --- | --- |
| hci0 up, `overruns` 0, `errors:` 0, `dma_bytes` + `pio_bytes` = UART `rx` delta, `aging` about one per burst (>= 4000), `pio_bytes`/`aging` between 0 and 15, `periods` about `dma_bytes`/1024, `poll_bytes` near 0 | assumptions 1-5 hold for this load; DMA is the fix |
| `dma_bytes` 0, `overruns` climbing, hci0 never comes up | assumption 1 fails (no request at RXTL without ATDMAEN); stay on (b) |
| `aging` 0, `poll_bytes` = `dma_bytes`, H5 errors | assumption 2 fails (no aging interrupt in DMA mode) |
| H5 `errors:` rise with `overruns` 0 and `tty_drops` 0 | corrupted or reordered data: assumption 1 (per-byte request, empty-FIFO reads) or 3 (channel FIFO not drained by the pause); stay on (b) |
| `overruns` > 0 but far fewer than (b) | request or DMA latency under bus load; compare with the probe |
| `tty_drops` > 0 | the tty buffer, not the UART: H5 consumer too slow |
| a dw `cyclic DMA unexpected error/xfer interrupt` message | the channel stopped itself (patch 0009 error path); reception stops until hci_uart is rebound |

### 8.6 Build result [B]

`sh kernel-boot/k612/build.sh`: `VERIFIED` (248 checks). `zImage-spike`
sha256 `c60bebab29ee68445d244d509175507db3f8f21abcb79c584ca4961929398ba1`,
4,382,885 bytes (was `d604f5c4...`, 4,382,841): the appended DTB grew by
44 bytes (the two properties); the kernel part has the same length
(4,375,176 bytes), byte identity with the previous kernel part was not
checked. `zImage-spike-i2cgpio2` `16029b5c...`, 4,382,881 bytes. Module
groups: in `bt` only `imx.ko` changed (`bdb9605c...`, 31,620 bytes, was
`596b9e21...`); new group `latency` (`p2000_latency.ko` `1150fd56...`,
9,304 bytes); `media`, `i2c`, `audio`, `audio-bus`, `hx170dec`,
`memalloc`, `p2000_hello.ko` and every `load-order.txt` are byte-identical
to the `d604f5c4` build. Still: load modules only from the build of the
image that runs.

### 8.7 Still unproven

Everything in 8.4; whether DMA mode removes the overruns at all (it moves
the deadline from 107 us to the 109 ms ring, so only a CPU hold-off longer
than that, or a DMA request problem, could still lose bytes); what holds
the CPU off for more than 0.2 ms (the probe is built to answer it, within
the limits of 8.3); the cause of the freeze of section 3.
