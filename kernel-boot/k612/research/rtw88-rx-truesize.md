# rtw88 USB receive: per-frame truesize and socket buffers

Labels: **[R]** read in source, **[B]** built and checked by `verify.sh`, **[I]** inferred. Nothing here has been
run on the unit; every hardware effect below is an expectation to measure.

Source: Linux 6.12.118 as the build uses it (pristine tarball, then patches 0008 and 0013). Line numbers are for the
pristine 6.12.118 file unless marked "patched".

## 1. Why every frame cost about 64 KiB

- **Receive URBs.** Four bulk-in URBs (`RTW_USB_RXCB_NUM`, `rtw88/usb.h:40`), each with an skb of
  `RTW_USB_MAX_RECVBUF_SZ` = 32768 bytes (`usb.h:33`) allocated with `GFP_ATOMIC` right before the URB is resubmitted
  (`usb.c:735`, filled at `usb.c:739-742`, from the completion handler `usb.c:753-772`). [R]
- **That skb is a 64 KiB allocation.** `__alloc_skb()` adds `skb_shared_info` to the size and `kmalloc_reserve()`
  rounds it with `kmalloc_size_roundup()` (`net/core/skbuff.c:580-606`, `:602`). Above `KMALLOC_MAX_CACHE_SIZE`
  (2 pages = 8 KiB with SLUB, `include/linux/slab.h:538,547`) that returns `PAGE_SIZE << get_order(size)`
  (`mm/slab_common.c:768-780`): 32768 + ~320 bytes becomes **65536, an order-4 block** of 16 contiguous pages.
  `truesize = SKB_TRUESIZE(size)` (`skbuff.c:381`) is about **65.7 KiB**. [R] (The atomic order-4 allocation is also
  what failed under page-cache pressure and motivated patch 0008.) [I]
- **One URB, several frames.** RX aggregation is turned on by the watchdog when either direction carries at least
  1 Mbit/s (`main.c:264-265`; for the 8821C `rtw_usb_dynamic_rx_agg_v1()`, `usb.c:889-908`, page threshold 5,
  timeout 0x20). So during CarPlay one URB carries several frames, each preceded by a 24-byte descriptor, optional PHY
  status (`drv_info_sz`) and `shift`, padded to 8 bytes. [R] (The unit of the threshold is not documented in the
  driver; the buffer length 32768 bounds the URB either way.)
- **Splitting.** `rtw_usb_rx_handler()` (`usb.c:664-726`) walks the buffer and, for every frame but the last,
  `skb_clone()`s the whole buffer (`usb.c:701`), then `skb_pull`/`skb_trim`s the clone to the frame and passes it to
  `ieee80211_rx_irqsafe()` (`usb.c:716`). A clone copies `truesize` (`C(truesize)`, `skbuff.c:1600`) and shares the
  data, so **every frame handed to mac80211 has truesize ≈ 65.7 KiB**, and the 64 KiB block stays allocated until the
  last frame cut from it is consumed (e.g. read from a socket). [R]
- **Nothing downstream fixes it.** For a unicast data frame to the AP itself mac80211 converts to 802.3 in place and
  passes the same skb up. [R, rx path not traced line by line] `skb_condense()` (`skbuff.c:6996-7013`, called by UDP
  only when the queue is half full, `net/ipv4/udp.c:1606-1607`) does nothing useful for a linear clone: it resets
  truesize from `skb_end_offset()`, which is still the 64 KiB buffer's. [R]

### The two symptoms

- **UDP (audio).** `__udp_enqueue_schedule_skb()` charges `skb->truesize` and drops when
  `sk_rmem_alloc + truesize > sk_rcvbuf` (`net/ipv4/udp.c:1580-1596`), counted as `UDP_MIB_RCVBUFERRORS`
  (`Udp6RcvbufErrors`, `net/ipv6/udp.c:730`). With the default `rmem_default` of 212992 bytes, **3 datagrams fill the
  socket** (212992 / 65.7 KiB = 3.2) whatever their size. That fits "three of four dropped with an empty queue":
  a burst of four arriving before the reader wakes loses one or more. [R for the accounting, I for the match]
  (`docs/KERNEL_612.md` estimates six packets from 32 KiB; the real charge is twice that.)
