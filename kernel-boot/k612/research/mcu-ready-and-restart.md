# MCU ready sender and restart handler (2026-12-06)

Two pieces for a 6.12 that starts from a cold boot instead of a kboot jump:
a one-shot sender of the MCU ready command (13/59) and a restart handler
through the ARK watchdog. Both are built and host-tested only; **nothing has
run on the unit and nothing has been sent to the MCU.** Both stay off until
other owners apply the snippets below with the user's approval.

Labels: **[V]** verified in a file (path:line), **[I]** inference,
**[U]** unknown. `validation/…` paths are the local, ignored working notes in
the main checkout, not in Git.

Files:

- `kernel-boot/k612/tools/p2000-mcu-ready.c`, the tool
- `kernel-boot/k612/tools/p2000-mcu-ready-test.py`, its host test (pty)
- `kernel-boot/k612/src/ark-restart/` (`ark-restart.c`, `Kbuild`, `Makefile`)
- `kernel-boot/k612/install/extra-modules.txt` (one line: that directory)

## 1. The 13/59 frame

Wire bytes: **`fa 00 13 59 02 02 00 b0 af`** (9 bytes).

| Byte | Value | Meaning | Source | Confidence |
| --- | --- | --- | --- | --- |
| 0 | `fa` | start | `docs/vendor-system/MCU.md:123`; `kernel-boot/k419/tools/mculisten.c:21-22` (format), validated on 63 received frames (`kernel-boot/README.md:750`) | [V] |
| 1 | `00` | sequence | stock builds every SoC→MCU frame with a literal 0 (`validation/mcu-soc-protocol-20261119/linux-side.md:54-55`, `makeProtocolPackage(...,0,0x13,0x59,buf,2)` in `CarA300::sendReadyData` @0x52364, line 63) | [V] that stock sends 00 (static code); [U] whether the MCU checks it at all (only "bad checksums are dropped", `docs/vendor-system/MCU.md:127-128`). 00 is what stock sends, so it is the safe value either way. |
| 2 | `13` | group | `docs/vendor-system/MCU.md:123,133` | [V] |
| 3 | `59` | command | same | [V] |
| 4 | `02` | payload length | `linux-side.md:63` (`makeProtocolPackage(…, buf, 2)`) | [V] |
| 5 | `02` | ProductType: `(ProductType bit0) ? 01 : 02`; P260 config ProductType = 2 | `linux-side.md:63` | [V] code, [V] config value from the stock config files as read then; [U] whether the MCU reads this byte at all |
| 6 | `00` | fixed | `linux-side.md:63` | [V] |
| 7 | `b0` | XOR of bytes 0..6 (`fa^00^13^59^02^02^00`) | rule `linux-side.md:49-50` (`getProtocolCheckSum(buf,0,total-2)`), `mculisten.c:21-22,253-256`; recomputed by the tool | [V] |
| 8 | `af` | end | same | [V] |

The tool computes the frame from these fields and refuses to run if the
result differs from the documented bytes (`p2000-mcu-ready.c`, `frame()` and
the `documented[]` check). Why one frame is enough: 13/59 sets the MCU's RAM
ready flag `0x20000010`; only MCU initialisation clears it (`docs/vendor-system/MCU.md:133,140-143`) [V static].
Stock sends it 2–3 times at 300 ms and is never stopped by a reply
(`linux-side.md:63`); the tool sends once, as asked. Whether 13/59 alone
enables key reports on this MCU build is [I] (`linux-side.md:126-131,209-214`).

**What a capture must show to close the [U]s.** No byte is guessed, but two
are unconfirmed on the MCU side. The cheapest proof needs no sniffer: after a
cold start with the opt-in file, `/var/log/mcu.log` (the listener) should show,
within about 100 ms of the send, an `rx 13/32` "version" frame
(`bmwCIC_250707…`, `docs/vendor-system/MCU.md:133`), then the announcement sequence ending
in 13/30 "end of announcements", then 13/21 keys on the controller. A 13/32
reply proves seq 00, length, payload and checksum were all accepted. A
SoC-TX-line capture under stock (logic analyser on uart2 TX) showing the
first frame equal to these 9 bytes would independently confirm the stock
bytes.

