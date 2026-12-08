# Upstream LIVI since our fork point: video, copies and CPU

Date 2026-12-06. Read-only research: nothing was built, nothing touched the unit, branch
`codex/mrlivi-p2000` (`2d464d73`) unchanged. Fork `.local/mrlivi`; upstream `refs/remotes/upstream-gh/*`
(`main` = `dev` = `ded95e8b`, 2026-12-04; 398 commits after the merge-base `e7b20b81`, 2026-10-29).
A throwaway worktree under `/private/tmp/claude-501/` was used for cherry-pick probes and removed.

Labels: **[V]** verified (commit or file:line), **[I]** inference, **[E]** estimate, **[U]** unknown.

## 0. Answer

- **[V]** Upstream did not change the decoder or the pixel path. The pipeline is still
  `appsrc ! h264parse ! <decoder> ! sink` with the same decoder list (`v4l2slh264dec` first on Linux)
  (`upstream-gh/main:native/crates/livi-video/src/codec.rs`, `pipeline_desc`, `decoder_candidates`). The
  "less copy" commits remove copies and allocations of the **compressed bitstream** and of host-protocol
  messages, not of decoded pictures.
- **[V]** Our pixel path is already zero-copy and runs on the unit: Hantro CAPTURE dmabuf → `arkfb` appsink →
  `ARKFB_SET_FB_DMABUF` on `/dev/fb4` (`docs/KERNEL_612.md:298-330`, `livi-arkfb-sink.md`). Upstream's new
  equivalent for its own boards (`livi_os`, `view/kms.rs`) is the same design plus a G2D blit into a KMS
  scanout buffer, i.e. one more pass than ours.
- **[E]** The bitstream copies that upstream removed are worth well under 1 % of our CPU (section 2). The call
  load is audio (canceller about 29 %, downlink `rtpjitterbuffer` 16.8 %, uplink 14.8 %; `docs/KERNEL_612.md`,
  commit `a6e3b2a`). No upstream change touches that.
- **Recommendation: do not rebase now.** Cherry-pick or hand-port four small commits (section 4). Plan a
  rebase as a separate project once the P2000 work settles, because upstream renamed the crates our sink lives in.

## 1. Upstream commits that touch the video, copy or CPU paths

Searched: `git log e7b20b81..upstream-gh/main` over `livi-video*`, `livi-gst-host`/`livi-output*`,
`livi-audio`, `livi-screen-stream`, `livi-media`, `livi-base`, `livi-crypto`, plus subjects matching
perf/copy/dmabuf/decod/frame/gst/sink/cpu/audio. **[V]** for every hash and summary below.

### 1.1 Bitstream and message copies ("less copy")

| commit | summary | key change |
| --- | --- | --- |
| `d9772fcd` | perf(output): lend frame bodies instead of copying them | `Framer::next_ref()` returns `MessageRef { rest: &[u8] }` instead of `rest.to_vec()`; `Frames` keeps a `done` offset and drains once per `push`, not once per frame (`livi-base/src/frame.rs`, `livi-output-proto/src/lib.rs`, `livi-output/src/lib.rs:400-413`) |
| `f5a9d36a` | perf(screen-stream): decrypt frames in place | `ChaCha::open_in_place` replaces `open()` returning a new `Vec`; `acc.drain(..at)` once per push (`livi-screen-stream/src/lib.rs`) |
| `6cb7f94e` | perf(cp): decrypt the control channel without copying every packet | `control_cipher.rs`, `iap_tunnel.rs` |
| `29afb9a8` | perf(video): stop the nal scan at the first slice | `classify_annex_b` returns at the first slice NAL instead of scanning every byte (`livi-video/src/nal.rs`) |
| `f9e68672` (part) | feed buffers from a pool | `Player::feed` reuses `Vec`s through `Pooled(Vec<u8>, Spare)`, still one `extend_from_slice` per frame; comment: "musl hands freed memory back to the kernel" (`upstream-gh/main:native/crates/livi-video-player/src/lib.rs:343-362, 663-678`) |
| `944a6aa4` | refactor(crypto): every primitive onto aws-lc | per-stream `ChaCha` key object instead of per-packet key setup and a concatenated `sealed` copy in `livi-audio/src/stream.rs` and `uplink.rs` |
| `69a0f40e` | refactor(audio): use the wire AudioCodec instead of a copy | type copy, not data |

