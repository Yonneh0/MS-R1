# pci-sky1: normal link bring-up must not be KERN_ERR

**Status: UNBUILT patch, verified by pre-image only.** Not compiled, not applied, not run.
Target: the running `6.6.10-cix-build-generic` vendor driver
`drivers/pci/controller/cadence/pci-sky1.c`. The 6.18 counterpart is a separate job (§4).

## 1. What it removes, and why each line is not an error

[`dmesg-triage.md`](../../../docs/platform/dmesg-triage.md) **B4** carries the full mechanism with
citations. In one paragraph: the vendor driver programs seven LTSSM transitions as "report these"
(`:247-290`), that set includes `DISABLE_LINK_6 -> DETECT_QUIET_ENTRY`, and the driver itself
triggers that edge when it enables the link at probe. The local-error IRQ handler then prints every
set bit of `I_LOCAL_ERR_STS_REG0` with `dev_err` (`:526-527`), bit 31 is `LOCAL_ERR_LTSSTTRAN`
(`:96`), and its handler prints one further `dev_err` per set bit of
`LTSSM_TRANS_DEBUG_CTRL_STATUS` (`:509-510`). A successful link bring-up is therefore logged as an
error, once per port, every boot.

## 2. What the patch does — levels only

| site | line | before | after | why |
|---|---|---|---|---|
| `sky1_pcie_clear_indication_bit()` | :486, :490 | `dev_info` | `dev_dbg` | register dumps either side of clearing bit 0; debug chatter on a normal path |
| `sky1_pcie_ltssttran_clear()` | :501 | `dev_info` | `dev_dbg` | the same kind of readback dump |
| `sky1_pcie_ltssttran_clear()` | :509 | `dev_err` | `dev_info_ratelimited` | `ltssttran changed: X` is a link-state notification, not a fault |
| `sky1_pcie_local_irq_handler()` | :523, :537 | `dev_info` | `dev_dbg` | `"line = %d sta = 0x%08x"` printing `__LINE__` — a debug leftover |
| `sky1_pcie_local_irq_handler()` | :526 | `dev_err` | `dev_err` for every bit **except** `LOCAL_ERR_LTSSTTRAN`, which becomes `dev_info_ratelimited` | the point of the patch: demote the normal edge, keep every genuine local error shouting |

No message text changes anywhere, so the strings cited in `dmesg-triage.md`, in `docs/v100` and in
any monitoring grep keep matching. **No interrupt is masked and no indication bit is changed**, so a
port that flaps after boot still logs — which is exactly the capability a blanket `dev_dbg` of the
whole loop would have cost (B4, "What a demotion would cost").

## 3. Verification performed, and its limit

The base is the tracked reference copy `ops/aer-port/refs/6.6-pci-sky1.c` (2759 lines). Its line
numbers match the behaviour recorded in B4, which is what identifies it as the right driver — but it
is a *reference copy*, not the tree that produced the running kernel.

* checked: every pre-image line exists at the stated place, and applying the hunks reproduces the
  intended post-image exactly (script round-trip; 5 hunks, +21/−11 lines).
* **not** checked: that the board's `/usr/src/linux-cix-6.6` copy is byte-identical to this
  reference; that the result compiles; that the noise actually disappears.

```sh
NEEDS-R1: # apply + compile-check
  cd /root/src/linux-cix-6.6 && patch -p1 --dry-run < 0001-pci-sky1-*.patch   # then drop --dry-run
  make drivers/pci/controller/cadence/pci-sky1.o 2>&1 | tail -20
NEEDS-R1: # after booting with it: the class is gone and nothing else was lost
  journalctl -b -p err | grep -c ltssttran     # expect 0
  journalctl -b -p err | wc -l                 # expect the B4 pair per port absent
  dmesg | grep 'local err'                     # only NON-LTSSTTRAN bits, if any - those must still be err
  dmesg | grep -c 'AXI_SLAVE_CTRL'             # expect 0 at default loglevel
```

## 4. The 6.18 side is a separate patch

On 6.18 the same code arrives through CIX's own series
(`patches-6.18/0031-add-cix-vendor-pci-driver.patch`, whose `pci-sky1-cix.c` carries byte-identical
printing code — see B4, "Where the patch must land"). That series is not in this repo; it lives with
the 6.18 build inputs on the board, so the counterpart edit has to be regenerated there and cannot
be authored or verified offline.

## 5. Deliberately not done

* Not deleting the DT `interrupts` on the PCIe controllers and not clearing any indication bit: that
  trades a log line for lost signal.
* Not a blanket `dev_dbg` of the err0/err1 loops: it would silence real AER-adjacent local errors
  (`LOCAL_ERR_PHYER`, `LOCAL_ERR_MLTLRX`, …) along with the noise.
* Not fixing the vendor typo "happend" while touching these lines. Grep compatibility with our own
  captures and the B4 citations outweighs the cosmetic fix; if it is ever corrected, the strings in
  `docs/platform/dmesg-triage.md` and in `evidence/` must be repointed in the same commit.