## 2. Transmit path on 6.12 (why `--send` cannot work on today's DTB)

- [V] The MCU node is `serial@e8000000`, `compatible = "arm,sbsa-uart"`,
  with **`p2000,rx-only`** (`kernel-boot/k612/ark1668-p2000-spike.dts:252-259`).
- [V] With that property, `pl011_start_tx` discards the whole transmit FIFO
  with `uart_xmit_advance()` (`kernel-boot/k612/patches/0002-amba-pl011-p2000-rx-only.patch:26-35,43`).
  [V] In 6.12.118 `uart_xmit_advance()` also does `up->icount.tx += chars`
  (`include/linux/serial_core.h:835-841`, read from the kernel.org tarball,
  sha256 as in `build.sh`). So on 6.12 **the `tx:` counter in
  `/proc/tty/driver/ttyAMA` counts discarded bytes**; unlike 4.19 (patch
  `k419/patches/0005`, transmitter never enabled), a non-zero `tx:` there does
  not mean a byte left the SoC, and a write "succeeds" while sending nothing.
  The tool therefore refuses (exit 3) when the port's `of_node` has
  `p2000,rx-only`.
- [V] As SBSA, the driver never programs baud, line control or `UARTCR`:
  `sbsa_uart_startup` = `pl011_hwinit` (interrupt clear/mask only) +
  IRQ + RX interrupts (`drivers/tty/serial/amba-pl011.c:1879-1899`, 6.12.118).
  So TXE/RXE, 115200 8N1 and the pin mux are whatever ran before.
  After a kboot jump that is stock's setup (which transmits). **After a cold
  start straight into 6.12 it is whatever U-Boot left: [U].** If U-Boot does
  not set up uart2, neither the listener nor the sender works. To check
  (needs approval: a read-only `/dev/mem` read on the unit): uart2 registers
  at 0xE8000000 +0x24 IBRD, +0x28 FBRD, +0x2C LCR_H, +0x30 CR after a cold
  start, compared with the same after a kboot jump.
- Coexistence with the listener: init's `mcu_listen` finds the ttyAMA whose
  device is `*e8000000*` and runs `p2000-mculisten` on it
  (`kernel-boot/k612/initramfs/init:180-188`), which opens it
  `O_RDONLY|O_NOCTTY|O_NONBLOCK` and sets raw 115200 8N1, no flow control
  (`kernel-boot/k419/tools/mculisten.c:201-212`) [V]. The tool opens its own
  `O_WRONLY` descriptor (a tty may be open several times; neither side sets
  `TIOCEXCL`), never reads, never flushes input, sets exactly the
  listener's termios (identical values, so neither undoes the other), then
  `tcflow(TCOON)`, writes 9 bytes, `tcdrain` with a 2 s limit, closes. The
  listener keeps the port open, so the tool's close does not shut the port
  down [I, tty refcount].
- Hazard found by the host test [V on a pty, I for the UART]: on a port still
  in default cooked mode, (a) `IXON` makes every received `0x13` (every
  group-13 MCU frame) an XOFF that stops output and is removed from the input,
  and (b) `ECHO` sends received MCU bytes straight back. The tool fixes (a)
  for itself; (b) happens before any tool runs. Once `p2000,rx-only` is gone,
  the window between the listener's `open` and its `tcsetattr` could echo MCU
  bytes to the MCU. It is short and the MCU sends rarely (13/13 every ~8 s),
  but it is not zero. Options for the kernel owner: keep `rx-only` and add a
  narrower gate, or set raw default termios for that port in patch 0002.

## 3. Host test

