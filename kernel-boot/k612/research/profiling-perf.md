# Profiling with perf under the 6.12 spike

Offline work, nothing run on the unit. Goal: find where the CPU goes in the three open cases of the fourth
CarPlay session (`docs/KERNEL_612.md`, 2026-11-24): (1) the music streaming thread `rtpjitterbuffer0:src` in
`livi-gst-host` at about 11 % with `avdec_aac`; (2) Siri, 100 % busy with 24-36 % system time and WirePlumber at
11-23 %; (3) `tokio-rt-worker` in `livi-core` at 6 % while only forwarding audio.
Evidence tags: [M] measured here, [E] estimate, [U] unverified on the unit.

## What was built

`k612/perf/build.sh` (Docker, about 2 minutes incremental; output `kernel-boot/build/k612/perf/`, ignored):

- **A separate kernel variant.** The spike's source volume `p2000-k612-src` is mounted read-only and copied
  into `p2000-k612-perf-scratch`, only while it still holds the spike image `cc78ade4…`. In the copy only, the
  spike's exact `.config` gets `PERF_EVENTS`, `ARM_PMU` (so `HW_PERF_EVENTS`, `ARM_V7_PMU`) and `KALLSYMS_ALL`
  (`KALLSYMS` was already on), and `UPROBE_EVENTS` off: it defaults to y with perf events and would pull in the
  whole tracing core (`TRACING`, `EVENT_TRACING`, ring buffer, tracepoints). That cost 455 KiB more zImage
  [M] and would be useless here: the static perf has no libtraceevent, so it cannot use tracepoints, and
  software events do not need them. The only other symbols that change are the ones these select
  (`HAVE_HW_BREAKPOINT`, `MODULES_TREE_LOOKUP`); `verify.sh` fails on any other difference.
- **Its own modules.** All 44 modules (the six groups and `hx170dec`/`memalloc`) are rebuilt in the copy, with
  the spike's groups and load orders. **Never load the default spike's modules into this kernel:** the
  vermagic string is the same (`6.12.118 mod_unload ARMv7 p2v8`), so `insmod` would accept them, but struct
  layouts differ; all 44 module files differ from the spike's [M].
- **Static perf** from `tools/perf` of the same 6.12.118 tree: armhf, glibc static, `-Os`, every optional
  library off (`NO_LIBELF`, `NO_LIBTRACEEVENT`, `NO_LIBPYTHON`, `NO_LIBPERL`, `NO_SLANG`, `NO_LIBUNWIND`,
  `NO_DWARF`, `NO_LIBBPF`, `NO_ZLIB`, `NO_JEVENTS` and the rest, see `perf/inner.sh`). It records, counts and
  lists; it cannot resolve user-space symbols (no libelf), which is done on the host. perf's own minimal ELF
  code still reads build IDs, so `perf.data` carries the build ID of every DSO hit and of the kernel
  (`/sys/kernel/notes`) and module (`/sys/module/*/notes`).
- **An opt-in PMU device tree** (`perf/ark1668-p2000-spike-perf-pmu.dts`, image `zImage-spike-perf-pmu`): the
  default device tree plus `pmu { compatible = "arm,cortex-a5-pmu"; }` with no interrupt. See "Hardware PMU".

| artifact | bytes | sha256 |
| --- | --- | --- |
| `zImage-spike` (default, unchanged) | 4,381,413 | `cc78ade4f20a172840be7647986735f0e4ec6df61d9defd02bb7829fdc75d38c` |
| `zImage-spike-perf` | 4,525,109 | `c64527e9ea317fd9be9f97db7a574183cc4a71e045d036d0b61395a0afa1052e` |
| `zImage-spike-perf-i2cgpio2` | 4,525,105 | `00d6c95e20bf85d573013efca8b140f61a1386730e974fecbc6f8dfe67343d7a` |
| `zImage-spike-perf-pmu` | 4,525,153 | `9eb3e34e495533187f60a70d61278e813f0c9dbfccdf450f7adcccab6ffad604` |
| `vmlinux` (host-side kernel symbols) | 12,032,468 | `dbabe07263e4482c391f9a56a397a8e59989b33ca6680afc6438d0299ec582c8` |
| `perf` (stripped, uploaded) | 2,060,616 | `d167daf7c5dd2a51f736c7614c9604e7cd800618e3d50b891db36e83242cffcb` |
| `perf.unstripped` | 3,021,196 | `684020ea8ac8525a57b19194d53b6a2c42d9209fa3fab273e22e92423d8337ff` |

