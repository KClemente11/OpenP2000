# Mainline Hantro on the ARK1668: intermittent P-frame errors

Status 2026-11-22, offline analysis only: no unit access, nothing committed.
Inputs: the captures and CRC runs in `kernel-boot/build/k612/logs/`, the
6.12.118 sources, the vendor 4.19 tree (`fee2b89e`) and gst-plugins-bad
1.26.2 (release tarball, SHA-256 `cb116bfc…a9d844`, matching the published
checksum).

Labels used below:

- **[data]** measured from the capture files.
- **[read]** verified in source.
- **[built]** compiled here.
- **[inferred]** reasoning, not proven.

The analysis scripts are in `research/hantro-pframe-analysis/`.

## Verdict

**The hardware decodes some P-pictures with one reference picture marked
invalid.** Those are exactly the pictures where the reference-valid bitmap
register (swreg39, `G1_REG_VALID_REF`) differs from the previous picture's.
For a reference it believes is invalid, the decoder reads the address the
kernel programs into every unused DPB slot: the destination buffer, which
still holds an older picture.

The cause is in the hardware/driver boundary, not in userspace and not in
caching. The decoder does not hold swreg39's new value when it starts. One of
three mechanisms applies:

- the write is lost;
- the decoder overwrites the register after its interrupt;
- the decoder ignores a value written too soon after the previous picture.

The data cannot tell these apart. The first two are what the new patch fixes,
and the third is what its settle knob covers.

Confidence:

- **High** that the trigger is a swreg39 change and that the wrong reference
  is the destination buffer.
- **Medium-high** that read-back-and-rewrite before the start fixes it. That
  holds if the stale value is visible in the register.
- **Medium** on the mechanism. Back-to-back starts are suspected: GStreamer
  always has the next request queued, so the kernel programs the next picture
  microseconds after the interrupt, while the vendor path waits for
  userspace.

## 1. Evidence

### 1.1 Errors start only where swreg39 changes [data]

For every GOP of every CRC run, `gopstarts.py` finds the first wrong picture
and checks that the rest of the GOP stays wrong.

| Clip | GOPs | First wrong picture after the IDR | Clean GOPs |
| --- | --- | --- | --- |
| `clip.h264` (refs 3), runs 1–6 | 60 | 1st P: 12, 2nd P: 18, 3rd P: 8, **later: 0** | 22 |
| `clip-ref1.h264` (refs 1), runs 1–2 | 20 | 1st P: 6, **later: 0** | 14 |

Once a GOP goes wrong it stays wrong to the next IDR in every case; that is
ordinary error propagation. A new error never starts after the DPB is full,
in roughly 1500 steady-state P-pictures.

The register the driver writes that changes exactly at those pictures, and
nowhere else, is the valid bitmap. `hantro_h264.c` `prepare_table()` sets
`REF_BIT(i)` = bit 31−i for every valid DPB slot [read]. `update_dpb()` puts
the newest reference into the first free slot, so during DPB fill the slots
are 0, 1, 2 [read; reproduced by `h264sl-test -p -t`].

| Picture after IDR | refs 3: swreg39 | refs 1: swreg39 |
| --- | --- | --- |
| IDR | 00000000 | 00000000 |
| P1 | 80000000 (changes) | 80000000 (changes) |
| P2 | c0000000 (changes) | 80000000 |
| P3 | e0000000 (changes) | 80000000 |
| P4 onwards | e0000000 | 80000000 |

Every other per-picture register also changes in steady state and never
causes a new error: the `ADDR_REF` of the slot freed by the sliding window,
the P-list initialisation `BD_P_REF_PIC`/`FWD_PIC`, `REF_PIC`, `ADDR_STR`,
`ADDR_DST` and `STREAM_LEN`. So this is not a generic "some register writes
get lost" problem; something specific happens to swreg39.

Assuming each change fails independently with probability p, the clean-GOP
counts give p ≈ 0.28 for refs 3 ((1−p)³ = 22/60) and p ≈ 0.30 for refs 1
(1−p = 14/20). That is consistent with one mechanism of about one failure in
three.

### 1.2 The wrong reference is the destination buffer's old content [data]

`trailers.py`: in baseline streams the decoder writes no motion vectors
(`WRITE_MVS_E` only for profile > 66, `hantro_g1_h264_dec.c:35-39`), so each
capture buffer's 153,632-byte trailer keeps whatever was in memory. That
identifies the buffer of every picture:

