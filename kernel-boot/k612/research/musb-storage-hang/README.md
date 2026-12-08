# Regenerating the MUSB diffs

`../musb-storage-hang.md` quotes two diffs. They are not kept in this
repository (the first is mostly the vendor's kernel code); both can be made
again from public trees:

1. `limcet-4.19-vs-4.19.192.diff` (1,217 lines): every vendor change to the
   MUSB core. Take the public GPL Limcet 4.19 kernel tree for the ARK1668
   (commit `fee2b89e`, its `linux/Makefile` says 4.19.192) and pristine
   kernel.org 4.19.192, then

   ```sh
   diff -u -r -N linux-4.19.192/drivers/usb/musb limcet/linux/drivers/usb/musb \
     > limcet-4.19-vs-4.19.192.diff
   ```

   Files that differ: `Kconfig`, `Makefile`, `musb_core.[ch]`,
   `musb_host.[ch]`, `musbhsdma.c`, `musb_regs.h`, `musb_gadget.c` (the
   vendor glue file itself is new and not part of the comparison).

2. `4.19.192-vs-6.12.118-host-dma.diff` (432 lines): mainline only, between
   kernel.org 4.19.192 and 6.12.118:

   ```sh
   for f in musb_host.c musbhsdma.c; do
     diff -u linux-4.19.192/drivers/usb/musb/$f linux-6.12.118/drivers/usb/musb/$f
   done > 4.19.192-vs-6.12.118-host-dma.diff
   ```