### 1.2 Pipeline, sinks, decoder management

| commit | summary |
| --- | --- |
| `f9e68672`, `27d9869d`, `213533fe` | livi-os: appsink NV12 → dmabuf fd → Allwinner G2D blit → KMS plane (`view/kms.rs`, `view/g2d.rs`); `sink_chain` for `cfg(livi_os)` is `appsink ... max-buffers=1 drop=true caps=video/x-raw,format=NV12` |
| `807c214a`, `916d7c7d` | decoder count read in one place (`livi_output_proto::video_decoders()`), codec as a typed enum |
| (in `lib.rs`) | decoder parking: `Player::park` keeps a flushed pipeline in `PARKED`, `acquire` reuses one with the same codec/decoder/codec_data; frames are held (`hold`/`replay`, up to the next keyframe) while no decoder is free |
| `ef4c81b9`, `df44fac3`, `32579610` | show the phone only once its first frame arrives (overlaps our `f0b13f40`) |
| `2e094e63`, `b96de5a2` | `sink_override()` / `desktop_sink()` moved into `livi-video/src/codec.rs` (same `LIVI_GST_SINK` variable) |
| `92d59f70` | fix(gst): `BusSyncReply::Pass` → `Drop` in the audio and video bus handlers (logged messages were queued on a bus nobody pops) |
| `6ac88bab`, `b43f1d8d` | crates renamed: `livi-gst-host` → `livi-output`, `livi-host-proto` → `livi-output-proto`, `livi-runtime` → `livi-helper-stack`, `livi-wifid` → `livi-link-ap`, `livi-btd` → `livi-link-hci` |
| `7961087a`, `2cd0672a` | video platform code split into `view/*.rs` modules; windows bound to planes by app_id |

Nothing on frame pacing: video sinks remain `sync=false` (`codec.rs` `sink_chain`). **[V]**

### 1.3 Audio and core CPU

| commit | summary |
| --- | --- |
| `32ffb393` | perf(core): `Hub::update` diffs only the changed `State` sections; before, every update ran `serde_json::to_value` on the **whole** state (config included) and diffed it (ours: `livi-core/src/hub.rs:92-95`) |
| `7b142aec` | perf(core): stop copying cover art and station lists on every telemetry update |
| `6dcd47c7` | perf(core): stop re-reading images and locales on every config change |
| `0430d19a` | fix(audio): pause fed players after 1 s of no input, **PCM players only** (`cfg.codec == Codec::PcmLe`) |
| `6b96779e` | feat(audio): parametric EQ, a pad probe on every audio buffer (costs CPU when an EQ is set) |
| `c63b7606`, `fd0c3d02`, `ec7d3c1b`, `e368d1eb` | AirPlay realtime audio, PTP clock, jitter-buffer target display, ramp fix |
| `135d70dd` | bounded queues on the USB/usbmux/AA data paths |

## 2. Does it apply to the P2000, and what would it save

CarPlay video on our build **[V]**: the phone's screen stream goes straight to `livi-gst-host`
(`ScreenReceiver`, `livi-gst-host/src/gst.rs:173`) → `ScreenStream::push` (decrypt into a new `Vec`,
`acc.drain` per frame, `livi-screen-stream/src/lib.rs:60-104`) → `Fanout::take` (`classify_nal`, GOP cache
`nal.to_vec()`, `livi-video/src/fanout.rs:91-125`) → `Player::push` (`data.to_vec()` into a `GstBuffer`,
`livi-video-player/src/lib.rs:449-456`) → `h264parse` → `v4l2slh264dec` (bitstream copied into the V4L2
OUTPUT buffer) → dmabuf → `arkfb`. CarPlay audio also goes straight to the host (`AudioStream`,
`gst.rs:256`). The host-protocol `OP_DATA` path (`livi-gst-host/src/lib.rs:405-410`) carries Android Auto and
dongle media, not wireless CarPlay.