- **Size [M]:** +143,696 bytes of zImage (+3.3 %), well inside kboot's 7 MiB. The same hashes came out of two
  separate incremental builds.
- **Default build untouched [M]:** the spike's build was not rerun; its source volume, `build/k612/` and
  `zImage-spike` (`cc78ade4…`) are as before. `verify.sh` on the default output: VERIFIED (259 checks, one more
  than before: `CONFIG_PERF_EVENTS` must be off in the default spike).
- **Checks [M]:** `P2000_VARIANT=perf verify.sh` runs every default gate (config, DT contents, module groups,
  vermagic, W=1 logs, patches) on the variant's files, plus: the perf options and symbols
  (`sys_perf_event_open`, `cpu_clock_event_init`, `perf_swevent_hrtimer`, `armv7_a5_pmu_init` …), config =
  spike + the listed options, no PMU node in the default DT, the PMU DT = default + the interrupt-less node,
  `vmlinux` with a build ID, perf static ARM ≤ 4 MiB from the 6.12.118 tree, same module groups and orders as
  the spike: VERIFIED (287 checks).
- **perf under qemu-user [M]:** `perf --version` prints `perf version 6.12.118`; `perf version --build-options`
  shows every library off. `perf list sw` lists only the `tool` events (`duration_time`, `user_time`,
  `system_time`): it probes each software event with `perf_event_open`, which qemu-user does not implement
  (ENOSYS, error 38). `perf record -a -e cpu-clock` parses the event and then fails with the same ENOSYS.
  Neither says anything about the unit, where the kernel has the syscall [U].

## Capture on the unit (documented, not run)

**Booting the profiling kernel is a jump that the user approves.** `unit.sh` (not changed here) always boots
`build/k612/zImage-spike` with `build/k612/modules`. Proposed change for whoever owns `unit.sh`, so that one
environment variable selects the variant (image name, modules and its `verify.txt` together):

```sh
K612_OUT=${K612_OUT:-$HERE/build/k612}        # kernel-boot/build/k612/perf: the profiling variant
K612="$K612_OUT/${K612_IMAGE:-zImage-spike}"  # K612_IMAGE=zImage-spike-perf
M612="$K612_OUT/modules"
# every "$HERE/build/k612/verify.txt" -> "$K612_OUT/verify.txt"
# every "image=$DIR/zImage-spike"     -> "image=$DIR/$(basename "$K612")"
```

then `K612_OUT=kernel-boot/build/k612/perf K612_IMAGE=zImage-spike-perf CP_HAND=rhd WIFI_COUNTRY=AU
FB=0x0b400000 sh kernel-boot/unit.sh up-612 --confirm`. Until then the variant cannot be booted through
`unit.sh`; do not copy its files over `build/k612/`.

With the variant running and CarPlay in the state to measure, over the existing control socket (as `unit.sh`
does it; `S` and `H` are shorthands):