- `hantro-first45.raw` uses **10 buffers in strict rotation**: picture f is
  in buffer f mod 10. GStreamer's pool is `min_pool_size + min + 4`
  (`gstv4l2codech264dec.c:498-499`).
- The trailers are byte-identical between the 4-picture and 45-picture
  captures, so each run gets the same physical buffers and nothing writes
  them in between.
- So at the start of the 45-picture capture, buffer 2 still held picture
  **292** of the run before it (run 6, 12:29), which run 6 decoded correctly.

Picture 2 of `hantro-first45.raw` is the first wrong picture: P2, the
`80000000 → c0000000` transition. It decodes into buffer 2. I rebuilt
candidate decodes with ffmpeg by grafting picture 2's slice data behind
picture G of the clip, renumbering `frame_num`, so that its reference list
becomes [G, G−1] (`graft.py`). Distinct 16x16 byte runs at the original
positions, compared with hantro's picture 2:

| Candidate reference for picture 2 | Byte differences | MBs identical to hantro's |
| --- | --- | --- |
| correct ([1, 0]) | 130,702 | 1,766 |
| [292, 291] | **86,541** | correct 1,766 + **245 more** |
| [293, 292] | 88,552 | 3 more |
| [291, 290] | 102,016 | — |
| [272, 271], [282, 281], [298, 297] | 118–127k | — |
| list swapped [0, 1] (`reorder.py`) | 134,638 | — |
| both entries picture 0 (`skipframe.py`) | 135,321 | — |
| picture 1's bitstream decoded again (`replay.py`) | 137,124 | — |

245 macroblocks are **bit-exact** copies of the decode that predicts from
picture 292. They include the "static" vertical lines at MB columns 13, 26
and 66, which looked inexplicable in the block-level analysis
(`mbcls.py 2 g292.nv12 …` prints the map). The remaining 386 differing MBs
fit the rest of the explanation [inferred]:

- refIdx1 MBs still came correctly from picture 0, while the emulation used
  picture 291;
- parts of the destination had already been overwritten with the new picture
  as decoding progressed.

So the decoder read refIdx0, which should have been picture 1 in buffer 1,
from buffer 2: the picture's own destination.

