# The L2 cache (PL310) after a cold start from U-Boot

Date: 2026-12-06. Offline work only: no register of the unit was read; the unit was not touched.
Labels: **[V]** verified (file:line, disassembly address, build check), **[I]** inference,
**[U]** unknown.

## 1. Observation

Same CarPlay work, about 20 % more CPU on the stick-free (U-Boot) start than in every earlier
benchmark, all of which ran after a kboot jump from stock 3.4 [V `docs/KERNEL_612.md:1026`].
The two boot logs differ in the L2 set-up:

| | kboot from stock (`logs/session-20261206/rehearsal-run1/kmsg.log:28-33`) | U-Boot cold start (`logs/session-20261206/coldboot-run2/kmsg.log:28-30`) |
| --- | --- | --- |
| early BRESP | `L2C-310 early BRESP only supported with Cortex-A9` (stock had set it) | — |
| A9 bits | `L2C-310: disabling Cortex-A9 specific feature bits` | — |
| prefetch | `L2C-310 I prefetch enabled, offset 1 lines` | **no line: no prefetch** |
| power | `dynamic clock gating enabled, standby mode enabled` | same |
| AUX_CTRL | `0x2e020000` | `0x06020000` |
| CACHE_ID | `0x410060c9` (PL310 r3p3) | same |

## 2. Why: mainline keeps what it finds

Linux 6.12 `arch/arm/mm/cache-l2x0.c` [V, source in volume `p2000-k612-src`]:

- `l2x0_of_init` (line 1761) reads the hardware first (`data->save`, `l2c310_save`: latencies,
  prefetch control, power control), then `l2c310_of_parse` (1126) applies only the device-tree
  properties that are present; our machine passes `l2c_aux_mask = ~0`, `aux_val = 0`
  (`src/mach-arkmicro/ark1668.c:17`), so every AUX bit the device tree does not name is kept.
- `l2c310_configure` (568) then writes the saved latencies, prefetch and power registers back.
- Power control defaults to clock gating + standby on (`l2c310_of_parse`, "power = … |
  L310_DYNAMIC_CLK_GATING_EN | L310_STNDBY_MODE_EN") on both paths, which is why both logs show it.
- kboot ends in stock's `soft_restart` (`src/kboot_main.c:516`), which turns the L2 off but leaves
  its registers; the 6.12 log shows the enable path ran (`l2c310_enable` messages), so 6.12 saw
  L2 disabled with stock's register values and kept them [V log, I mechanism]. After U-Boot the
  L2 was never enabled: reset values.

Our device tree had no L2 properties (`ark1668-p2000-spike.dts:109-114`, same as Limcet's
`arch/arm/boot/dts/ark1668.dtsi:48-53`; Limcet's `mach-arkmicro/ark1668.c:24` also passes
`l2c_aux_mask = ~0UL`), so the kboot runs only performed well because they inherited stock.

## 3. What stock 3.4 sets (vendor Image disassembly)

`kernel-boot/build/vendor/Image` (VA = file offset + 0x80008000), objdump -D -m arm [V]:

- `0x80018778-0x80018830`, the ARK machine's L2 init:
  - `ioremap(0x70000000, 0x1000)`;
  - **tag RAM latency** (0x108): read, `bic #0x770`, `bic #7` (all three fields cleared = 1 cycle
    setup/read/write), written back; **data RAM latency** (0x10C): the same;
  - `l2x0_init(base, aux_val = 0x6c000001 | ((CACHE_TYPE & 0x700) << 9), aux_mask = 0x8200c3fe)`
    (`0x80018810-0x8001882c`). 0x6c000001 = bit 30 early BRESP, 29 **instruction prefetch**,
    27 non-secure interrupt access, 26 non-secure lockdown, 0 full line of zeros; bit 28 (data
    prefetch) is outside the mask and not in the value: **data prefetch off**.
- `0x805cc65c`, 3.4's `l2x0_init` (reads AUX 0x104, writes it, sets CTRL 0x100, prints the
  `l2x0: %d ways …` string at `0x8050951c`).
- A scan for stores to offsets 0xF60 (prefetch control) found none; stock never writes the
  prefetch control register [V-scan: direct offset stores only], so its offset stays 0 ("1
  lines") and double linefill stays off on both paths.
- Resulting stock AUX: `(0x02020000 & 0x8200c3fe) | 0x6c000001 | 0x00020000 = 0x6e020001` [I from
  the reset value]; mainline on this Cortex-A5 drops bits 30 and 0 → `0x2e020000`, exactly the
  kboot log [V].
- CPU side: no `mcr/mrc p15, 0, …, c1, c0, 1` (ACTLR) anywhere in the stock Image [V-scan], and
  none in kboot (`src/kboot_stub.S` only invalidates the branch predictor) or our sources. Our
  configuration is uniprocessor (`CONFIG_SMP` not set [V `build/k612/install/config`]), so
  mainline's `__v7_ca5mp_setup` ACTLR write is not built in either. ACTLR is therefore whatever
  U-Boot leaves on **both** paths; SCTLR (caches, branch prediction) is set by mainline's
  `__v7_setup` on both. **No CPU-side difference was found** [I]. Clocks/PLLs are Nboot's on both
  paths (`research/cold-boot-contract.md:71`).

## 4. Chosen settings (all four install device trees, via `ark1668-p2000-install.dts`)

```
cache-controller@70000000 {
	prefetch-instr = <1>;          /* AUX bit 29, as stock */
	prefetch-data = <0>;           /* stock leaves it off */
	arm,prefetch-offset = <0>;     /* "offset 1 lines", stock never writes 0xF60 */
	arm,tag-latency = <1 1 1>;     /* stock clears the fields: 1 cycle */
	arm,data-latency = <1 1 1>;
	arm,dynamic-clock-gating = <1>;
	arm,standby-mode = <1>;
};
```

Not set: double linefill (stock does not), early BRESP and full line of zeros (A9 only; mainline
drops them on an A5 anyway), bit 27 non-secure interrupt access (no device-tree property; it
controls who may access the interrupt registers, not speed). The spike device tree is unchanged.
`install/verify.sh` checks every property in each built DTB (and that no double-linefill or
early-BRESP property is present) [V: both builds VERIFIED, identical DTBs twice].

The latencies matter beyond the prefetch bit [I]: after kboot mainline wrote back stock's 1-cycle
values; after U-Boot it wrote back the reset values, which are set by the SoC's tie-off pins and
are unknown [U]. They are now 1 cycle on both paths, as stock runs them on every cold start.

## 5. Expected on the first cold start with these kernels

```
L2C: DT/platform modifies aux control register: 0x02020000 -> 0x22020000
L2C-310 I prefetch enabled, offset 1 lines
L2C-310 dynamic clock gating enabled, standby mode enabled
L2C-310 cache controller enabled, 8 ways, 128 kB
L2C-310: CACHE_ID 0x410060c9, AUX_CTRL 0x26020000
```

(`0x26020000` instead of kboot's `0x2e020000`: only bit 27.) After a kboot jump nothing changes
(`0x2e020000`, the same lines as the rehearsal). The latency registers are not printed; a
read-only `devmem 0x70000108` / `0x7000010c` over SSH should give `0x00000000` and `devmem
0x70000f60` `0x20000000` (the main session decides whether to read them) [I].

## 6. Unverified [U]

- That this explains the ~20 %; the CPU comparison has to be repeated with the new kernel.
- The reset latency values on this SoC (never read).
- Whether 1-cycle latencies are safe after a cold reset: stock does exactly this on every
  cold start [V disassembly], so [I] yes.