- **TCP (video).** `tcp_measure_rcv_mss()` sets `scaling_ratio = len * 256 / truesize`
  (`net/ipv4/tcp_input.c:233-244`), and the advertised window is `rcvbuf * scaling_ratio / 256`
  (`include/net/tcp.h:1526-1535`). With len ≈ 1448 and truesize ≈ 65.7 KiB the ratio is **5/256 (2 %)** instead of the
  default 128/256 (`tcp.h:1555`). With the unit's `tcp_rmem` default of 131072 that is a window of ~2.8 KiB, two
  segments; the phone stalls on zero windows (`TCPWantZeroWindowAdv` 65) and sends half the frame rate. Raising
  `tcp_rmem[1]` to 2 MiB gave ~43 KB of window, which was enough. [R for the formula, I for the numbers]

## 2. Upstream

- `e9048e2935f7` "wifi: rtw88: usb: Copy instead of cloning the RX skb" and `3e3aa566dd18` "wifi: rtw88: usb:
  Preallocate and reuse the RX skbs" (Bitterblue Smith, 2024-12-18, **in v6.14**). The first reports 40 % UDP loss in
  `iperf3 -R --udp` falling to 1-2 % with the copy; the second fixes exactly the 0008 failure (four failed 32 KiB
  allocations end reception) with a pool of 8 reused buffers, a retry work, and **moves the receive work to a `WQ_BH`
  workqueue** because a normal workqueue fell behind on a busy system and emptied the pool. [R: commit messages and
  `usb.c` at v6.13/v6.14/v6.18 fetched from GitHub]
- The receive code (`rtw_usb_rx_handler` to `rtw_usb_read_port_complete`) is **identical in v6.14 through v6.18**;
  v6.13 still clones. Later 6.14+ usb.c changes found (RX aggregation for 8821AU/8812AU, USB PHY configuration,
  constification, `flush_workqueue` removal) do not touch this path. [R]
- 6.12.118 (stable) does not carry either commit. [R]

## 3. What patch 0013 does

`kernel-boot/k612/patches/0013-wifi-rtw88-usb-copy-rx-frames-and-reuse-rx-buffers.patch`, applied after 0008 in
`inner.sh`. A backport of both upstream commits, with three deliberate differences. Patched line numbers. [B]

- **Copy per frame** (`usb.c:699-801` patched): each frame or C2H message is copied with
  `alloc_skb(skb_len, GFP_ATOMIC)` + `skb_put_data()` (`:745`), where `skb_len` = descriptor + PHY status + shift +
  frame. Frames above `desc + 32 + 11454` bytes are refused, as upstream. The 32 KiB buffer is returned to the pool
  (`rtw_usb_rx_put_buf()`, `:666`) after its last frame; never cloned.
- **Buffer pool**: 8 buffers (`RTW_USB_RX_SKB_NUM`, `usb.h:41` patched) allocated `GFP_KERNEL` at probe (`:1041`);
  `rtw_usb_rx_get_buf()` (`:679`) takes one from the pool and only when it is empty allocates a new 32 KiB buffer
  atomically. Excess buffers are freed when the pool is full; the pool is purged on deinit after the workqueue is
  destroyed (URBs were already killed by `rtw_usb_cancel_rx_bufs()`).
- **`WQ_BH` receive workqueue** (`:1030`), as upstream. GFP_KERNEL is no longer used in the handler, so softirq
  context is safe.
- **Difference 1, 0008 kept**: upstream, when neither the pool nor the allocator gives a buffer, parks the URB and
  retries from a work item (which re-queues itself while allocation keeps failing). Here, as in 0008, the URB's frames
  are dropped and the URB is resubmitted at once with the buffer it already had (`:830-846`): no URB is ever lost, no
  retry loop, no allocation needed. A URB with a bad length (< 24 or ≥ 32768) is likewise resubmitted with its own
  buffer instead of a fresh one. 0008 itself is unchanged and still applied first; 0013 rewrites the code it added.
- **Difference 2, bound check** (`:736`): a descriptor claiming more data than the URB delivered ends the walk through
  that buffer. Upstream only checks the maximum frame size and would then copy stale bytes from beyond the received
  data into a frame.
