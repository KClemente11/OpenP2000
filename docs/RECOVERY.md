# Recovery guide

This guide is for an owner whose unit does not start properly after an
OpenP2000 install, or who wants the original system back. Read it once
**before** you install anything, and prepare the sticks it describes while the
unit still works.

Nothing here is guaranteed. From the testing on one unit, recovery from a USB
stick is **expected to work** as long as the unit's boot loaders are intact.
OpenP2000 never writes them. The [evidence box](#evidence) at the end says
exactly what was run on the car and what was only tested offline.

Sources: [uboot-recovery.md](../kernel-boot/k612/research/uboot-recovery.md)
(how the unit's U-Boot reads a stick),
[README-stick.md](../kernel-boot/k612/install/README-stick.md) (the stick
tool), [stick-free-install.md](../kernel-boot/k612/research/stick-free-install.md),
[KERNEL_612.md](KERNEL_612.md) (dated results from the car).

## Contents

- [Why recovery is usually possible](#why-recovery-is-usually-possible)
- [What you need](#what-you-need)
- [Before you install: checklist](#before-you-install-checklist)
- [The flash procedure, common to every stick](#the-flash-procedure-common-to-every-stick)
- [Which recovery fits](#which-recovery-fits)
- [A. Re-install the OpenP2000 kernel only](#a-re-install-the-openp2000-kernel-only)
- [B. Re-install the OpenP2000 kernel and root](#b-re-install-the-openp2000-kernel-and-root)
- [C. Go back to the original system](#c-go-back-to-the-original-system)
- [What recovery does not restore or touch](#what-recovery-does-not-restore-or-touch)
- [What can make a unit unrecoverable by stick](#what-can-make-a-unit-unrecoverable-by-stick)
- [Evidence](#evidence)

## Why recovery is usually possible

The unit starts in stages. Each stage lives in its own flash partition:

1. **Nboot and Stepldr** (partition `S-Loader`, mtd0) start the unit and load
   U-Boot.
2. **U-Boot** (partitions `U-boot`, mtd1, and `U-boot_back`, mtd2) starts the
   kernel. It also contains the vendor's **power-on USB updater**.
3. The **kernel** (mtd5) and the **root file system** (mtd6) are what
   OpenP2000 replaces.

OpenP2000 never writes mtd0, mtd1 or mtd2. So whatever is in the kernel and
root partitions, even a kernel that does not start at all, U-Boot still runs
first and its updater can rewrite those two partitions from a stick.

What the notes establish about the updater:

- It runs at **every power-on**, before the kernel is started. Nothing in
  Linux has to work, and no flag has to be set.
- There is **no key or button** that starts it. U-Boot checks exactly two
  things: an environment variable called `change-arkdata` must not be set
  (it normally is not), and the **reverse signal must be off**. In reverse
  gear the updater is skipped.
- It then looks at the USB stick in the unit's external USB port (the port a
  stick or phone cable normally goes in). It reads the first FAT partition
  and looks for a file called `update` in the top directory.
- `update` is a short text file. Each word in it names a partition to
  rewrite: `kernel` (file `zImage`), `filesystem` (file `rootfs.img`),
  `bootlogo` (file `bootlogo`), and others that the OpenP2000 tool never
  writes (`nboot`, `uboot`, `userdata`, ...).
- There is no version, date or signature check. U-Boot writes what the stick
  holds.
- If there is no stick, no `update` file, or the stick is not read, nothing is
  written and the unit starts as usual.

**Getting a clean power-on.** The updater needs a real power-on (a "cold
start"), not a restart from the menu. The notes describe a cold start as
switching the unit completely off (the car off long enough that the unit is
really off), inserting the stick, and switching on. My experience in my car
is that **holding the iDrive knob for about 10 seconds
restarts the unit**, and that a stick flash works after such a restart. The
notes do not describe that knob hold in detail. They record that a restart by
a held car button goes through the vehicle MCU, which briefly cuts power to
the main processor. One early test of that route (2026-12-02) did not flash;
the plain cold starts tried on the same day with the same stick did not
either, later cold starts did, and the reason for the early failures is still
open. If the knob hold does not lead to an update, switch the car off, wait,
and start again with the stick in.

## What you need

- **A USB stick.**
  - FAT32, with an MBR partition table and one partition. The updater reads
    FAT only (no exFAT, no NTFS). The stick tool refuses anything else and
    never formats a stick.
  - Free space: a few megabytes for a kernel-only stick, more than 128 MB for
    a kernel-and-root stick.
  - Use a **fast, ordinary stick**. U-Boot waits only about one second for the
    stick to answer after power-on. A stick that needs longer is not seen,
    and the unit starts normally without flashing. Two sticks worked on the
    tested car: an older 30 GB stick and a new SanDisk Ultra USB 3.2 32 GB
    with its factory FAT32. The notes also recommend a small, plain FAT32
    stick as the safest choice. Keep the stick that you have seen work.
  - Use one stick per purpose and keep nothing else on a recovery stick.
- **The unit's external USB port.** The updater reads only that port.
- **The original vendor update package for your unit.** OpenP2000 does not
  contain or distribute vendor firmware. Get the package from the unit's
  seller or vendor, and store a copy somewhere safe **before** you install
  OpenP2000. Without it you cannot go back to the original system.
  Mr12Volt publishes P2000 packages per car brand on its page
  [iPhone 17 series CarPlay disconnection fix](https://www.mr12volt.com/pages/iphone-17-series-carplay-disconnection-fix)
  (for BMW CIC: "BMW CCC CIC NBT"). P2000 only, never a P3000. That package
  is newer than the one OpenP2000 was examined against: whether it brings
  back a unit that runs OpenP2000 has not been tried, and
  `make-stick.sh recovery` may refuse its kernel. See
  [the vendor firmware notes](vendor-system/FIRMWARE.md#where-to-get-a-package).
- **A Mac** with this repository. The stick tool,
  `kernel-boot/k612/install/make-stick.sh`, needs macOS (`diskutil`).
- **Your OpenP2000 build**: the kernel and root image you installed, or a
  newer build. Keep the files of the build that worked.

## Before you install: checklist

1. Get the vendor's update package for your unit and keep two copies.
2. Write down what the original system reports: the system version and the
   **MCU version**. OpenP2000 never changes the MCU, but you will want to
   know what belongs on your unit.
3. Make the recovery stick (section C) and **label it**.
4. Check every stick with `--dry-run` first. A dry run runs all checks,
   prints the plan and writes nothing.
5. Test the recovery stick on the car while the original system is still
   installed. The kernel-only `recovery` stick writes back the kernel that is
   already there, so a good run changes nothing: you should see the vendor's
   upgrade screen and then the original system. This is the run that was done
   on the tested car. It is still a real erase and write of the kernel
   partition, so follow the flash procedure below.
6. If your unit shows a boot logo you want to keep, see
   [the boot logo](#what-recovery-does-not-restore-or-touch) before you ever
   flash another logo.
7. Flash only with a healthy car battery. Keep the ignition on, do not crank
   the engine and do not switch the car off while the upgrade screen is up.
   By the analysis of the MCU firmware, the vehicle MCU cuts the unit's power
   about 5 seconds after the ignition goes off.

## The flash procedure, common to every stick

1. Prepare the stick on the Mac (commands in sections A to C). Run the command
   with `--dry-run` first, then without. Every line of the final summary must
   say `ok`. The tool does not eject: run the `diskutil eject` command it
   prints.
2. In the car: **gear not in reverse.**
3. Switch the unit completely off. Insert the stick. Switch on.
4. Watch the screen.
   - A kernel update shows the **vendor's upgrade screen**.
   - A kernel-and-root update shows it for longer: a file of 80 to 100 MB is
     read, and the whole 106 MiB root partition is erased and written. The
     time was not measured. Be patient.
   - A boot-logo update is so small that no upgrade screen appears.
5. **Do not cut power while the upgrade screen is up.**
6. When the update is done the unit goes on to start the system that was just
   written. No restart by hand is needed.
7. **Take the stick out.** While a stick with a file called `update` is in the
   port, every cold start flashes again.
   - After an OpenP2000 install, OpenP2000 renames `update` to `update.done`
     on the stick once it is running from what was just flashed. Until you
     have seen `update.done` on the stick (check on the Mac), remove the stick
     as soon as the unit is up.
   - The original system never renames `update`. After going back to it,
     remove the stick as soon as the original system is up.
   - Nothing renames a boot-logo `update`.
8. Switch off, and start once more without any stick. That start is the proof.

If no upgrade screen appeared, nothing was written. Check: gear not in
reverse; the stick is FAT32 on MBR with the files in the top directory; the
unit was really off; try the other stick.

## Which recovery fits

| What you see | Try first | Then |
| --- | --- | --- |
| No Wi-Fi after a start, everything else works | Switch off and start again. The access point has sometimes failed to come up after a cold start. | If it never comes up: section B. |
| The UI is stuck or does not react | Switch off and start again (or the knob hold). | Section B. |
| Black screen, or the unit restarts in a loop, after a kernel-only update | Section A with the last kernel that worked. | Section B. |
| Black screen or boot loop after a kernel-and-root install | Section B with the last build that worked. | Section C. |
| You flashed the wrong image, or a build for another kernel | Section B with a matching kernel and root from one build. | Section C. |
| A banner on the screen asking for the stick | The OpenP2000 kernel found no usable root. Section B. | Section C. |
| You restored only the original kernel (`recovery`) on a unit that holds the OpenP2000 root, and it does not start | The original kernel cannot use the OpenP2000 root. Section B (OpenP2000) or section C (original). | |
| You want the original system back | Section C. | |
| Nothing at all on the screen at power-on, not even the first logo, with or without a stick | See [what can make a unit unrecoverable](#what-can-make-a-unit-unrecoverable-by-stick). | |

If SSH was already set up on the unit and the screen is the only problem, an
empty file named `p2000-ssh.on` in the top directory of any FAT32 stick
switches SSH on for that start. It authorises nothing new: only logins that
already exist work.

## A. Re-install the OpenP2000 kernel only

Use this when the root in the unit is a good OpenP2000 root and only the
kernel is wrong. Writes the kernel partition (mtd5) only.

The kernel must be from the **same build** as the root in the unit: a kernel
only loads the modules made for it. If in doubt, use section B.

1. The tool asks for the modules image of the kernel's build under the name
   `p2000-modules.sqsh`. Copy it to a path without blanks:

   ```sh
   cp kernel-boot/build/k612/install/nand/p2000-modules-nand.sqsh /tmp/p2000-modules.sqsh
   ```

2. Make the stick (dry run first):

   ```sh
   sh kernel-boot/k612/install/make-stick.sh --dry-run install /Volumes/STICK \
        kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx /tmp/p2000-modules.sqsh
   sh kernel-boot/k612/install/make-stick.sh install /Volumes/STICK \
        kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx /tmp/p2000-modules.sqsh
   ```

   The stick then holds `zImage`, `update` (8 bytes: `kernel`) and
   `p2000-modules.sqsh`. The kernel file may be at most 4,063,232 bytes; the
   tool refuses a larger one, because U-Boot itself does not check the size.
3. Follow [the flash procedure](#the-flash-procedure-common-to-every-stick).
4. It worked if the OpenP2000 UI comes up and the stick now holds
   `update.done` instead of `update`.

If the stick already holds a `zImage` or `update`, the tool shows them and
stops. Add `--force` to replace them.

## B. Re-install the OpenP2000 kernel and root

Use this when the root may be damaged, or kernel and root do not match.
Writes the kernel partition (mtd5) and then the whole root partition (mtd6),
in one power-on.

1. Make the stick (dry run first). `--allow-rootfs` is required: it confirms
   that the whole root partition will be rewritten.

   ```sh
   sh kernel-boot/k612/install/make-stick.sh --dry-run --allow-rootfs install-root /Volumes/STICK \
        kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
        kernel-boot/build/k612/rootfs-nand/rootfs.img
   sh kernel-boot/k612/install/make-stick.sh --allow-rootfs install-root /Volumes/STICK \
        kernel-boot/build/k612/install/nand/zImage-install-nand-mcutx \
        kernel-boot/build/k612/rootfs-nand/rootfs.img
   ```

   The stick then holds `zImage`, `rootfs.img` and `update` (20 bytes:
   `kernel` and `filesystem`). The tool checks that the kernel and the root
   image belong together, that the image is a sound UBI image, and that it
   stays within 688 erase blocks.
2. Optional: an empty file `p2000-diag.on` in the stick's top directory. The
   boot logs then reach the stick even if the unit stops early.
3. Follow [the flash procedure](#the-flash-procedure-common-to-every-stick).
   The upgrade screen stays up longer than for a kernel alone.
4. It worked if the OpenP2000 UI comes up, the stick holds `update.done`, and
   the next cold start **without a stick** brings up Wi-Fi and CarPlay.

Your settings and the phone pairing are in a separate state partition. This
flash does not touch it.

## C. Go back to the original system

The original kernel needs the original root. Once the OpenP2000 root is in
the unit, restoring only the original kernel does **not** give a working
system: restore kernel and root together.

There are three routes. Read all three before you choose.

### C1. Kernel only (`recovery`): only while the original root is still in the unit

This fits a unit where only the OpenP2000 **kernel** was installed and the
root partition still holds the original system.

```sh
P2000_STOCK_ZIP=/path/to/your/vendor-package.zip \
  sh kernel-boot/k612/install/make-stick.sh recovery /Volumes/RECOVERY
```

The stick then holds `zImage` (the original kernel) and `update` (`kernel`).
The tool accepts only the kernel it knows: the one in the vendor package dated
2022-11-21 (3,255,848 bytes, SHA-256 `04dc369f…46f9fc`). If your package
holds another kernel, the tool refuses it.

It worked if the vendor's upgrade screen appears and the original system
starts. Then remove the stick.

### C2. Kernel and root (`recovery-root`): pinned to the tested unit

```sh
P2000_STOCK_ZIP=/path/to/vendor-package.zip P2000_UNIT_ROOT_ZIP=/path/to/unit-root-package.zip \
  sh kernel-boot/k612/install/make-stick.sh --allow-rootfs recovery-root /Volumes/ROOTRECOVERY
```

This mode writes the original kernel and one specific root image: the one the
tested unit ran before OpenP2000, checked by its SHA-256. It also copies that
package's `msn_factory_configs/` folder to the stick; if the original UI then
asks whether to upgrade the factory configuration, the notes say to answer
yes. **Another owner does not have that package, and the tool refuses any
other.** This mode has never been run on a unit. It is listed here so that
you know what the tool can and cannot do for you today.

### C3. The vendor's own update, with your own package

For any unit other than the tested one, this is the route back that exists
today.

1. Format a stick as FAT32 (MBR, one partition).
2. Unpack your vendor package and copy **all** its files to the top directory
   of the stick, as the vendor's instructions say. Do not use `make-stick.sh`
   for this.
3. Follow [the flash procedure](#the-flash-procedure-common-to-every-stick).
   Remove the stick when the original system is up.

Know what this does. It is the vendor's procedure, not OpenP2000's:

- The vendor's `update` file lists `uboot`, `kernel`, `filesystem`, `userdata`
  and `bootanimation`. So this is the one route in this guide that **rewrites
  U-Boot and its environment**, with the vendor's own files. The unit resets
  once in the middle and continues by itself.
- It **erases user data**: all settings of the original system, and the SSH
  identity if one was provisioned there.
- It was run many times on the tested unit before OpenP2000 existed, to flash
  the original and modified original systems. It has not been run on a unit
  that had OpenP2000 installed.

A stick made by hand with only the vendor's `zImage`, the vendor's
`rootfs.img` and an `update` file containing `kernel` and `filesystem` would,
by the code reading, restore kernel and root without touching U-Boot or user
data. The tool does not make such a stick for a general vendor package and
this has never been run. Treat it as an idea for a developer, not as a
procedure.

## What recovery does not restore or touch

- **Settings and phone pairings of OpenP2000.** They live in the state
  partition (`p2000-state`, at the end of the flash). No stick mode writes
  it, and by the code reading the vendor's full update leaves it alone too.
- **User data of the original system** (mtd7). Sections A, B, C1 and C2 do
  not touch it. The vendor's full update (C3) erases it.
- **The boot logo** (mtd8), the first picture at power-on. Installing
  OpenP2000 does not change it. It changes only if you run the `logo` mode,
  which has never been run on a unit. The vendor package contains no logo
  file, so the only way back to the original logo is a copy of the logo
  partition that **you** made before flashing a logo:

  ```sh
  sh kernel-boot/k612/install/make-stick.sh logo-stock /Volumes/STICK /path/to/your-mtd8-dump.bin
  ```

  The tool checks the logo against the SHA-256 of the tested unit's logo and
  refuses another one. Remove the stick after one start: nothing renames a
  logo `update`.
- **The boot animation and reversing-track partitions** (mtd9, mtd10), the
  `arkdata` and `Unicode` partitions (mtd4, mtd11). OpenP2000 never writes
  them. The vendor package holds no images for them.
- **The MCU firmware.** The vehicle MCU is a separate processor with its own
  flash. OpenP2000 never writes it and no stick in this guide can. The notes
  establish only this about MCU updates: the original system has its own MCU
  update dialog, which takes the MCU file from a stick and sends it to the
  MCU over the serial link; and the unit's SD slot sits on the MCU board and
  is read by the MCU itself. This project has not validated any MCU recovery
  procedure. For MCU trouble, follow the vendor's instructions.

## What can make a unit unrecoverable by stick

**Damaged boot loaders.** If Nboot, Stepldr or U-Boot is damaged, the updater
never runs. The unit has no accessible serial console. Stepldr does not check
U-Boot's content before starting it, so a bad U-Boot is simply started.

What OpenP2000 writes and does not write (names as in the unit's partition
table; mtd12 to mtd14 exist only under the OpenP2000 kernel):

| Partition | mtd | Written by OpenP2000? |
| --- | --- | --- |
| `S-Loader` (Nboot, Stepldr) | 0 | **Never** |
| `U-boot` | 1 | **Never** |
| `U-boot_back` | 2 | **Never** |
| `U-boot-Env` | 3 | Not by OpenP2000. U-Boot's updater itself saves a few size values here after each update (see below). |
| `arkdata` | 4 | Never |
| `kernel` | 5 | Yes, by U-Boot's updater from the stick |
| `rootfs` | 6 | Yes, by U-Boot's updater from the stick (kernel-and-root modes) |
| `userdata` | 7 | Never (read only) |
| `bootlogo` | 8 | Only by the `logo` and `logo-stock` stick modes |
| `bootanimation`, `reversingtrack` | 9, 10 | Never |
| `Unicode` | 11 | Never |
| `p2000-state` | 12 | Yes, by the running system: settings and the phone pairing |
| `stock-bbt` | 13 | Never (read only) |
| `p2000-addon` (the last 20 MiB of the `rootfs` range) | 14 | Reserved for over-the-air updates. Its write path has never run on a unit. |

The running OpenP2000 kernel can write `p2000-state` and `p2000-addon` and
nothing else: its flash driver is read-only for every other partition.

**Power loss during an update.**

- *While the kernel or root is being written.* U-Boot loads the whole file
  into memory first; if the file cannot be read, nothing is erased. Then it
  erases the partition and writes. A power loss leaves a partial kernel or
  root. By the code reading, the same stick repairs it at the next cold
  start: the updater does not depend on what is in those partitions, and the
  `update` file is still on the stick. **This has not been tested.**
- *While U-Boot saves its environment.* After each update U-Boot erases and
  rewrites its small environment block (mtd3). There is only one copy. If
  power fails in that short moment, the environment is lost, U-Boot falls
  back to built-in defaults that cannot start Linux, and a kernel or root
  stick does not repair that. By the code reading the updater still runs, and
  the vendor's full package (C3) rewrites the environment. Not tested.
- *During the vendor's full update (C3), while U-Boot rewrites itself.* The
  vendor's updater writes its two U-Boot copies one after the other, so that
  one copy stays complete. What happens on a power loss there has not been
  tested, and OpenP2000 cannot help in that case.

**Files that are too large.** U-Boot does not check that a file fits its
partition. A too-large kernel would overwrite the start of the root; a
too-large root would run into user data. The stick tool refuses such files.
Do not put files on a stick by hand under the updater's names.

**Other words in `update`.** The words `nboot` and `uboot` make the updater
rewrite the boot loaders; `userdata` erases user data. The tool never writes
them and refuses a stick that has them. Never edit `update` by hand.

**Flash wear and bad blocks.** The tested unit's flash had no bad blocks. The
updater erases bad-block markers along with everything else in the partition
it writes. A unit with worn or failing flash may behave differently. Not
examined.

**Hardware faults.** A failed power supply, flash chip or USB port is outside
what a stick can repair.

**Last resorts, and what is known about them.**

- *SD card boot.* Stepldr first looks for a `UBOOT.BIN` on an SD card of the
  main processor. On this unit the only SD slot belongs to the MCU, so this
  route is closed as far as the project knows.
- *USB boot in Stepldr.* The code exists in Stepldr but is never called.
- *Boot ROM modes.* The chip maker's documents describe boot-mode pins on the
  chip (SD or USB update of an empty chip). Where those pins are on the P2000
  board, and whether they can be used without soldering, is unknown.
- *Serial console.* None is accessible on the unit.
- Anything beyond this means opening the unit. This project has no procedure
  for it.

## Evidence

All of this is from **one unit** in one car. Statuses as of 2026-12-09.

| Procedure | Status |
| --- | --- |
| U-Boot's updater runs on a cold start with a stick (boot-logo test file that leaves the logo unchanged) | **On the car: two of two cold starts flashed (2026-12-06).** Earlier, on 2026-12-02, cold starts and a restart by a held car button with the same stick did not flash; the cause is open. A restart from the running original system also flashed (once, 2026-12-02). |
| Kernel-only recovery (`recovery`): original kernel written over the original kernel, original root in place | **On the car: once (2026-12-06).** Upgrade screen seen, original system started, kernel partition byte-identical afterwards. |
| The same recovery with a kernel in the unit that really does not start | Not run. The code reading says the updater does not depend on the kernel. |
| OpenP2000 kernel-only install (`install`) | **On the car: several times** (first on 2026-12-06; at least three kernels are recorded). |
| OpenP2000 kernel-and-root install (`install-root`), as a first install | **On the car: recorded twice** (2026-12-06 and 2026-12-07); later builds have also booted on the car. |
| `install-root` used to repair a unit that does not start | Not run as a repair. It is the same flash as the install. |
| `update` renamed to `update.done` by OpenP2000 | **On the car** for the kernel-only and the kernel-and-root install (2026-12-06). |
| Full recovery of the original system (`recovery-root`) | **Offline only.** Tested on a disk image. Never run on a unit. |
| The vendor's full update (C3) | Run on the tested unit many times **before** OpenP2000. Not run after an OpenP2000 install. It resets user data. |
| Boot logo (`logo`, `logo-stock`) | **Offline only** with a real logo. Not flashed. |
| Power loss during any flash | **Not tested.** |
| A restart by holding the iDrive knob, followed by a stick flash | My experience in my car. One early test of a held-button restart (2026-12-02) did not flash. Not recorded as a repeated test in the notes. |
| The stick tool itself (`make-stick.sh`) | All modes tested on disk images (2026-12-06). The install sticks above were made with it. |
| Any other unit, car or vendor package | Not tested. |
