# Wired CarPlay on build r6 (2026-12-11)

Build r6 switched on LIVI's wired CarPlay (`LIVI_CP_WIRED=1`, kernel with
`CONFIG_TUN`). On the car, with an iPhone on the unit's USB port by a data
cable, the screen flickered between CarPlay and the OpenP2000 UI and CarPlay
finally ran over Wi-Fi only. Logs were read over SSH (read-only) about five
minutes after a cold start, with the phone plugged in from boot.

## What worked

- The r6 kernel was running and `/dev/net/tun` existed.
- `livi-helperd` saw the phone, switched it to CarPlay's USB configuration,
  brought up usbmux and the userspace NCM link (`cpusb0`, later `cpusb1`),
  opened the CarKit channel and passed MFi authentication over the cable.
- `CarPlayStartSession` over the cable advertised the `cpusb` link-local
  address (11 times), not the Wi-Fi one.

## What went wrong

1. **Both transports started at once.** The Bluetooth path started a wireless
   session at the same time (`bt: CarPlayStartSession sent`). Every CarPlay
   data connection came from the Wi-Fi interface (`%2`, `wlan0`); the phone
   never connected over the cable. The wired path then re-offered CarPlay
   about once a second (`start-wired: … offers CarPlay again`), and each offer
   flipped the screen between Projection and the UI: 83 screen switches in
   about 20 s. This is the flicker.
2. **The USB host controller could not keep the link.** On the first port's
   MUSB controller (`musb-hdrc.0`):
   - `int hwep alloc failed for 1x16` and `usbfs: usb_submit_urb returned -28`
     (twice): no free hardware endpoint for a 16-byte interrupt endpoint. The
     controller has 5 endpoints each way (`EPInfo 55`), and MUSB gives each
     interrupt endpoint its own.
   - `Could not flush host TX4 fifo: csr: 3003` (kernel warning, from a usbfs
     URB kill).
   - `ep2 RX three-strikes error` and four `ep4 RX three-strikes error`, then
     `USB disconnect` about 22 s after the phone was enumerated, and
     `usbmux failed: set config 6: No such device`.
   - The port did not enumerate the phone again afterwards: at the time of the
     capture bus 1 had no device while the cable was still in.
   The three-strikes errors are the same family as the USB stick faults in
   [musb-storage-hang.md](musb-storage-hang.md).
3. A lockdown session timed out once (`carkit failed: lockdown session timed
   out`) before succeeding on the second attempt. `/var/lib/lockdown` did not
   exist at the time of the capture.

After the USB link died, the wireless session settled and ran normally
(navigation data and commands kept flowing for minutes).

## Conclusion

Wired CarPlay is not usable on r6, and having it on makes wireless CarPlay
worse whenever a phone is plugged in. Two separate problems need fixing before
it can come back: the MUSB host driver's endpoint allocation and RX error
handling for a phone's usbmux + NCM endpoint set, and arbitration so that
only one transport starts a session (and a repeated offer does not switch
screens). Until then the next build should switch wired CarPlay off again
(`LIVI_CP_WIRED=0`); the TUN kernel option can stay, it costs nothing when
unused.

Follow-up (2026-12-12): a userspace fix (fork branch `openp2000/wired-fix`,
commit 162212ad: Bluetooth waits for the cable, at most 3 starts per session,
bulk-only NCM) was swapped into the running r6 over SSH, in RAM only. Wired
CarPlay still did not work. Main switched wired CarPlay and `CONFIG_TUN` off
again; the work continues on the branch `feature/wired-carplay`.