- **Difference 3, counters**: `rx_drop_nobuf` (URB contents dropped for want of a buffer), `rx_drop_nomem` (one frame
  dropped for want of a small skb), `rx_drop_bad` (rest of a buffer dropped, bad length); each rate-limited warning
  prints the running total. No debugfs (`CONFIG_RTW88_DEBUGFS` is off).

Resulting truesize [R for the formula, I for the frame sizes]: a 1500-byte MSDU arrives as ~1.6 KiB with descriptor
and 802.11/CCMP headers; plus `skb_shared_info` that is a `kmalloc-2k` object, **truesize ≈ 2.2 KiB** (2048 + the
aligned `sk_buff`), about 30x less. Small audio datagrams land in the 1 KiB or small-head caches (≈ 1-1.3 KiB). TCP
`scaling_ratio` becomes ≈ 1448 / 2240 = 0.65, above the 0.5 default.

### CPU cost on the Cortex-A5 [I, not measured]

Per frame the patch adds one small slab allocation (SLUB fast path) and a memcpy of at most ~1.6 KiB for a normal
frame. The data was just written by DMA and is cache-cold either way; the copy pulls it into cache once, and the IP
checksum and the copy to user space then read it from cache. What it removes: one order-4 (64 KiB, 16 contiguous pages)
atomic buddy allocation per URB — the expensive and failure-prone part, which under fragmentation means walking free
lists and possibly failing — and the `skb_clone` per frame (itself a slab allocation of an `sk_buff`). With the pool
the 64 KiB allocation disappears from the steady state entirely, and 64 KiB blocks no longer stay pinned while their
frames sit in socket queues. A ~1.5 KiB memcpy at a few hundred MB/s is a few microseconds; for 60 frames/s of video
plus audio (~1000-2000 frames/s at ~10 Mbit/s) that is on the order of 1 % of the CPU. Upstream measured throughput
going *up* (3 → 36 MiB/s torrent) on x86, not CPU cost. Running the handler in softirq raises its priority over user
tasks; whether that affects the UI, decoder or Bluetooth tty work (`flush_to_ldisc` runs in a normal workqueue) is not
known.

Memory: the pool pins 8 × 64 KiB = 512 KiB permanently (previously 4 × 64 KiB in the URBs plus every block still
referenced from a socket queue). [I]

### Upstream candidate?

The main change is upstream already. Differences 1 and 2 are small, independent fixes that could go to upstream
`rtw-next` on top of v6.14+: (1) "resubmit the URB with its own buffer instead of parking it" replaces
`rx_urb_work`; (2) "do not read past the received data" is a plain bound check. A 6.12 stable backport request for
the two upstream commits would also be reasonable (they fix real loss), but would need the WQ_BH part (6.9+) and the
`query_rx_desc` difference handled as here. [I]

## 4. Boot settings (initramfs/init)