`python3 -I kernel-boot/k612/tools/p2000-mcu-ready-test.py [host-binary]`
(compiles the tool with `cc` when no binary is given). 17 checks, all passing
on macOS (cc) and in `p2000-k419:0.3` (gcc 12, Linux pty) on 2026-12-06:

- default, `--dry-run`, `--send --dry-run`, `-n --send`: frame printed,
  **zero bytes** written to the pty given with `--tty`;
- `--send` on a cooked pty with `IXON` after the "MCU" sent a 13/13 frame
  (two XOFF bytes): exactly `fa 00 13 59 02 02 00 b0 af`, nothing else; port
  left raw;
- `--send` on a raw pty (listener settings) with an MCU frame waiting: exactly
  the 9 bytes, and the waiting frame is still unread for the listener;
- bad arguments: exit 2, nothing written.

It does not test the device-tree checks (`/sys/class/tty/*/device/of_node`
does not exist for a pty; the tool says so and skips the check) or real
UART timing. The ARM static build also compiles with `-Wall -Wextra -Werror`.

## 4. Proposed integration (off by default; for the owners to apply)

**Build glue (`inner.sh` owner)**, next to the other tools and the
initramfs list:

```sh
arm-linux-gnueabihf-gcc -static -O2 -Wall -Wextra -Werror -o "$O/p2000-initramfs/p2000-mcu-ready" /k612/tools/p2000-mcu-ready.c
arm-linux-gnueabihf-strip "$O/p2000-initramfs/p2000-mcu-ready"
gcc -O2 -Wall -Wextra -Werror -o "$O/p2000-mcu-ready-host" /k612/tools/p2000-mcu-ready.c
python3 -I /k612/tools/p2000-mcu-ready-test.py "$O/p2000-mcu-ready-host" > /out/mcu-ready-test.txt 2>&1 || { cat /out/mcu-ready-test.txt >&2; exit 1; }
```

and in `initramfs.list`:

```
file /bin/p2000-mcu-ready $O/p2000-initramfs/p2000-mcu-ready 0755 0 0
```

The module, like `p2000mod`:

```sh
rm -rf "$O/ark-restart" && cp -r /k612/src/ark-restart "$O/ark-restart"
make -s -C "$S" O="$O" M="$O/ark-restart" W=1 modules
cp "$O/ark-restart/ark-restart.ko" /out/modules/
```