```sh
S="ssh -F /dev/null -o BatchMode=yes -S $HOME/.ssh/p2000-ctl root@192.168.43.1"
P=kernel-boot/build/k612/perf
# once per boot: perf (2 MB) and the wrapper into the stick root's tmpfs /tmp, read back
$S 'mkdir -p /newroot/tmp/perf && cat > /newroot/tmp/perf/perf && chmod 700 /newroot/tmp/perf/perf' < $P/perf
$S 'cat > /newroot/tmp/perf/perf-capture.sh' < kernel-boot/k612/perf/perf-capture.sh
$S 'cat /newroot/tmp/perf/perf' | shasum -a 256          # d167daf7…
$S 'p2000-root /tmp/perf/perf list sw'                    # cpu-clock, task-clock, … must be listed
# one capture: 10 s, 249 Hz, system-wide; prints the .info and the file name
$S 'p2000-root sh /tmp/perf/perf-capture.sh 10'
# stream back, check, delete on the unit
mkdir -p kernel-boot/build/k612/logs/perf
for f in perf-STAMP.data perf-STAMP.info; do $S "cat /newroot/tmp/perf/$f" > kernel-boot/build/k612/logs/perf/$f; done
shasum -a 256 kernel-boot/build/k612/logs/perf/perf-STAMP.*    # = the sums the wrapper printed
$S 'rm -f /newroot/tmp/perf/perf-STAMP.*'
# at the end of the session
$S 'rm -rf /newroot/tmp/perf'
```

`perf-capture.sh SECONDS [FREQ]` (in `k612/perf/`): refuses more than 30 s, a frequency outside 50-1000, a
kernel without perf events, a second perf, an output directory that is not tmpfs/ramfs/rootfs, or less than
16 MiB available. It runs `nice -n 10 perf record -a -e cpu-clock -F 249 -m 512K -N -o …` with no workload
child, stops it with SIGINT after SECONDS (perf exits 130 then, reported as 0), and also on INT/TERM/HUP; a
watchdog stops perf SECONDS+20 s after the start should the script be killed. `-N`: no copies of libraries in
a build-ID cache on the unit. `PERF_CALLGRAPH=kernel` adds `-g --kernel-callchains`. It runs inside the stick
root (`p2000-root`) so that the services' libraries are recorded as `/usr/lib/…` both when perf reads
`/proc/PID/maps` at the start and when the kernel reports new mappings; the UI, which runs outside the chroot
from `/tmp/openp2000-ui`, still shows as `/tmp/openp2000-ui/openp2000-ui`. Tested with Debian's perf in an arm64 container
[M]: argument checks, the tmpfs refusal, a 2 s capture, a 1 s kernel-call-graph capture and a TERM after 3 s
of a 20 s capture (perf stopped, data written, nothing left running).

Which captures answer the three questions [E]: music playing (question 1 and 3), 10 s; Siri reply and
microphone (question 2), 10 s started just before the request; one with `PERF_CALLGRAPH=kernel` during Siri
for the system time.

## Report on the host

`sh kernel-boot/k612/perf/report.sh kernel-boot/build/k612/logs/perf/perf-STAMP.data [STICK_IMAGE]` (Docker
image `p2000-perf-report:1`: Debian trixie with its `linux-perf` 6.12.118, built from `perf/report/Dockerfile`
on first use). It writes `perf-STAMP.data.report.txt` beside the data: capture header and sample count,
symbol coverage of every hit DSO, then tables with samples and shares per thread (tid:comm), per thread name,
per DSO, thread name x DSO, per DSO and symbol, kernel only, kernel time per thread name, kernel call chains
when recorded, and per DSO and symbol for each focus thread name (`COMMS`, default `rtpjitterbuffer`,
`wireplumber`, `tokio-rt-worker`, `pipewire`, `pipewire-pulse`, `livi-gst-host`, `data-loop.0`). Thread names
are the kernel's 15-character comm: `rtpjitterbuffer0:src` is `rtpjitterbuffer`; the several tokio workers
share one name and are told apart in the per-thread table.

Symbols, all matched by build ID (a file that is not the one that ran is reported, not used):

- **(a) Kernel:** the variant's `vmlinux` (`-k`; the coverage line compares its build ID with the one recorded)
  and its unstripped modules (`build/k612/perf/symbols/`), added to perf's build-ID cache inside the container:
  perf looks for modules under the host's own `/lib/modules/<uname -r>`, not the symbol root.