| theme | applies? | expected benefit |
| --- | --- | --- |
| `d9772fcd` lend frame bodies | **[V]** not on the CarPlay path (host-protocol frames only) | ~0 for CarPlay **[I]**; some for Android Auto |
| `f5a9d36a` decrypt in place | **[V]** yes, every CarPlay video frame | saves one allocation and one write-allocate pass per frame and the per-frame memmove; the ChaCha20-Poly1305 work itself is unchanged. **[E]** ≤ 0.3 % CPU at a few Mbit/s |
| `29afb9a8` NAL scan | **[V]** yes, `Fanout::take` scans every byte of every annex-B frame | **[E]** a byte loop at a few cycles per byte over ~0.5-1 MB/s: 0.2-0.6 % CPU (clock rate of the A5 **[U]**) |
| pooled feed buffers | **[I]** small: glibc on trixie, not musl, so freed frames are not returned to the kernel each time | **[E]** < 0.2 % |
| decoder parking | **[I]** yes for reconnects: a flushed `v4l2slh264dec` pipeline is reused | time-to-picture on a new session, not steady CPU; it keeps CMA buffers allocated while parked (memory on a 174 MiB unit) **[I]** |
| `92d59f70` bus Drop | **[V]** yes; ours still returns `Pass` (`livi-audio/src/player.rs:688`, `livi-video-player/src/lib.rs:71`) | memory growth over long sessions, not CPU **[I]** |
| `32ffb393` state diff | **[V]** yes, our `Hub::update` re-serialises the whole state | **[U]** depends on the update rate; `tokio-rt-worker` was 9 % at baseline (`a6e3b2a`), which process and how much is the hub is not known. Worth measuring first |
| `7b142aec`, `6dcd47c7` | partly (cover art / config paths) | **[E]** small, spiky rather than steady |
| `0430d19a` quiet pause | **[V]** no: CarPlay audio is Opus/AAC RTP, the pause is PCM-only | none |
| livi-os KMS/G2D view | **[I]** no: no DRM/KMS, no G2D; our `arkfb` does the same without the blit | none; useful only as a model for where our sink should live (a `view/arkfb.rs`) |
| EQ, AirPlay | no for the call load; EQ adds CPU if enabled | negative if used |

Sum of the CarPlay video items **[E]**: about 0.5-1 % of the CPU. Against a call that is 99-100 % busy with
about 60 % in audio threads, that cannot stop the frame drops; the levers remain the audio ones in
`livi-audio-cpu.md` and `call-echo-cancel-cost.md` (canceller profile, Opus complexity, `/proc/cpuinfo` reads,
priorities). **[I]**

## 3. Rebase / merge cost

`git merge-tree --write-tree codex/mrlivi-p2000 upstream-gh/main` **[V]**: **45 conflicting files, 137 hunks,
about 4,550 lines inside conflict markers**; 2 modify/delete (`livi-gst-host/Cargo.toml` — crate renamed
upstream, our `arkfb-sink` feature wiring; `livi-ui-model/src/settings/restart.rs` — deleted upstream). Our
`livi-gst-host/src/gst.rs` change auto-merged into `livi-output/src/gst.rs`.

Largest conflicts (lines inside markers): `livi-ui/src/main.rs` 617, `livi-audio/src/player.rs` 594 (12 hunks),
`livi-media/src/compositor.rs` 500 (19), `livi-ui/ui/media.slint` 312, `livi-core/src/main.rs` 288,
`livi-video-player/src/lib.rs` 237 (5), `livi-ui/ui/dab.slint` 178, `livi-core/src/projection/carplay.rs` 161,
`config_file.rs` 157, `server.rs` 157, `media_parts.slint` 143, `app.slint` 113, `planes.rs` 111; the rest
2-95 each (compositor `ctrl/shell/drm*`, `core-proto/config.rs` 83, `services.rs` 85, `cp/info.rs` 20,
`cp/stack.rs` 12, `uplink.rs` 62, `Cargo.lock`, `README.md`, slint settings files).

Which of our commits overlap (files they touch that conflict) **[V]**:

- `1041ca40` (OpenNBT default, 77 files): 28 conflicting files — all the slint/UI, `livi-core` main/server/services/
  projection, compositor, `livi-media`. The bulk of the cost; much of it is Pi-era UI the P2000 does not run.
- `bb5f07fa`, `468a55f5`, `f0498dca`, `b2462e2b`, `08062d99`, `ac11a714`: compositor, `app.slint`, `theme.slint`,
  `settings/view.slint`, `Cargo.lock`, `README.md`.