**Autostart step (`initramfs/p2000-autostart` owner)**, in `main()` right
after `settings_show > /run/p2000-openmmi.conf` (the listener is already
running from init, so the MCU's 13/32 reply lands in the same log). The
header line "Nothing is ever sent to the MCU" must then say "unless
/etc/openp2000/mcu-ready.enable exists in the stick root":

```sh
	# 0: the MCU ready command (13/59, one frame), only with an explicit opt-in
	# file in the stick root. Exit 3: the port is still receive-only (DT).
	if [ ! -f "$ROOT/etc/openp2000/mcu-ready.enable" ]; then
		mark mcu-ready "off (no /etc/openp2000/mcu-ready.enable)"
	else
		p2000-mcu-ready --send >> /var/log/mcu.log 2>&1; rc=$?
		case $rc in
		0) mark mcu-ready sent ;;
		3) mark mcu-ready "failed (port is receive-only in the device tree)" ;;
		*) mark mcu-ready "failed (exit $rc)" ;;
		esac
	fi
```

The stick root is a squashfs, so the flag means rebuilding it; a file in the
stick's top directory (`/mnt/mcu-ready.enable`, like `p2000-autostart.off`)
would be easier to toggle. The user should choose.

**DTS (owner of `ark1668-p2000-install.dts`).** Restart node, as Limcet's
4.19 `arch/arm/boot/dts/ark1668.dtsi:516-522` (the interrupt is described but
unused):

```dts
	/*
	 * ARK watchdog timer. Only the ark-restart module (src/ark-restart) binds
	 * it, as the restart path; it is never armed as a watchdog.
	 */
	watchdog@e4b00000 {
		compatible = "arkmicro,ark-wdt";
		reg = <0xe4b00000 0x20>;
		interrupt-parent = <&vicl>;
		interrupts = <3>;
		clocks = <&pclk>;
	};
```

For `--send` to reach the MCU, `p2000,rx-only` must also be removed from
`serial@e8000000`: a separate decision for the user (section 2, echo hazard).

## 5. Restart handler

**Register sequence** (`ark_restart()` in `src/ark-restart/ark-restart.c`),
base 0xE4B00000 (`ark1668.dtsi:518`):

| Step | Write | Source |
| --- | --- | --- |
| 1 | `WTCON (0x00) = 0` | 4.19 `drivers/watchdog/ark_wdt.c:191-192` ("disable watchdog, to be safe") |
| 2 | `WTPSR (0x04) = 1`, `WTCNT (0x08) = 63300` | 4.19 `ark_wdt_set_timeout(wdd, 100)` for SOC_ARK1668 (`ark_wdt.c:199-200`, computation `:138-166`): freq = ⌈81 000 000/128⌉ = 632 813, count = 100 × ⌈632 813/1000⌉ = 63 300 ≤ 0xFFFF, divisor 1. pclk 81 MHz from the 6.12 DTS (`ark1668-p2000-spike.dts:83-88`). ≈100 ms. |
| 3 | `WTRCR (0x14) = 1` | not in 4.19; the stock 3.4 kernel's `ark_wdt_reboot` writes it (`validation/mcu-soc-protocol-20261119/kernel/board_wdt_carback.txt:232-242`). Meaning [U] (reset-pulse length is a guess). |
| 4 | `WTCON = ENABLE \| RSTEN \| DIV128 = 0x33` | 4.19 `ark_wdt.c:203-205`, bits `:29-36` |
| 5 | `mdelay(3000)` | 4.19 `ark_wdt.c:218-219` |

The ARK1668E-only branch (reset GPIO, SOFT_RSTA/B at 0xE4900000+0x74/0x78,
`ark_wdt.c:194-216`) is not used: `ark1668_defconfig` sets `SOC_ARK1668`, not
`SOC_ARK1668E` [V `arch/arm/configs/ark1668_defconfig:19`]. Stock 3.4 does
the same in a different order: `WTCON |= 0x32`, `WTPSR = 0x80`,
`WTCNT = 0x25`, `+0x10 = 0`, `WTRCR = 1`, `WTCON |= 1`
(`board_wdt_carback.txt:232-265`), reached from `ark1680_restart` except for
mode `'s'` (`:205-213`). The module uses those stock values for WTPSR/WTCNT
when the node has no clock.

Not ported, on purpose: the watchdog device, ping, timeout, IRQ handler and
4.19's start-at-probe (`ark_wdt.c:333`, which arms it in interrupt mode with
`soft_noboot=1`). Probe writes nothing; it reads WTCON once for the log and
registers `devm_register_sys_off_handler(SYS_OFF_MODE_RESTART, 128, …)` (the
6.12 API, `include/linux/reboot.h:149`; priority 128 as 4.19's
`watchdog_set_restart_priority(&wdt->wdd, 128)`, `ark_wdt.c:323`). It matches
`arkmicro,ark-wdt` and suppresses sysfs unbind. 6.12 has no other restart
handler (the machine description has no `.restart`,
`kernel-boot/k612/src/mach-arkmicro/ark1668.c`), so today `reboot` ends in
"Reboot failed -- System halted" [I].

