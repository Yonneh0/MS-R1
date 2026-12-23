# B-group answers from the board (measured 2026-12-23, boot 0, DT-only)

Board state this boot: `ls /sys/firmware/acpi/tables` = 0 (DT-only, as assumed), no gadget unit,
`/sys/class/udc` empty.

## B1 — gadget stack presence: the UDC is Cadence, not DWC3

`ls /sys/bus/platform/drivers/ | grep -iE 'cdns|usb|dwc'` includes **`cdnsp-sky1`** and
**`cdns-usbssp`** — the peripheral-capable Cadence driver is present and bound as a platform
driver. The shipped config has `CONFIG_USB_CDNS3_GADGET=y` and `CONFIG_USB_CDNSP_GADGET=y`.

**Therefore `# CONFIG_USB_DWC3_GADGET is not set` is irrelevant on this platform** (dwc3/dwc2 are
also present as drivers but are not what the Sky1 sockets use). An earlier lead note calling that
the root cause was wrong: it read a config line from an unrelated controller family.

Gadget function presence, as measured: `CONFIG_USB_LIBCOMPOSITE=y`, `CONFIG_USB_CONFIGFS=y`,
`CONFIG_USB_F_MASS_STORAGE=y` (matches your C5), and
**`# CONFIG_USB_CONFIGFS_F_HID is not set`** → HID really does need the out-of-tree `f_hid`
(Route 1), there is no configfs HID to use.

## B2 — the host/device lever already exists in Linux; no DT work is needed for it

```
usb_role class: 9010000.usb-controller-role-switch  9080000.usb-controller-role-switch
                90f0000.usb-controller-role-switch  9160000.usb-controller-role-switch
port0: data=host power=sink      (port0-partner present: something is attached)
port1: data=host power=source
```

Four controllers expose `usb-role-switch` **and** the class is populated, which means
`allow_userspace_control` survives in the cdnsp fork → **C2 answered: yes, role is flippable from
userspace** via `/sys/class/usb_role/<ctrl>-role-switch/role`. This also means the "write the DT
entry for host/device switching" task is already satisfied by the vendor tree for these four
controllers — nothing to author there.

## B3 — controller nodes, `dr_mode`, and the OTG candidate

`dtc -I fs` of the live fdt: 5745 lines.

| node | compatible | dr_mode | usb-role-switch |
|---|---|---|---|
| `usb-controller@9080000` (:206) | `cdns,usbssp` | **`otg`** | **yes** (:209) |
| `usb-controller@91e0000` (:723) | `cdns,usbssp` | `host` | not listed |
| `usb-controller@9260000` (:756) | (truncated here; see live.dts) | | |

`usb-phy@9090000` (:615) pairs with the 9080000 controller. No `usb3503`/retimer/mux nodes matched
in the fdt (`usb3503` exists only as a *driver* directory), which supports your C6 direction, but
the i2c listing was cut before it could be recorded — re-run `ls /sys/bus/i2c/devices/` before
stating C6 as closed.

**Why the UDC is empty is now a role question, not a config question:** both Type-C ports report
`data=host`, so the peripheral side of the OTG controller is not registered. The candidate for
device personality is **`9080000` (dr_mode=otg, role-switch present)**.

## Consequence for the plan (and the one test to run next)

1. `echo device > /sys/class/usb_role/9080000.usb-controller-role-switch/role` and re-check
   `ls /sys/class/udc/`. Expected: a UDC appears → configfs gadget becomes possible, and Port A
   (MSC, since `f_mass_storage` is present) can be built and bound without any kernel change.
   Flip back to `host` afterwards.
   **Risk before running it:** `port0` has a partner attached. If that partner chain carries the
   touchscreen (`27c0:0859` behind the Terminus `1a40:0801` hub), flipping its controller drops
   input until flipped back. SSH is unaffected. Map `/sys/bus/usb/devices/` to the controller
   first.
2. HID stays Route 1 (out-of-tree `f_hid`); confirm with the `drivers/usb/gadget/functions.c` +
   `configfs.c` + `composite.h` + `f_hid.c` mirror you asked for.
3. C3 stands as recommended: keep Type-C in host mode, demo device personality on the OTG
   controller; Type-C device mode waits on PD work. Note `port0` is already `power=sink`, so the
   power-role premise needs re-reading per port before any claim about source-source collision.

## RESULT (2026-12-23, measured): device mode + configfs MSC work today, no kernel change

```
before:  role=none   udc=[]
echo device > /sys/class/usb_role/9080000.usb-controller-role-switch/role
after:   role=device udc=[9080000.usb-controller]
  cdnsp-sky1 9070310.usb: sky1_usb_clk_enable_all
  cdns-usbssp 9080000.usb-controller: Rev: 00000205/0000202a, eps: 000f000f
  cdns-usbssp 9080000.usb-controller: usb role switch work queue end
```

A configfs gadget (`idVendor 0x1d6b`, one `mass_storage` LUN backed by a 64 MiB file) then bound:
`UDC=9080000.usb-controller`, and the kernel logged `Mass Storage Function, version: 2009-09-11` /
`LUN: removable file: (no medium)`. Torn down and unbound afterwards; `state` and `current_speed`
read empty because nothing was attached at the other end of the socket.

So the gating claim in the staged plan is now measured, not assumed: **the only real software gap
for a device personality is HID** (`# CONFIG_USB_CONFIGFS_F_HID is not set` → out-of-tree `f_hid`).
MSC needs nothing. What remains for a live attach is physical/electrical (which socket, VBUS
direction), not driver or DT work.

One operational detail: the role file's shipped value is **`none`**, not `host`. Writing `host`
works, but it pins the role rather than returning to the factory state - restore with
`echo none > <...>/role`. Recorded because the difference is invisible unless someone looks for it.
Touchscreen enumeration (`27c0:0859` / Terminus `1a40:0801`) was unaffected throughout: it is not
on this controller.