- `echo openp2000 > /proc/sys/kernel/hostname` (LIVI's default car name was "(none)").
- `net.core.rmem_default = 524288`, `rmem_max = 1048576`, `net.ipv4.tcp_rmem = "4096 262144 2097152"`.

Reasoning [I]: with ~2.2 KiB per full-size frame the stock defaults (212992 / 131072) already hold far more than the
4 MiB workaround did before the patch (4 MiB / 65.7 KiB = 64 frames, ~90 KB of payload; stock 212992 / 2.2 KiB = ~95
frames). The new values add margin for a reader stalled by the slow CPU: ~230 full-size datagrams per UDP socket
(≈ 1.7 s of 1.5 Mbit/s audio), a TCP window starting at ≈ 166 KB (0.65 × 256 KiB; about 4x the ~43 KB that fixed
the video) and autotuned up to a 2 MiB buffer. These are caps, not allocations: memory is used only while data waits
in a queue, and what one stuck socket can pin (≤ 1-2 MiB) stays small next to the 16 MiB `min_free_kbytes` reserve
and the ~60 MB MemAvailable seen in the session. The unit's computed `tcp_rmem[2]` was 1350304; 2 MiB is above that
but well below the workaround's 6 MiB. If the patch does not deliver the expected truesize on the unit, these values
are lower than the workaround and the symptoms may return: that is what the measurement below must check.

## 5. What to measure on the unit

Run the same CarPlay session (media audio playing, continuous swiping) in two configurations: **A** the new image as
booted (sysctls above), **B** the new image with the old workaround applied by hand (`rmem_default = rmem_max =
4194304`, `tcp_rmem = "4096 2097152 6291456"`, then restart LIVI so new sockets pick it up). Optionally **C**: stock
sysctls (212992 / 131072) to see whether the patch alone suffices. For each, before and after ~2 minutes:

1. `/proc/net/udp6`: the `drops` column of the audio data socket (and its `rx_queue`).
2. `/proc/net/snmp6`: `Udp6RcvbufErrors`, `Udp6InDatagrams` — the loss fraction is the ratio of their deltas.
3. `/proc/net/netstat`: `TCPWantZeroWindowAdv`, `TCPToZeroWindowAdv`, `TCPRcvQDrop`, `TCPRcvPruned`,
   `TCPRcvCollapsed`.
4. Decoded pictures per second during swiping (the sampler used on 2026-11-22; target ~60 with `projectionFps` 60).
5. `/proc/net/sockstat` and `sockstat6`: `mem` for TCP and UDP (in pages) — expected to fall sharply for the same
   traffic, because queued frames are now charged ~2 KiB not ~66 KiB.
6. `/proc/meminfo` `MemAvailable`, `MemFree`; `/proc/buddyinfo` (order ≥ 4 free blocks, to see fragmentation without
   the per-URB order-4 allocations); `/proc/slabinfo` `kmalloc-2k`/`kmalloc-1k`/`skbuff_head_cache` if slabinfo is
   readable — trend over the session.
7. `dmesg | grep 'rtw_8821cu.*rx:'`: the new counted messages (`no memory for a new buffer`, `no memory for a frame`,
   `bad frame length`). Expected: none in normal use; any line gives the cumulative count.
8. Interface counters for comparison: `/proc/net/dev` wlan0 `drop`, and `iw dev wlan0 station dump` rx bytes/packets.
9. CPU: `top`/`/proc/stat` softirq share during the session (the receive work now runs in softirq), plus the UART
   overrun and H5 error counters (`ark_rx_stats`, `hdev->stat.err_rx`) to check the Bluetooth link is not disturbed.

A quick check of the truesize itself, without CarPlay: `iperf3 -u` (or any UDP sender on a phone or laptop on the AP)
to a socket on the unit with a small `SO_RCVBUF`, comparing `Udp6RcvbufErrors` with the old image, would show the
~30x difference directly.

## 6. Unproven

- Any effect on the unit: the patch is built, not run. In particular that the copy keeps up at CarPlay rates on the
  Cortex-A5, that the WQ_BH change does not disturb Bluetooth (tty work) or the UI, and that the pool rarely empties.
- The truesize numbers depend on frame and descriptor sizes inferred from the code; the slab size class actually used
  is not observed.
- Whether audio smoothness and 60 fps video hold with the new sysctls rather than the 4 MiB workaround (section 5,
  A vs B).
- Whether the remaining Siri reply problem (`livi-speech-audio-silent.md`) is related; its capture showed no packet gap,
  so probably not. [I]
- The RX aggregation threshold unit (how many frames per URB) is not known.

## 7. Related key-map change (initramfs/init)

The listener's default map is now `03:RotateLeft,04:RotateRight,01:Up,02:Down,0c:Left,0d:Right,05:Enter,06:Back,
09:Next,08:Previous,17:Voice`; `p2000.keymap=` still overrides it. `p2000-mculisten` (`k419/tools/mculisten.c:155-168`)
splits the `map=` argument in place by writing NUL over each comma, which is why `ps` showed the entries
space-separated: it is still one argument. Not edited here, but now stale or affected: `unit.sh livi-key` only accepts
`Left|Right|Up|Down|Enter|Back|Home`, and the older Slint UI of the OpenP2000 fork of LIVI started by `unit.sh livi-612` reads the FIFO
directly; if it knows only `Left`/`Right`, rotation (`RotateLeft`/`RotateRight`) will not move it. `research/livi-key-bridge.md`
("The default listener map") and `mculisten.c`'s header comment still describe the old default.