**What the SoC-only reset means for the MCU.** The watchdog resets the SoC;
nothing in the MCU analysis shows an input from the SoC or a SoC reset line
(`docs/vendor-system/MCU.md:150-152`) [V static], so the MCU keeps running [I] and its
ready flag stays as it was: set if stock or our 13/59 set it before, unset
after a cold start where nothing sent it. Consequences: (1) keys keep working
across a `reboot` once the flag is set; (2) a `reboot` cannot reproduce the
cold-start case, so testing the ready sender needs a real MCU restart
(ignition cycle long enough for the MCU to reinitialise, or an MCU reset);
(3) sending 13/59 again after a restart is harmless by the static analysis:
with ready already 1 the MCU only replies 13/32 and does not restart its
announcements (`docs/vendor-system/MCU.md:133`) [V static]. Open: whether waking from the
MCU's STOP mode at ACC-on goes through MCU initialisation (clears the flag)
[U], and the unexplained reset about 25 s after stock userspace was killed
(`docs/vendor-system/MCU.md:158-163`); this module does not touch that.

## 6. Compile status

Compiled on 2026-12-06 in a throwaway container (`p2000-k419:0.3`, its own
volume `p2000-arkrestart-check-1796527151`, removed afterwards; no shared
build volume used): kernel.org 6.12.118 (sha256 `0830846…a5a5`, as
`build.sh`), `.config` = `kernel-boot/build/k612/config` through
`olddefconfig` (on a pristine tree, so `ARCH_ARKMICRO` was dropped;
multiplatform ARMv7), `modules_prepare`, then `M=… W=1` with `-Werror`:
**no warnings**, `ark-restart.ko` built, vermagic `6.12.118 mod_unload ARMv7
p2v8` = `kernel-boot/build/k612/p2000_hello.ko`. modpost ran with
`KBUILD_MODPOST_WARN=1` because there was no `Module.symvers` (no vmlinux);
all symbols are standard exports. **Not loaded or run anywhere.**
The tool: static ARM build and host build with `-Wall -Wextra -Werror`.

## 7. Open questions

1. Does uart2 transmit (and receive) after a cold start into 6.12, given
   SBSA mode inherits U-Boot's setup? (section 2)
2. Remove `p2000,rx-only`, or a narrower kernel gate, and the echo window.
3. MCU acceptance: does a 13/32 follow our frame (closes seq/payload [U]s)?
   Is 13/59 alone enough for keys, or is 16/70 also needed?
4. Is one frame enough, or should the tool repeat like stock (3× at 300 ms)?
5. Flag file location: stick root `/etc/openp2000/` versus stick top directory.
6. Does the watchdog reset actually fire with these values on the unit
   (WTPSR semantics and WTRCR meaning [U])? Test: `reboot` after loading the
   module, with approval.

## 8. Transmit gate for the send-capable install kernel (2026-12-06, later)

The user chose the send-capable kernel for the first flash. This section
closes the echo window from section 2 and replaces the section 4 DTS advice
for the mcutx variant. It is install-only:
`patches/install-mcu-tx-gate.patch` applies on top of patch 0002, which the
spike tree already has. Nothing the spike or perf builds apply has changed.
Tool and host test: `tools/p2000-mcu-ready.c`, `tools/p2000-mcu-ready-test.py`.
Nothing has run on the unit.

### 8.1 Mechanism

- **Device tree.** A node with `p2000,tx-gate` gets a gate. Without it
  nothing changes: `p2000,rx-only` alone still discards everything and has no
  gate. With `p2000,tx-gate` the port discards exactly as `rx-only` does,
  unless the gate is open. That holds even if `rx-only` is missing, so a
  forgotten property fails closed. The mcutx device tree should therefore
  keep `p2000,rx-only` and add `p2000,tx-gate`. Then a kernel without this
  patch, with the gate DTB, still cannot transmit.