- `f13514f1`, `16827f34`: `core-proto/config.rs`, `livi-core/Cargo.toml`, `cp/info.rs`, `restart.rs` (P2000 profile).
- `7b54729f` (arkfb sink): `livi-video-player/{Cargo.toml,src/lib.rs}`, `livi-gst-host/Cargo.toml` — upstream rewrote
  `Player` (acquire/park/hold, `view` modules); our `arkfb::attach` hook must be re-placed.
- 14 audio commits (`d5548497` … `47d77a05`, `2d464d73`): `livi-audio/src/player.rs`, `player/uplink.rs` — upstream
  added AirPlay realtime, PTP, EQ and quiet-pause in the same functions.
- `37909e62`: `cp/stack.rs`.
- No conflicts: `openp2000-*` crates, `platform/p2000/*`, the openp2000 UI example commits.

Build/toolchain changes that hit the armhf trixie image **[V]**:

- `rust-toolchain.toml`: `beta-2026-10-18` → `stable` (`27310547`); our offline builder `mrlivi-builder:0.1`
  is pinned to the beta. Edition stays 2024, no `rust-version` set.
- Slint 1.18.1 → **1.19.1** (`eaa9447c`), now with **vendored, patched** `i-slint-renderer-software`,
  `i-slint-backend-linuxkms`, `femtovg`, `parley_engine` under `native/vendor/` via `[patch.crates-io]`; our UI
  start-up and partial-repaint work (`6a14b9a6`, `ac11a714`) sits on the software renderer.
- gstreamer-rs stays 0.25 with `v1_24` features; trixie's GStreamer 1.26 still satisfies it. Upstream's own Linux
  bundle moved to GStreamer 1.28.9 (`6d1e0b54`), which we do not use.
- `aws-lc-rs` was already a dependency; new `aes`/`ccm` in `livi-crypto`, `drm 0.14` only under `cfg(livi_os)`.
  The offline crate cache would have to be refreshed (new `Cargo.lock`).
- `platform/p2000/build.sh` and the image scripts name `livi-gst-host`; the binary becomes `livi-output` **[I]**.

## 4. Recommendation

**Wait on a full rebase; cherry-pick four now.** **[I]** A rebase buys about 1 % of CPU on CarPlay video for
~4,500 conflict lines, a new toolchain, a new Slint with vendored renderer patches and renamed binaries in the
image — and every unit-proven audio change (14 commits in the most conflicted file) would need re-proving.

Cherry-pick / hand-port (checked with `git merge-tree --merge-base <c>^ codex/mrlivi-p2000 <c>` **[V]**):

1. `92d59f70` bus `Drop` — applies cleanly (2 lines). Removes unbounded bus queues.
2. `29afb9a8`, `nal.rs` hunk only — `git apply --check` clean; the commit's other file
   (`settings_ui/render.rs`) conflicts and is not wanted.
3. `f5a9d36a` decrypt in place — conflicts in `livi-crypto/src/lib.rs` (upstream's `ChaCha` type is from
   `944a6aa4`); port as a ~15-line `open_in_place` on our current crypto API plus the `screen-stream` change.
4. `32ffb393` section diff in `Hub::update` — only `state.rs` comment hunks conflict, but the `sections!` list
   names `fm` and `video_playback`, which our `State` lacks, and misses our `map_preview`; adapt the list.
   Measure first: count `FromCore::Patch` per second on the UI socket during a call; take it only if it is
   more than a few per second **[I]**.

Optional: decoder parking + `Pooled` (part of `f9e68672`'s `lib.rs` rewrite) if reconnect time-to-picture matters;
not a small patch and it overlaps `7b54729f`.

Not worth taking for the call load: `d9772fcd`, `6cb7f94e`, `0430d19a`, `6b96779e`, the livi-os view.

Risks: (a) each port is unverified on the unit until a CarPlay session is rerun; (b) the in-place decrypt changes
the authentication-failure path (frame dropped, buffer still drained) — keep upstream's tests; (c) the longer we
wait, the larger the eventual rebase; keeping `arkfb` as a self-contained module and, when rebasing, moving it to
a `view/arkfb.rs` behind the upstream `view` abstraction would keep the fork rebase-friendly and credit LIVI's
structure **[I]**.