The kernel programs that address into every DPB slot that is not active
(`hantro_h264_get_ref_buf()`, `hantro_h264.c`: "If a DPB entry is unused or
invalid, address of current destination buffer is returned") [read]. Slot 1's
address was buffer 1, written in this and the previous picture alike. For the
decoder to use the destination, it must have taken refIdx0's slot as
not-valid. That matches a stale swreg39 of `80000000`, frame 1's value, in
which slot 1 is not valid. G1 behaviour for an invalid reference is not
documented here [inferred], but it is the only reading consistent with the
match.

### 1.3 What it is not (ranked by how firmly it is excluded)

1. **(c) MV/aux buffer layout.**
   - Excluded by: baseline writes no MVs (trailers never change) [data]. The
     trailer offset is 384·MBs = 921,600 and the size is 64·2400 + 32
     (`hantro_hw.h:486-509`, `hantro_g1_h264_dec.c:225-244`) [read]. The
     private table holds CABAC/POC/scaling data only, rewritten per picture
     [read].
   - Ruled out.
2. **(b) Cache coherency.**
   - Hantro's vb2 buffers are coherent allocations: `non_coherent_mem` stays
     0 because hantro sets no `allow_cache_hints`. `vb2_dc_prepare/finish`
     and the dma-buf `begin/end_cpu_access` do nothing for them
     (`videobuf2-dma-contig.c:123-160, 428-440`), and user mappings are
     `pgprot_dmacoherent` (`dma_direct_mmap` → `dma_pgprot`) [read].
   - A cache problem would also corrupt in 32-byte lines at random times. The
     errors are instead whole, exact predictions from a specific older
     picture, and they start only at the swreg39 transitions [data].
   - Ruled out as this bug. One latent ARM32 issue was noticed on the way
     [read]: `DMA_ATTR_NO_KERNEL_MAPPING` allocations go through
     `dma_direct_alloc_no_mapping()`, whose dirty-line clean
     `arch_dma_prep_coherent()` is a no-op on ARM32 (nothing in `arch/arm`
     selects `ARCH_HAS_DMA_PREP_COHERENT`). That would only matter right
     after allocation and is not what is seen here.
3. **(a) DPB lookup.**
   - `vb2_find_buffer()` matches `copied_timestamp && timestamp`
     (`videobuf2-v4l2.c:615-635`). `copied_timestamp` is cleared only on
     cancel or DMABUF re-import (`videobuf2-core.c:1305, 1433, 2302`), and a
     capture QBUF never touches the timestamp (`videobuf2-v4l2.c:141-153`)
     [read].
   - GStreamer timestamps are unique (`frame_num` → `tv_usec`,
     `gstv4l2decoder.c:922-923`). It holds every reference picture's buffer
     ("Hold on reference buffers…", `gstv4l2codech264dec.c:1149-1151`; the
     request holds `pic_buf` until output, `gstv4l2decoder.c:1260`) [read].
   - The 10-buffer pool is enough for a 3-reference DPB plus 2 in flight
     [data]. Hantro exposes no `MIN_BUFFERS_FOR_CAPTURE` [read].
   - A lookup failure would also be deterministic, so it cannot explain the
     run-to-run variation, and it would return buffer 2 for slot 1 (the same
     symptom), but the timestamps exclude it.
   - Ruled out. The new register check would show it anyway: slot 1's
     `ADDR_REF` would read back as the destination.
4. **(d) Register programming differences.**
   - Every field hantro writes matches the vendor's field table, and the
     values are deterministic [read; first report]. The clock-gating and AXI
     ID change made no difference [data].
   - What differs is write *discipline* and *timing*:
     - The vendor driver and its DWL read every register before writing it
       (`hx170dec.c:71-76`, `dwl_linux.c:694-697` in the 4.19 tree) [read].
     - The vendor path reprograms milliseconds after the interrupt, through
       userspace.
     - Mainline hantro reprograms from the m2m job-finish work item right
       after the interrupt whenever the next request is already queued
       (`v4l2-mem2mem.c:454-468`) [read].
     - GStreamer always has it queued: `max_pending = MAX(1, render_delay)`
       allows one request ahead even for live sources, and `render_delay` is
       1 non-live and 0 live (`gstv4l2decoder.c:1480-1489`,
       `gstv4l2codech264dec.c:1436-1449`) [read].
   - This is the most likely trigger [inferred]. The ~30 % rate would be the
     fraction of transitions where the next job started inside the critical
     window.

## 2. The fix: updated patch 0003

`kernel-boot/k612/patches/0003-media-hantro-ark1668-g1-h264.patch` is
regenerated. It applies to pristine 6.12.118 with `git apply` [built]. The
whole verisilicon directory builds with `W=1` and no warnings, as a module
with `VIDEO_HANTRO=m` on our option set [built]. Nothing has run on the unit.

### Shared code (inert for other variants)

- `hantro_variant.g1_prestart`: called by `hantro_g1_h264_dec_run()` after
  `G1_REG_CONFIG` and just before `DEC_E`.
- `hantro_dev.dec_shadow`: an optional record of the last value written to
  each decoder register, plus a bitmap of what this job wrote. `vdpu_write*`
  test one pointer; the work happens in the out-of-line
  `hantro_dec_shadow_write()` in `hantro_drv.c`. Optionally it reads each
  register first, as the vendor does.
- The coordinator's `g1_config_clear` is **kept**. It is not the fix, but it
  matches the configuration the vendor path decodes bit-exactly with; its
  comment now says so.

### ARK1668 variant

Run-time parameters under `/sys/module/hantro_vpu/parameters/`:

- `ark_verify` (default 1): before each start, read back every register
  written for the job, except interrupt, config, stream length/address and
  error concealment. Rewrite mismatches, for up to three passes. A register
  that still differs after two rewrites is reported once as having read-only
  bits and is no longer checked. Mode 2 logs mismatches without fixing them;
  mode 0 turns the check off.
  - Log line: `job J (capture N): swregR reads X, written Y[, rewriting]`.
  - Every 32nd bad job prints a summary line.
- The interrupt handler, while `ark_verify` is set, also compares those
  registers after decoding: `job J: swregR changed during decoding: Y -> X`.
  This shows whether the decoder writes swreg39 itself.
- `ark_settle_us` (default 0): sleep before programming a job. This tests or
  works around the "too soon after the previous picture" case.
- `ark_rbw` (default 0): vendor-style read before every write.
- `ark_trace` (default 0): per job, log the programmed and read-back swreg39,
  LT, P-list initialisation, destination and slots 0–3.

`hantro-vpu.ko` grows from about 80 to 91 KB of text [built].

Only `hantro-vpu.ko` changes. The patch file name is unchanged, so
`inner.sh` needs nothing; rebuild and upload the module as `hantro-612`
does.

### If the read-back shows nothing

If `ark_verify=2` logs no swreg39 mismatches while errors remain, the
decoder is using an internal copy (mechanism 3). The fix is then
`ark_settle_us` (start with 500) or `ark_rbw=1`, whichever experiment 4 shows
works. Make that the default in the variant (one line) and rebuild.

## 3. Test tool without GStreamer

`kernel-boot/k612/tools/h264sl-test.c` (new) drives the decoder through the
V4L2 request API directly. It parses SPS, PPS and slice headers, keeps a
sliding-window DPB, and fills the SPS/PPS/decode-params controls the way
GStreamer does. It prints `crc N XXXXXXXX` for every picture over Y + UV
(1280×480×3/2), the format of `clip.crc`.

Option `-q` sets how many requests are in flight:

- `-q 1`: queue the next picture only after dequeuing the previous one.
- `-q 2`: what GStreamer does.

Other options:

- `-s US` sleeps before each picture.
- `-t` traces the DPB.
- `-o FILE` writes raw NV12.
- `-p` parses only, with no device.

Scope: I/P, POC types 0 and 2, CAVLC/CABAC, no MMCO, scaling matrices,
weighted prediction or interlace.

Build, static armhf, warning-free with `-Wall -Wextra -Werror` [built,
383 KB stripped]:

```sh
docker run --rm -v "$PWD/kernel-boot/k612/tools":/t:ro -v "$PWD/kernel-boot/build/k612/tools":/o p2000-k419:0.3 \
  sh -c 'arm-linux-gnueabihf-gcc -static -O2 -Wall -Wextra -Werror -o /o/h264sl-test /t/h264sl-test.c && arm-linux-gnueabihf-strip /o/h264sl-test'
```

Verified offline:

- The parser and DPB logic match the streams. `-p -t` on both clips gives
  frame_num wrapping at 16, POC type 2 values, and the DPB growing 1→2→3
  after each IDR, then sliding (refs 3), or one entry (refs 1).
- The device path has not run anywhere.

## 4. Experiments on the unit, cheapest first

Setup: the stick root mounted, `/tmp/clip.h264` and `/tmp/nv12crc` as
`hantro-test-612` uploads them, plus `/tmp/clip.crc`, `/tmp/h264sl-test`,
`/tmp/clip-ref1.h264` and `/tmp/clip-ref1.crc` (all under `/newroot/tmp`).
Each command prints the number of wrong pictures out of 300. Run each one
three times, since a single clean run proves little at p ≈ 0.3 per
transition.

### With the current module (no rebuild)

**1. Slow feed through GStreamer.** If errors are a back-to-back timing race,
this should give 0.

```sh
p2000-root sh -c 'gst-launch-1.0 -q filesrc location=/tmp/clip.h264 ! h264parse ! identity sleep-time=40000 ! v4l2slh264dec ! videoconvert ! video/x-raw,format=NV12,width=1280,height=480 ! fdsink fd=3 3>&1 >/dev/null | /tmp/nv12crc 1280 480 --trailer 153632 2>/dev/null | diff - /tmp/clip.crc | grep -c "^>"'
```

**2. Same driver without GStreamer, serialized vs queued ahead.**

```sh
p2000-root sh -c '/tmp/h264sl-test -q 1 /tmp/clip.h264 2>/dev/null | diff - /tmp/clip.crc | grep -c "^>"'
p2000-root sh -c '/tmp/h264sl-test -q 2 /tmp/clip.h264 2>/dev/null | diff - /tmp/clip.crc | grep -c "^>"'
```

How to read them:

- `-q 1` = 0 and `-q 2` > 0: the race is confirmed and GStreamer is
  innocent.
- Both > 0: the write itself fails regardless of timing; experiment 3 will
  show it.
- Both 0: something GStreamer-specific remains, so compare its DPB with
  `-t`.

Optional check that GStreamer has two requests in flight:
`GST_DEBUG=v4l2codecs-decoder:7` prints `Queuing request N.` twice before
each `Waiting for request M to complete.`

### With the new module (patch 0003 rebuilt)

**3. Observe without fixing.** Expect error counts as before, plus
`swreg39 reads 80000000, written c0000000`-style lines at P1–P3 pictures, one
per wrong GOP.

```sh
p2000-root sh -c 'echo 2 > /sys/module/hantro_vpu/parameters/ark_verify; dmesg -c >/dev/null; /tmp/h264sl-test -q 2 /tmp/clip.h264 2>/dev/null | diff - /tmp/clip.crc | grep -c "^>"; dmesg | grep -E "swreg|register check" | head -40'
```

- "changed during decoding" lines for swreg39 mean the decoder writes it
  (mechanism 2).
- No swreg39 lines at all while errors remain means mechanism 3; go to
  experiment 4.
- A one-off `swregN … not checked any more` is a register with read-only
  bits, not the bug.

**4. The fix, then the alternatives on their own.** Expect 0 with the
default (`ark_verify=1`, the first command), and with whichever alternative
matches the mechanism.

```sh
p2000-root sh -c 'P=/sys/module/hantro_vpu/parameters; echo 1 > $P/ark_verify; echo 0 > $P/ark_settle_us; echo 0 > $P/ark_rbw; /tmp/h264sl-test -q 2 /tmp/clip.h264 2>/dev/null | diff - /tmp/clip.crc | grep -c "^>"; dmesg | grep -c rewriting'
p2000-root sh -c 'P=/sys/module/hantro_vpu/parameters; echo 0 > $P/ark_verify; echo 500 > $P/ark_settle_us; /tmp/h264sl-test -q 2 /tmp/clip.h264 2>/dev/null | diff - /tmp/clip.crc | grep -c "^>"'
p2000-root sh -c 'P=/sys/module/hantro_vpu/parameters; echo 0 > $P/ark_verify; echo 0 > $P/ark_settle_us; echo 1 > $P/ark_rbw; /tmp/h264sl-test -q 2 /tmp/clip.h264 2>/dev/null | diff - /tmp/clip.crc | grep -c "^>"'
```

**5. The real path and the other clip with the default fix.** Reset the
parameters to the defaults (`ark_verify=1`, `ark_settle_us=0`, `ark_rbw=0`),
then run three times each:

- `sh kernel-boot/unit.sh hantro-test-612`;
- `p2000-root sh -c '/tmp/h264sl-test -q 2 /tmp/clip-ref1.h264 2>/dev/null | diff - /tmp/clip-ref1.crc | grep -c "^>"'`.

**6. Per-job trace, only if something is still unclear.** Run 40 pictures
with `ark_trace=1` and correlate the job lines (programmed vs read-back
swreg39) with the CRC lines:

```sh
p2000-root sh -c 'echo 1 > /sys/module/hantro_vpu/parameters/ark_trace; /tmp/h264sl-test -q 2 -n 40 /tmp/clip.h264 2>/dev/null > /tmp/t.crc; echo 0 > /sys/module/hantro_vpu/parameters/ark_trace; dmesg | grep "job " | tail -45'
```

Without the new module, the same information comes from the driver's own
register log, `echo 64 > /sys/module/hantro_vpu/parameters/debug`, which
prints every write. It slows the job programming enough that it may hide the
race; that would itself be evidence.

## 5. What the other files need (not edited)

- **`inner.sh`:** nothing, since the patch name is unchanged. Optionally,
  build `tools/h264sl-test.c` static like `p2000-mculisten` and copy it to
  `/out/tools`.
- **`unit.sh`:** `hantro-test-612` could also upload `h264sl-test`,
  `clip.crc`, `clip-ref1.h264` and `clip-ref1.crc`, and report
  `dmesg | grep -E "swreg|register check"` after the run.
- **`verify.sh`:** optionally check that `modinfo -p hantro-vpu.ko` lists
  `ark_verify`, so an image with the old patch is caught.
- **`.dts`:** no change.

**2026-12-16:** the `ark_trace` switch described above was removed from patch
0003 for the release. `ark_verify`, `ark_rbw` and `ark_settle_us` stay. To
trace jobs again, take 0003 from Git history before that date.