- **The gate.** `/sys/class/tty/ttyAMAn/p2000_tx_gate` sits on the tty
  device, through the port's `attr_group`. Mode is 0600
  (`DEVICE_ATTR_ADMIN_RW`), and the store also checks `CAP_SYS_ADMIN`. The
  gate is closed at every boot (kzalloc state). Only these writes are
  accepted:
  - `open N`, with 1 ≤ N ≤ 64. Anything else (`1`, `open`, `open 0`,
    `open 65`, `open 9 x`, `OPEN 9`) gets EINVAL.
  - `close`.

  `open` is refused with EBUSY:
  - if the gate is already open;
  - unless UARTFR shows the transmit FIFO empty (TXFE) and BUSY clear.

  When `open` succeeds, the driver discards whatever is queued and records
  that count as `stale`. The gate closes by itself after 1 s (delayed work).
  `close` discards anything still queued, waits up to about 20 ms for the
  line to go idle, and records `idle`.
- **Reading the attribute** gives one of:
  - `open budget=N sent=S dropped=D stale=X`
  - `closed sessions=K sent=S dropped=D stale=X idle=I` (the last session)
- **Kernel log.** Every open and close is logged by the driver. Examples:
  - `p2000 tx gate open: budget 9 bytes, 0 stale bytes discarded`
  - `p2000 tx gate closed (request|timeout|remove): 9 bytes sent, 0 dropped, transmitter idle`
- **Budget.** `sent` counts bytes written to UARTDR while the gate is open.
  Once `sent` reaches N, the rest is discarded and counted in `dropped`.
  At most N bytes can leave per opening.

### 8.2 Why nothing written while closed can leak (6.12.118 sources, with patch 0002 applied)

1. **Only one function writes UARTDR on this port: `pl011_tx_char`.**
   - It is called only from `pl011_tx_chars` (`amba-pl011.c:1442-1497`).
   - SBSA has no DMA: `sbsa_uart_startup` never sets up DMA (`:1879-1899`), so
     `pl011_dma_tx_start` falls back to PIO.
   - SBSA has no `break_ctl` (`sbsa_uart_pops`, `:2303-2320`).
   - The console is off (`SERIAL_AMBA_PL011_CONSOLE` is not set in
     `build/k612/install/config`), and `CONSOLE_POLL` is off.
2. **The room check covers both entries into `pl011_tx_chars`.**
   - `pl011_tx_room()` is 0 while the gate is closed or its budget is spent.
     Both `pl011_start_tx` and `pl011_tx_chars` check it first, so this
     covers start_tx and the TX interrupt.
   - When the room is 0, the transmit kfifo and `x_char` are discarded and TX
     interrupts are masked.
   - The loop checks the room again before every byte.
   - `uart_write` puts bytes into the kfifo and calls `__uart_start` under
     the same port lock (`serial_core.c:613-668`). So bytes written while the
     gate is closed are discarded on arrival, unless the tty is stopped.
3. **Bytes held in a stopped tty.** With `uart_tx_stopped` set, `start_tx`
   is not called and the bytes stay in the kfifo. They are cleared:
   - by the tool's `tcflush(TCOFLUSH)`, which resets the kfifo in
     `uart_flush_buffer` (`serial_core.c:670`);
   - and again, under the port lock, by `open` (`stale`).

   Nothing is in the hardware FIFO either: no path writes UARTDR while the
   gate is closed (point 1), and `open` requires TXFE with BUSY clear.
4. **Echo still pending in n_tty.** It goes to the driver on the next write
   (`n_tty_write` → `process_echoes`, `n_tty.c:2375-2376`), and only
   `L_ECHO` adds new echoes. So the tool first switches the termios to raw,
   with no ECHO. It then does an empty `write(fd, buf, 0)`: `iterate_tty_write`
   still calls the ldisc's write with size 0 (`tty_io.c:1010-1018`), which
   flushes pending echo into the closed gate, where it is discarded. Then
   `TCOFLUSH`, and only then `open 9`.
5. **Stray writers while the gate is open** (under 1 s, with the tool's
   termios raw) are limited by the budget. Any stray byte makes the total
   more than 9, so `dropped` > 0 and the tool fails with exit 4. At most 9
   bytes can ever leave per opening.

