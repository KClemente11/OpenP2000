# Squashfs refault CPU and a quiet init (6.12 spike)

Offline build work; nothing here ran on the unit. Evidence tags: [M] measured, [E] estimate,
[U] unverified on the unit.

## Evidence (perf on the unit, 2026-11-24, profiling kernel)

- The userspace is `p2000-root.sqsh` on the USB stick (xz, 256 KiB blocks), loop-mounted from the FAT
  partition under a RAM overlay. The unit has 174 MiB of RAM and one Cortex-A5 [M].
- Under memory pressure file pages are evicted and read again: `workingset_refault_file` 11802 [M]. Each
  refault of a squashfs page decompresses the whole block it lives in.
- In a 30 s capture `lzma_main` + `dict_repeat` + `lzma_len` + `crc32_body` (xz decompression and its
  check) were about 18 % of all samples, concentrated in the ~6 s of 77 % system time when Siri starts [M].
- The initramfs `init` (PID 1) and its children (`cat`, `exe`, `ps`, `sh`) were about 9-11 % of the CPU
  [M]: the main loop woke every 2 s and, for its first 150 rounds (~5 minutes), ran `collect` (dozens of
  `cat`/`ifconfig`/`ps` children) and wrote a snapshot to the stick mounted `-o sync`; a subshell copied every
  `/proc/kmsg` line to the stick; every 6 s the heartbeat ran `dmesg | grep | tail` and the framebuffer
  mirror. The stick writes also compete with squashfs reads on the same USB device.

## What changed

### Kernel configuration (both the default spike and the profiling variant)

- `CONFIG_SQUASHFS_LZ4=y`, `CONFIG_SQUASHFS_ZSTD=y` (`k612/inner.sh`). `SQUASHFS_XZ` and `SQUASHFS_ZLIB`
  stay, so every existing image still mounts. `LZ4_DECOMPRESS` and `ZSTD_DECOMPRESS` were already built in
  (for the initramfs decompressors), so only the two small squashfs wrappers are new. The profiling variant
  copies the spike's `.config`, so it gets the same options; its "spike config + perf events only" gate
  still holds.
