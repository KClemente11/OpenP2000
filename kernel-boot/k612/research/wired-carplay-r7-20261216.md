# Wired CarPlay on the combined test build (2026-12-16)

The combined test image (branch `feature/wired-wifi-setup` at 5e9d38b, fork
patches 0001-0012, wired CarPlay on) was installed on the car. With an iPhone
on the unit's USB port by a data cable, wired CarPlay did not start; CarPlay
ran over Wi-Fi instead. Logs were read over SSH (read-only, with the owner's
password) after the attempt. The raw logs stay local: they carry the phone's
USB serial number.

## What changed since r6

- No `int hwep alloc failed` and no `usb_submit_urb returned -28`: the
  bulk-only NCM link (fork patch 0010) leaves the notification endpoint
  alone, and every endpoint the helper opened got a hardware endpoint.
- No flicker: Bluetooth waited for the cable, and wireless CarPlay started
  only after the cable had given up.

## Timeline (seconds since start)

| Time | CarPlay helper | Kernel |
| --- | --- | --- |
| 1.8 | | iPhone enumerated on bus 1 (external port, `musb-hdrc.0`) |
| 25.9 | phone on the cable; Bluetooth waits for wired CarPlay | |
| 26-27 | | disconnect and re-enumeration (the phone's switch to the CarPlay configuration) |
| 27.7 | usbmux up, opening the lockdown (carkit) session | |
| 28.3 | NCM up on `cpusb0` (bulk 0x88 in, 0x06 out) | |
| 31.4 | "the phone has not taken a frame for 3 s" (NCM OUT pending) | |
| 37.9 | lockdown session timed out; the helper resets the device | `Could not flush host TX3 fifo: csr: 3003` from a usbfs URB kill |
| 38.5-39.0 | usbmux, CarKit, iAP2 identification and MFi authentication all succeed; the phone's configuration now has **no NCM function**, so `CarPlayStartSession` is not sent | |
| 71.3 | phone gone | `ep2 RX three-strikes error` (6x), `ep3 RX three-strikes error`, disconnect |
| 76-81 | wireless CarPlay starts and runs | |

TXCSR 0x3003 is MODE | DMAENAB | FIFONOTEMPTY | TXPKTRDY: a packet loaded in
the FIFO and armed, which the phone was NAKing. Flushing an armed TX FIFO
while the device NAKs does not work on this core (mainline carries the same
FIXME for AM335x), and the packet stays.

## What it shows

- Everything the host only receives works, and the bulk traffic of the
  iAP2 handshake works too, **as long as the NCM link is not running**
  (38.5-39.0 s, after the reset, with no NCM function).
- With NCM running, both OUT streams stall: the NCM frames (from 28.3 s) and
  the lockdown session (timed out at 37.9 s).
- r6 showed the same family: a failed flush on TX4, RX three-strikes errors,
  a lockdown timeout, and a disconnect about 22 s after enumeration.

So the host driver does not cope with the phone's usbmux and NCM endpoints
being active together. Which mechanism is not known yet [inferred, not read]:

1. **Shared hardware endpoint.** The FIFOs are fixed in silicon (ConfigData
   0xdb: DYNFIFO 0; EPInfo 0x55: 5 TX and 5 RX endpoints). If too few have
   512-byte FIFOs, one OUT stream is multiplexed onto the bulk endpoint. The
   TX side of mainline's bulk NAK-timeout rotation (`musb_bulk_nak_timeout`)
   does not flush the NAKed packet first, so a NAKed NCM frame would block or
   corrupt the lockdown traffic behind it.
2. **Phone-side flow control.** The phone may NAK NCM OUT until CarPlay is
   started; a host that then cancels the URB hits the failed flush, and the
   stale packet poisons that hardware endpoint for the next user.
3. **The vendor transfer mode** on this port (`arkmicro,vendor-transfers`,
   one FIFO load per TX DMA) was added for USB sticks and never run with a
   phone.

## Debug build

Kernel patch 0014 (test builds only) logs on the external port only:

- the fixed TX/RX FIFO size of each hardware endpoint and which one is the
  shared bulk endpoint (one line at boot);
- which hardware endpoint each device endpoint is scheduled on, and whether
  it is multiplexed;
- the occupancy of all hardware endpoints when none is free;
- TX NAK timeouts, every cancelled URB with its CSR and byte count, and every
  failed TX FIFO flush with the endpoint that owned it.

All lines start with `ark-trace:` and share one rate limit (60 per 5 s);
`musb_hdrc.ark_trace=0` turns them off. `CONFIG_USB_MON=y` adds usbmon, so a
wired attempt can be captured at URB level
(`/sys/kernel/debug/usb/usbmon/1u`, bus 1 = the external port). A usbmon
capture contains the first bytes of every transfer, including lockdown
messages with the phone's identifiers: keep it local, never commit it.

### Car test (each step needs the owner's approval)

1. Install the debug image. Phone unplugged.
2. Over SSH: `mount -t debugfs none /sys/kernel/debug` if it is not mounted,
   then start `cat /sys/kernel/debug/usb/usbmon/1u > /tmp/usbmon-1u.txt &`.
3. Plug the phone in and wait about 90 s (until wireless CarPlay takes over
   or wired CarPlay starts).
4. Over SSH, read: `dmesg | grep -E 'ark-trace|musb'`, the CarPlay log
   (`p2000-root openp2000-carplay logs core 1500`) and `/tmp/usbmon-1u.txt`;
   stop the `cat`.

The FIFO map and the schedule lines decide between mechanisms 1 and 2; the
usbmon capture shows which OUT transfer the phone stops taking first and
whether anything else is pending on the same hardware endpoint.

### Candidate fix in the same build: `musb_hdrc.ark_bigfifo`

`musb_schedule()` starts its best-fit search at `best_diff = 4096`, so a
hardware endpoint whose FIFO is 4096 bytes or more larger than the packet
size is never used. The P305 project's 4.19 core started at 8192
(musb-storage-hang.md, "musb_schedule"), and RAMInfo 0x4c (2^12 words of
FIFO RAM) leaves room for such an endpoint. If one exists, mainline leaves it
idle and multiplexes more of the phone's bulk streams onto the bulk
endpoint, which fits mechanism 1. Kernel patch 0015 adds
`musb_hdrc.ark_bigfifo` (external port only, **off by default**, read at each
scheduling decision): on, any best fit is taken. It is off by default so the
USB stick path at boot stays as tested.

Second wired attempt in the same car session (after the first one, phone
unplugged): `echo 1 > /sys/module/musb_hdrc/parameters/ark_bigfifo`, restart
the usbmon capture into a new file, plug the phone in, read the same logs.
The boot line `ark-trace: hw ep fifo tx/rx:` shows at once whether a large
FIFO exists; if every FIFO is 512 bytes or less, 0015 changes nothing and
this attempt can be skipped.

## Results of the debug image on the car (same day)

Debug image `f2217c1` (zImage `0d1f3448…`, rootfs.img `1f4ef278…`) installed;
logs read over SSH and, for the second attempt, a snapshot every 3 s streamed
to the Mac. Confirmed on the car:

- **FIFO map** (boot line): `1:512/512sB 2:1024/1024s 3:1024/1024s
  4:1024/1024s 5:8192/8192s`. Every hardware endpoint has **one FIFO shared by
  TX and RX** (`is_shared_fifo`), so each serves one device endpoint in one
  direction at a time. Endpoint 5 (8 KiB) is never chosen by mainline
  (`best_diff` 4096). That leaves endpoints 2-4 for a phone's four bulk
  streams (usbmux in/out, NCM in/out); the fourth goes to the bulk endpoint 1,
  whose single FIFO the core then drives from its separate `in_bulk` and
  `out_bulk` rings at the same time. This fits every symptom so far (stuck
  TXPKTRDY, failed flush, RX three-strikes, r6's `hwep alloc failed`).
- **First attempt, `ark_bigfifo` off**: wired CarPlay started once (the owner
  saw it); after the phone left it did not come back and CarPlay did not fall
  back to wireless. The unit became slow (knob, "Checking…" on the SSH page),
  SSH logins failed, and a USB stick plugged in got no diagnostic record (the
  hot-plug record works on other boots): the external port saw no device
  any more. Restart needed; no logs from that state.
- **Second attempt, `ark_bigfifo=1`** (set at run time): usbmux in on hw ep 2,
  NCM in on 3, NCM out on 4, usbmux out on 5. No multiplexing, no failed
  flush, no interrupt storm; CPU mostly idle; SSH kept working. Lockdown,
  CarKit, iAP2 identification and MFi authentication succeeded twice.
- **The USB network (NCM) stayed dead both ways**: "the phone has not taken a
  frame for 3 s" within 3 s of NCM up, and the NCM read was cancelled after
  about 50 s with 0 of 32768 bytes. The phone ended its wireless session
  (195.9 s), the cable sent `CarPlayStartSession` three times, the phone
  offered CarPlay ten more times, then reset its USB (205.5 s:
  RX three-strikes on hw ep 2 and 3) and came back (209.2 s) to the same
  state. This is the endless "connecting" spinner. Without the USB jam the
  unit stayed usable; the stuck state of the first attempt did not recur in
  the 65 s logged.

The NCM notification endpoint (0x87) was never read in any build (r6: no
hardware endpoint, -28; fork patch 0010: left out). Upstream LIVI reads it.
Next image (fork patch 0013, launcher):

- the notification endpoint is read again, one read queued and never
  cancelled; what the phone reports is logged (`[ncm] phone notification`),
  and the first data from the phone too (`[ncm] first data from the phone`);
- a wired session whose USB network carries nothing from the phone for 30 s
  (or has no NCM function) is given up until the phone has been off the bus
  for 60 s, so Bluetooth starts wireless CarPlay instead of the endless retry;
- `openp2000-carplay start` sets `musb_hdrc.ark_bigfifo=1` (after boot has
  finished with any USB stick).

Whether the notification read opens the phone's network is not known until
it is tried on the car.

## Wired CarPlay works (same day, build ncm-notify-77ffd26)

Root image `cf6028f5…` with the debug kernel `0d1f3448…` (patches 0014/0015,
`ark_bigfifo=1` set by `openp2000-carplay start`) and fork patch 0013.
**Confirmed on the car:** wired CarPlay starts and runs. This is the first
build on which it does. The owner's one complaint: Siri's spoken answer is
often not heard or breaks up on the cable, while it plays well over Wi-Fi.
Not yet known which of the two changes was needed (notification read or
FIFO assignment, likely both), nor whether the 30 s give-up has run on the car.

Siri audio on the cable, leads (not checked on the car):

- The unit offers the same audio formats on both transports (`info.rs`,
  `audio_formats`: PCM and Opus for speech). On the cable the phone may pick
  PCM; the warm outputs cover Opus at 24 and 16 kHz only
  (`LIVI_AUDIO_PREWARM_OPUS_RATES`), so a PCM answer would be built cold every
  time on the single core while video runs.
- Arrival in bursts over the userspace NCM bridge against the 120 ms bound
  (`LIVI_AUDIO_REALTIME_MAX_DELAY_MS`) could drop late audio.
- The log lines that tell these apart: `SETUP audio (type …, audioType=…,
  format=0x…)`, `warm output reused` / `cold low-latency output`, and the
  player's late or dropped counts.

### Siri on the cable: what the log showed, and the change

Log of the wired session (owner's SSH, kept local):

| Stream | Wi-Fi | Cable |
|---|---|---|
| Siri (type 100, `speechRecognition`) | Opus 24 kHz (0x20000000), `audioLatencyMs` 80 | PCM 24 kHz mono (0x40), `audioLatencyMs` 32 |
| Media | AAC-LC (type 102), 1000 ms | PCM 48 kHz stereo (type 100, 0x8000), 32 ms |
| Prompt (type 101) | - | PCM (0x8), 32 ms |

The player's low-latency PCM path had no jitter buffer: `appsrc
do-timestamp=true` stamped each packet on arrival, `clocksync` passed it on,
and the sink (`sync=false` on the P2000) wrote it at once. Opus goes through
`rtpjitterbuffer` (at least 100 ms). Over the userspace NCM bridge the
packets come in bursts, so the PCM output ran dry; the player's own comment
records that such a stream then goes silent rather than choppy. This fits
"often not heard or broken up" on the cable only. Inferred from the code and
the log; the gaps were not measured on the unit.

Fork patch 0014: a low-latency `Codec::Pcm` stream keeps its RTP header and
goes through `rtpjitterbuffer latency=… ! rtpL16depay` (caps L16, the
stream's rate and channels), and the sink syncs as for Opus. Buffered PCM is
unchanged; `LIVI_AUDIO_PCM_JITTER=0` restores the earlier path. Offline: the
unit tests pass, and the chain on ARMv7 GStreamer 1.26 (`p2000-audio-bench`,
emulated) passed 24 kHz mono L16 with 0-60 ms random delay whole (191455 of
192000 frames at 48 kHz, the same as without delay). Wired calls use the
same path, so they now get the jitter buffer's 100 ms too. Not yet confirmed
on the car.

## Debugging trace removed (same day)

For the release, kernel patch 0014 (the `ark-trace` lines and
`musb_hdrc.ark_trace`) and `CONFIG_USB_MON` are gone. Patch 0015 now applies
directly after 0006/0007. The MUSB source it gives is the tested one (build
`wired-all-4a4bbbc`) minus exactly 0014's lines. The H.264 decoder's
`ark_trace` switch (patch 0003, off by default) went at the same time. Built,
not yet confirmed on the car. The trace's findings (FIFO map, endpoint
assignment) are recorded above. To trace again, apply 0014 from Git history
before 0015.