### 8.3 Tool (`--send` on a gated port)

1. Open the tty and set the listener's raw termios.
2. `tcflow(TCOON)`, the empty write, then `TCOFLUSH`.
3. Write `open 9`, then read the gate back: it must say `open budget=9 sent=0`.
4. Write the 9 bytes.
5. `tcdrain`, at most 2 s. The kernel's `pl011_tx_empty` says the FIFO is
   empty only when neither BUSY nor TXFF is set.
6. Write `close`, then read the gate back. It must say `closed … sent=9 dropped=0 idle=1`.

The gate is closed on every path after it was opened.

Exit codes:

| Exit | Meaning |
| --- | --- |
| 1 | The gate did not open or could not be reached; nothing was written. |
| 3 | A device tree port without a gate: receive-only, or ungated. A send is refused. |
| 4 | The gate's report is wrong, or the gate is not closed. |

A tty with no device tree node (a pty) is still written directly.
`--gate-file PATH` exists only for the host test.

### 8.4 Results

- **W=1 compile** in a throwaway container with its own volume (removed):
  - kernel.org 6.12.118 with the spike patches in `inner.sh` order
    (0002 0003 0004 0012 0005 0011 0006 0007 0008 0013 0009), then this patch
    (`git apply` and `patch -p1` both clean);
  - mach-arkmicro hooked in, `build/k612/install/config`,
    `make W=1 drivers/tty/serial/amba-pl011.o`;
  - **no warnings** (a const warning in the first draft was fixed). The
    0002-only baseline is also clean. sha256 of the patch:
    `01444c9a…779e`.
- **Host test:** 34 checks, 0 failed, on macOS and in `p2000-k419:0.3`.
  The 17 earlier checks still pass. The 17 new ones use `GateSim`: a FIFO
  that plays the attribute and counts the bytes the pty receives while
  "open". They check:
  - exactly the frame inside the window and nothing outside it, on a raw
    port and on a cooked IXON port after an MCU frame;
  - the command order `open 9` then `close`;
  - a gate that does not open: exit 1, nothing written, closed anyway;
  - a report of 8 sent, of 1 dropped, or of a busy transmitter: exit 4;
  - a gate that stays open: exit 4, "GATE NOT CLOSED";
  - an unreachable gate: exit 1.
- **End-to-end in QEMU** [V, emulated PL011, not the ARK UART]. Harness in
  the scratch folder, not in Git: the patched kernel for `virt` (cortex-a15),
  with the QEMU PL011 rebound as `arm,sbsa-uart`. Its output went to a host
  FIFO, and the input `ECHO-ME\r` XOFF XON was queued at boot; whether QEMU
  delivered that input before the tty opened is [U]. The guest:
  - holds the tty open in default cooked mode (ECHO, IXON);
  - writes `STRAY-WRITE-1` and `STRAY2`;
  - stops the tty with `tcflow(TCOOFF)`, queues `STALE`, opens the gate by
    hand, then restarts output: stale=5, sent=0;
  - tries 6 bad commands (all refused) and a double open (refused);
  - waits out the 1 s timeout (it closed);
  - opens a budget of 3 and writes `OVERBUDGET`: sent=3, dropped=7;
  - runs `p2000-mcu-ready --send`: rc 0, `closed sessions=4 sent=9 dropped=0 stale=0 idle=1`;
  - writes `STRAY-AFTER`.

  Bytes on the wire, all of them: `4f 56 45` (the deliberate 3-byte budget
  test) followed by `fa 00 13 59 02 02 00 b0 af`.

  | Device tree | Gate | Tool | Bytes out |
  | --- | --- | --- | --- |
  | `rx-only` + `tx-gate` | yes | rc 0 | above |
  | `rx-only` only | none | rc 3 | none |
  | `tx-gate` only (fail-closed case) | yes | rc 0 | identical to the first row |

  `/sys/class/tty/ttyAMA0/device/of_node/` lists the properties, confirming
  the tool's of_node check.

  A first run showed the gate still open after its timeout and one stray
  write leaking 4 bytes within the budget. The cause was the test kernel,
  not the gate: `COMPAT_32BIT_TIME` was off, so the static armel BusyBox
  `sleep` returned at once. With it on, the timeout closes on time.