- Considered and left as they are (from the 6.12.118 sources, `fs/squashfs/`):
  - **`SQUASHFS_FILE_DIRECT` instead of `FILE_CACHE`: not enabled.** In 6.12 the `readahead` operation
    (`squashfs_readahead`, file.c) is the same in both modes and already decompresses each block straight
    into the page-cache pages through a page actor; mmap faults (how libraries are refaulted) go through
    readahead too. The choice only changes `read_folio`, the single-page fallback when readahead is not
    used. The `read_page` buffer (one block, 256 KiB) is allocated at mount in both modes (super.c), so
    `FILE_DIRECT` saves no memory and no page is held twice in either mode on the readahead path. The gain
    is one memcpy on a fallback path; the risk is a code path never run on this unit. Not worth it here.
  - **`SQUASHFS_FRAGMENT_CACHE_SIZE`: stays 3.** Each entry is one block (256 KiB with the current images):
    768 KiB pinned per mounted image. More entries cost RAM the unit does not have; fewer need
    `SQUASHFS_EMBEDDED` and re-decompress the fragment blocks that hold the tails of many small files.
    A smaller image block size (the image build's choice) shrinks both this cache and `read_page`
    proportionally, and also the work per refault.
  - **`SQUASHFS_DECOMP_SINGLE`: stays.** One CPU: one decompressor (one stream state) is right; the
    multi variants only help with parallel readers on several CPUs.
- New `verify.sh` gates: `SQUASHFS_XZ`, `ZLIB`, `LZ4`, `ZSTD` built in; `FILE_CACHE`, `DECOMP_SINGLE`,
  3 fragments; the four `squashfs_*_comp_ops` plus `lz4_decompress_safe` and `ZSTD_decompressDCtx` in
  `System.map`; `SWAP`, `ZRAM`, `ZSWAP` off.

### initramfs `init`

- Default (no command-line word): the start-up diagnostics stay as they were (panel text and the
  heartbeat every 6 s, the first small write to the stick, the kernel log saved once line by line, the stick
  root mounted). Once the stick root is mounted **and** the network bring-up has finished (`net_up` now
  records its exit status in `/run/p2000-net.status`, or `none` without a carry archive), or after 60 rounds
  (~2-3 minutes) at the latest, init:
  1. writes one snapshot `snap-quiet.txt` (the old `collect`, which includes `dmesg`), if the stick is still
     in the SCSI `running` state;
  2. remounts the stick read-only (`mount -o remount,ro`); if that is refused, `remount,async` (at least no
     more `-o sync`);
  3. says so on the console and in the kernel log, and from then on only runs `sleep 60` in a loop.
  No per-line kmsg copy subshell is started, and there are no periodic snapshots.
- Why the stick stays mounted: `root_up` loop-mounts `/mnt/p2000-root.sqsh` (`mount -t squashfs -o
  loop,ro`), so the FAT file system must stay; busybox opens a `ro` loop file read-only, and nothing else
  keeps a file open for writing once logging stops, so the read-only remount should succeed [U]. Read-only
  also means no dirty FAT metadata when the unit is powered off.
- Why PID 1 keeps a loop rather than `exec sleep infinity`: orphaned processes are re-parented to PID 1, and
  busybox ash reaps any child (`waitpid(-1)`) while it waits for its foreground `sleep`; `sleep` itself would
  reap nothing. The loop also still notices a stick inserted late (the device glob is a shell builtin test,
  no child): it mounts it, saves the kernel log, mounts the stick root and remounts read-only as above.
- `p2000.diag=1` on the kernel command line restores the old behaviour for the whole run: every kernel line
  copied to `kmsg.log` (stopping at the first failed write or a non-running stick), a snapshot every 2 s for
  the first 150 rounds, the heartbeat forever, the stick mounted `-o sync`, never quiet.
- `initramfs/quiet-test.sh` (not in the initramfs) runs init's main loop on the build host with every side
  effect stubbed (mount, collect, sleep, root_up …) and prints a trace. `verify.sh` runs five scenarios
  (stick, no stick, late stick, refused read-only remount, `p2000.diag=1`) and checks that the default ends
  in nothing but `sleep 60`; it also checks that the `/init` inside the built initramfs
  (`usr/initramfs_data.cpio`) is byte-identical to `initramfs/init`. Traced with dash and with the image's
  busybox 1.35 `sh` (armel, under qemu-user) [M]; `sh -n` passes; shellcheck is not installed here.

## Would zram swap (lz4) help? (assessment, not enabled)

Today there is no swap, so under pressure the kernel can only reclaim file pages, and those are exactly the
squashfs pages whose refaults cost the decompression above; anonymous memory of idle processes (daemon
heaps, the Rust/GStreamer services' cold allocations) stays resident regardless. A small zram device (say
24-32 MiB disksize, lz4, `vm.page-cluster=0`) would let reclaim push cold anonymous pages there at roughly
2-3:1, keeping more of the hot library pages cached. Cost: `CONFIG_SWAP` + `ZRAM` + `ZSMALLOC` +
`CRYPTO_LZ4` (on the order of 50-100 KiB of kernel [E]), RAM for the compressed pages and zsmalloc metadata,
and CPU for each 4 KiB compress/decompress on the single A5 (tens of µs per page [E], far below a 256 KiB
xz block, but it lands in the same bursts, and a swapped-out page in a realtime audio thread adds fault
latency unless that thread's memory is locked). zram pages are allocated movable, so the ~21 MiB free CMA
can hold them. With LZ4 or zstd images the refault cost itself drops several-fold, so measure that first;
zram is the next experiment only if `workingset_refault_file` stays high.

## Hashes and sizes

Built 2026-11-24 with `k612/build.sh` (full build from a pristine tree) and `k612/perf/build.sh` (BASE
moved to the new spike image) [M]:

| artifact | before (bytes, sha256) | after (bytes, sha256) |
| --- | --- | --- |
| `zImage-spike` | 4,381,413 `cc78ade4f20a172840be7647986735f0e4ec6df61d9defd02bb7829fdc75d38c` | 4,381,877 `e637868c31061b214e34b636bb60ecd56acea9ebb6d351b2d4a0263191d35c72` |
| `zImage-spike-i2cgpio2` | 4,381,409 `4b9a0716…15a0` | 4,381,873 `3e39c61b139b7f136ea33d70b5a422407d21b4cff2d6be50a9a52edb57f66ff2` |
| `zImage-spike-perf` | 4,525,109 `c64527e9ea317fd9be9f97db7a574183cc4a71e045d036d0b61395a0afa1052e` | 4,529,349 `9852d1da8d39b0a06f86e6b0c6ede256300d7aa778af727f55daf239d6e93f08` |
| `zImage-spike-perf-i2cgpio2` | 4,525,105 `00d6c95e…3d7a` | 4,529,345 `314516a32f79c25500ae2db76b56305535c5ea561a1eb5f6d7e32f65b27475d1` |
| `zImage-spike-perf-pmu` | 4,525,153 `9eb3e34e…d604` | 4,529,393 `4be73d0651777aa446e3da85003692b5de7db5b9c8eb6cee717e89b5d6d99c4f` |
| `vmlinux` (perf, host symbols) | `dbabe072…82c8` | `15184a7cf25f985e2748529d80356e55633c7d5f26c5d69e7607981c48d63f9a` |
| `perf` (static, stripped) | 2,060,616 `d167daf7…cffcb` | unchanged (same hash) |

- Config difference from the previous builds: exactly `SQUASHFS_LZ4=y` and `SQUASHFS_ZSTD=y`, in both.
- Modules: each build rebuilt its own 44 modules (six groups plus `hx170dec`/`memalloc`). They are
  byte-identical to the previous build *of the same variant* (the two options are built-in squashfs code
  that no module uses), and none of the perf variant's 44 files equals the spike's: the two sets stay
  separate. Load only the modules from the directory of the kernel that is running.
- `verify.sh`: default VERIFIED (280 ok, 0 FAIL); `P2000_VARIANT=perf` VERIFIED (308 ok, 0 FAIL).
- `research/profiling-perf.md` still lists the pre-change hashes; this table supersedes them.

## To verify on the unit [U]

1. Boot the new default `zImage-spike` (and separately `zImage-spike-perf`): console, Wi-Fi, SSH as before.
2. The stick root mounts from an **lz4** image and from a **zstd** image (`cat /newroot/etc/p2000-root`,
   `dmesg | grep -i squashfs`), and an existing **xz** image still mounts.
3. init goes quiet: the console and kmsg show `init quiet at … s`, `stick: logging done, /dev/sdX remounted
   read-only`; `grep /mnt /proc/mounts` shows `ro`; `ps` shows PID 1 with only a `sleep 60` child;
   `snap-quiet.txt` is on the stick; no new files appear in `p2000-diag/runN/` afterwards. With
   `p2000.diag=1` on the command line the old snapshots and `kmsg.log` streaming return.
4. A perf capture of the Siri start on the profiling kernel with an lz4 or zstd image: `lzma_main`,
   `dict_repeat`, `lzma_len`, `crc32_body` gone (replaced by much smaller `LZ4_decompress_*` /
   `ZSTD_*` shares), `init`/`cat`/`ps`/`sh` gone from the top, and `workingset_refault_file` (from
   `/proc/vmstat`, before and after) compared with the 11802 of the xz run.