- **(b) Debian libraries:** the stick image (default `build/k612/rootfs/p2000-root.sqsh`, `900ed3a6…`, which
  must be the image that ran) is extracted once into the Docker volume `p2000-perf-symroot` (one directory per
  image; a volume because the macOS file system is case-insensitive and the Debian tree has names differing
  only in case). The libraries are stripped (`.dynsym` only: exported functions, static ones show as raw
  addresses). `DEBUGINFOD=1` fetches the debug file of every hit DSO lacking one from
  `debuginfod.debian.net` (sends build IDs only) into `usr/lib/debug/.build-id/` of the symbol root, where perf
  finds it. Checked against this image [M]: debug files exist for `libgstaudio`, `liborc-0.4`, `libgstreamer`,
  `libgstbase`, `libpipewire-0.3`, `libwireplumber-0.5`, `liblua5.4`, `libpulse` and `libglib-2.0`; none for
  `libc.so.6` (Debian ships glibc's as `libc6-dbg`, not as a dbgsym the server indexes) and none for
  `libavcodec`/`libavutil` (the slim FFmpeg is our own build; keep an unstripped build, see (c)). Without the
  network: `apt-get download <package>-dbgsym=<version>` from `deb.debian.org/debian-debug` (trixie-debug;
  versions in `build/k612/rootfs/packages.txt`; superseded versions only on `snapshot.debian.org`), then
  `dpkg-deb -x` into the symbol root.
- **(c) LIVI and UI binaries:** there are no unstripped copies of what runs. The binaries are
  glibc-dynamic armhf PIE executables with build IDs (not musl), and the fork's `embedded` profile has
  `strip = true`; `.local/mrlivi-build/` holds only the stripped files (`artifacts/openp2000-app/*` =
  `target/armv7-unknown-linux-gnueabihf/embedded/*`, same build IDs as the stick image's manifest) and an empty
  `target/sym` [M]. Their `.dynsym` is nearly empty, so `livi-core` and `livi-gst-host` samples resolve only to
  addresses. To get symbols: rebuild the same commit with `CARGO_PROFILE_EMBEDDED_STRIP=false` into a separate
  `CARGO_TARGET_DIR` (not done here: the fork and its cache are someone else's), then
  `LIVI_SYMS=<dir with the unstripped binaries> report.sh …`. `perf/livi-syms.py` accepts an unstripped file
  only if every loaded segment equals the deployed binary's (ignoring the build-ID bytes and the ELF header's
  section-table fields), and writes it under the deployed build ID as a debug file. Tested with a C program
  linked with and without `-s` (accepted, `.symtab` and the deployed build ID in the result) and with changed
  code (refused) [M]; whether a Rust rebuild with symbols gives identical loaded segments is [U]. Files in
  subdirectories map to the same path in the image (for an unstripped slim FFmpeg).

The report pipeline was run end to end on perf.data recorded natively in an arm64 container with a squashfs
made from that container's `/usr` [M]: extraction, build-ID coverage, a debug file fetched by debuginfod
(static functions of `dash` resolved from it), all tables, the call-chain section. Not tried on armhf
perf.data: perf.data from the unit does not exist yet [U].

## Expected overhead [E]

- Sampling: one hrtimer interrupt per sample (period 4.016 ms at 249 Hz), a sample record of about 56 bytes
  (IP, TID, time, ID, CPU, period). At a few microseconds per sample on the Cortex-A5 this is a fraction of
  1 % of the core; perf itself wakes only when half of its 512 KiB buffer is full (more than 20 s of samples),
  so normally once at the end. 249 Hz, not 250: 250 Hz (4 ms) repeats its phase against the 10 ms tick every
  20 ms and would over- or under-count tick-locked work.
- Start and end: perf reads `/proc/*/maps` and the task lists of all processes before sampling, and processes
  its samples for build IDs at the end: a burst of CPU (estimated well under a second), mostly outside the
  measured window. perf.data for 10 s: some hundred KiB to about 1 MiB (it was 0.4-0.8 MB for 2 s of a
  14-CPU container with many processes) [E]. perf's own samples show up as thread `perf`.
- Kernel call chains (`PERF_CALLGRAPH=kernel`): the kernel unwinds its stack with the ARM unwind tables
  (`UNWINDER_ARM`, already in the spike; no frame pointers needed) at each sample, and stores 8 bytes per
  frame: more CPU per sample and a few hundred KiB more per 10 s. User call chains are not usable: perf's ARM
  user unwinder follows APCS frame pointers, and Debian armhf and the Rust binaries are built without them
  (Thumb-2); DWARF unwinding (`--call-graph dwarf`) would copy kilobytes of stack per sample and needs libdw
  in the recording perf: not built in.
- RAM: perf binary 2 MB and the data in tmpfs, perf's own heap a few MB; the wrapper refuses below 16 MiB
  available.

## Limits

- **No hardware events, software sampling only.** `cpu-clock` is an hrtimer per CPU (high-resolution timers
  are on in the spike: check `hres_active : 1` in `/proc/timer_list`; in low-resolution mode samples would be
  quantised to the 10 ms tick).
- **Interrupts-off skew.** A timer sample cannot land in code that runs with interrupts disabled; that time is
  attributed to where interrupts come back on (`_raw_spin_unlock_irqrestore`, `arch_local_irq_enable`, the end
  of `__do_softirq` or of an interrupt handler). ARMv7 Linux has no NMI for perf, so a PMU with an interrupt
  would have the same skew.
- **No vDSO on this kernel**: `CONFIG_VDSO` is off and, without the ARM architected timer, could not serve
  `clock_gettime` anyway (the ARK timer is MMIO). Every `clock_gettime` of GStreamer, PipeWire and tokio is a
  system call; expect it, and `ark_timer` reads, in the system-time tables.
- **JIT and interpreters:** ORC compiles GStreamer's audio inner loops (`audioconvert`, `volume`, …) into
  anonymous executable memory: those samples land in an `[anon]`/`[unknown]` DSO with no symbol, and should be
  counted as "ORC code" of the thread that ran them. `ORC_CODE=backup` in the service environment makes ORC
  run its C fallback functions instead (named symbols in `liborc`/`libgst*`), at a different cost. WirePlumber
  runs Lua: symbols show the interpreter (`luaV_execute` …), not which script.
- **Stripped binaries** as above: Debian libraries need debug files for static functions; LIVI, UI and the
  slim FFmpeg need an unstripped rebuild.
- **No tracepoints** (scheduling, interrupts): left out on purpose (above). Context switches and page faults
  can still be counted with software events (`perf stat -e context-switches,cpu-migrations,page-faults -a`).

## Hardware PMU (research, not booted)

The Cortex-A5 has a PMU (cycles, instructions, cache and TLB events) in CP15, so its registers exist on any
A5. What is not known is whether the ARK1668 routes the core's overflow interrupt (nPMUIRQ) to a VIC line, and
which: neither the stock 3.4 kernel nor Limcet's 4.19 device trees (`ark1668.dtsi` and the board files;
their only `pmu` strings are commented-out GPU power-domain settings) describe a CPU PMU. A sampling PMU needs

```dts
pmu {
	compatible = "arm,cortex-a5-pmu";
	interrupt-parent = <&vic…>;	/* unknown */
	interrupts = <…>;		/* unknown: nPMUIRQ's VIC line, if it is wired at all */
};
```

`zImage-spike-perf-pmu` carries the node without `interrupts`. The 6.12 driver then registers the PMU with
`PERF_PMU_CAP_NO_INTERRUPT` ("no irqs for PMU, sampling events not supported"): `perf stat -e
cycles,instructions,cache-misses` works, sampling on them does not. Counters are 32-bit and without an
interrupt a wrap is only caught if the counter is read before it wraps twice: use `perf stat -I 1000` (at 1 GHz
a counter wraps every 4.3 s). Finding the interrupt would take reading the vendor's interrupt map or testing
candidate lines on the unit, each a separate approved step. [U] entirely: the node has not been booted.

## Unverified

- Everything on the unit: the variant boots (it is the spike plus perf events; boot not tried), its modules
  load, `perf list sw`, the capture's overhead and file size, the build IDs recorded by the minimal perf, the
  paths recorded from inside the chroot, and the host report on armhf data.
- That an unstripped Rust rebuild matches the deployed LIVI binaries' loaded segments.
- The interrupt-less PMU node (probe message, counts).