### 8.5 Integration notes for the build owner (not applied; `install/` is not mine)

- **`install/inner.sh`.** After the spike tree is copied, apply once and
  idempotently, for every install build (`VARIANT` install or nand, either
  `MCU_TX`). The zImage is shared, and the DTB decides whether a gate exists:
  ```sh
  grep -q 'p2000,tx-gate' "$S/drivers/tty/serial/amba-pl011.c" ||
    (cd "$S" && patch -s -p1 < /k612/patches/install-mcu-tx-gate.patch) || die "install-mcu-tx-gate.patch does not apply"
  grep -q 'p2000,tx-gate' "$S/drivers/tty/serial/amba-pl011.c" || die "tx gate missing"
  make -s -C "$S" O="$O" W=1 drivers/tty/serial/amba-pl011.o > $OUTD/w1-pl011.log 2>&1   # verify: empty
  ```
  The scratch tree is reused, so the `grep` guard matters: `/src/.copied`
  copies again only when the spike image changes.
- **`install/ark1668-p2000-install-mcutx.dts`.** Keep `p2000,rx-only` and add
  the gate. That means replacing `/delete-property/ p2000,rx-only;` with:
  ```dts
  	serial@e8000000 {
  		p2000,tx-gate;	/* discard unless p2000_tx_gate is open (patches/install-mcu-tx-gate.patch) */
  	};
  ```
  Uart2 control 0x301 stays. The NAND mcutx DTS includes this one.
- **`install/verify.sh`.**
  - For every DTB, `p2000,rx-only` must be present.
  - For mcutx, `p2000,tx-gate` must be present; for the others it must be
    absent.
  - The mcutx-versus-install diff becomes: one added line `p2000,tx-gate;`,
    the model, and the uart2 rmw 0x301.
  - The built tree holds the patch: `grep -c p2000_tx_gate amba-pl011.c` is
    non-zero.
  - `System.map` has `p2000_tx_gate_store` and `pl011_tx_room`.
  - `w1-pl011.log` is empty.
  - `mcu-ready-test.txt` has 0 failed and at least 34 `ok`. Raise the
    current 17 threshold.
- **Default closed on the unit**, during the rehearsal, read-only:
  - `cat /sys/class/tty/ttyAMA*/p2000_tx_gate` shows `closed sessions=0 sent=0 dropped=0 stale=0 idle=0`;
  - the kernel log shows `transmit gate: … (closed now)`;
  - with the install (non-mcutx) DTB there is no attribute.
- **`install/p2000-autostart`.** Exit 4 means the gate's count after the send
  was wrong: report it, do not retry. Suggested line:
  `4) mark mcu-ready "failed (gate reports a wrong byte count; see /var/log/mcu.log)" ;;`.
  Exit 3 now also means "no gate". The tool refuses the currently committed
  mcutx DTB (no `rx-only`, no gate) on purpose, so the DTS change above is
  required before the first send.
- **Cost:** about 2.5 KiB of source and a few hundred bytes of text. Not
  measured against the 4 MiB limit.

### 8.6 Open

- The ARK UART's FR bits (TXFE bit 7, BUSY bit 3) are assumed
  PL011-compatible, as everywhere else in 6.12 [I]. On the unit, the `idle=1`
  after a send would confirm it.
- The QEMU input delivery is [U], so the echo-while-closed case is proven by
  the code argument (8.2, points 1–2) and the cooked-mode stray writes,
  not by an observed echo.
- The 1 s timeout and the 64-byte maximum are choices, not requirements.
