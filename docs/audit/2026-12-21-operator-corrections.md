# Operator corrections — 2026-12-21

Authoritative statements from the operator that contradict this repo's current Mali record.
Recorded rather than silently applied: I cannot re-verify any of it from here, and I have no board
access. Each entry says what the repo claims today, what the operator says, and what would settle it.

---

## C1 — "Mali works fine without your custom firmware"

**Repo claims today**
- `docs/platform/mali-kbase.md:179`, `:307` and `FACTS.md:260`, `:370`: the kbase in use is the
  **factory** `mali_kbase.ko`, md5 `55d5669e3bfc29dc0d378c42ed8bd7e4`, "recovered from the vendor"
  package, with `docs/platform/mali-kbase.md:6` citing `/lib/firmware/mali_csffw.bin` at firmware
  git_sha `17edf0fe…`.
- A custom bring-up stack is tracked under `bench/`: `mali-mod.sh`, `mali-recover.sh`,
  `mali-enable.sh` + `msr1-mali-enable.service`, `msr1-mali-rearm.{service,timer}`, and a
  hand-written out-of-tree module `bench/mali-tzgt-shim/` (`tzgt_shim.c`, `tzgt_probe.c`).
- Evidence files describe console oopses during that work:
  `evidence/mali/task4-run2-console-oops-2026-12-20.txt`, `task4-run3-*`.

**Operator statement:** Mali works fine on stock. The custom firmware/module path was not needed.

**Consequence, and this is the part that matters more than the provenance:** every Mali conclusion
in this tree was produced *while carrying that custom stack*. Until it is re-run on stock, these are
unconfirmed rather than measured:
- `evidence/mali/clpeak-mali-bw-2026-1221.txt` (iGPU float4 ~52.2 GB/s) — the bandwidth number
  could be a property of the shim/enable path, not of the platform.
- `reports/mali-clinfo-param-off.txt`, `evidence/mali/param-off-state-2026-12-20.txt`.
- the thermal-monitor results attributed to `bench/mali-thermal-gate.sh` and the
  `/run/msr1-fan-demand` demand path (objective 4) — a TZGT shim is by definition custom code in
  the thermal loop.

**Open contradiction inside the repo, unresolved:** `docs/platform/opencl-mali-on-the-r1.md:81`
records Mali as **not loaded, blacklisted as a mitigation** for an unfixed defect. So the tree
simultaneously says blacklisted-and-not-loaded, and up/boot-proven-with-custom-help. Neither has
been reconciled, and the operator's statement points at a third reading: stock, working, no shim.

**What settles it — a stock-only check, ~2 minutes on the box, no writes:**

```
modinfo mali_kbase | sed -n 's/^filename: //p'      # path: in-tree /updates or /extra, not /root/mali-mod
md5sum "$(modinfo -n mali_kbase)"                   # vs the factory md5 above
ls /sys/firmware/devicetree/base/firmware/mali*/ 2>/dev/null || true   # or: ACPI, on this board
strings "$(modinfo -n mali_kbase)" | grep -c tzgt   # 0 => stock module, shim not involved
ls -l /run/msr1-fan-demand; systemctl is-active msr1-mali-enable msr1-mali-rearm
cat /sys/class/devfreq/*/governor 2>/dev/null       # GPU DVFS alive without my units
```

If `md5sum` matches the factory value and `grep -c tzgt` is 0, then the shim was never in the path
and the numbers above stand as platform measurements. If it is non-zero, the enable units and the
shim must be disabled and the iGPU bandwidth/clinfo/thermal figures re-taken on stock before any of
them are cited.

**Disposition:** I am not deleting the custom-stack records — they are the record of what was done,
and deleting evidence is how a repo ends up unable to explain itself. They are reclassified here as
**intervention, not requirement**, and every figure produced under it is marked unconfirmed until
the stock check above is run.

---

## Not retracted, for contrast

The V100 record is unaffected by this correction and stands as written: the card enumerates,
BAR1 is 32 GiB at `0x18_0000_0000` on x4, ACR fails deterministically at stage 8 (`~0x65`, ~4.3 s),
**no CUDA kernel has ever executed, no NVML, zero benchmarks** — see
`docs/audit/2026-12-21-agent-v100-strata.md`. The strata patch series is verified independently of
all hardware: `patches/strata/series/0001..0009` applied to base `8c0c0a61a` reproduce fork tip
`ea4b00caf` with an empty tree diff, and the carried test passes 154/154
(`docs/llama-cpp/strata-portability.md` §5.7).

---

## C2 — "firmware" means the UEFI image that changes the Mali thermal zones, not `mali_kbase.ko`

I answered the first version of this by talking about the `.ko`. That was the wrong referent: the
`.ko` is a driver. The thing in question is a **UEFI firmware image**, and this repo does record
flashing firmware at the UEFI level — `evidence/firmware/flash-event-2026-12-19.md`:

- a factory rollback was **executed**: `FU.efi -f backup.bin`, with `r1-spi-backup.bin` (md5
  `8f5ac387…`) as the restore source;
- that restore "rewrites NVRAM/UEFI settings to defaults" and wiped a boot entry;
- the board was later brought back to **Q3** (`firmware/ms-r1_2026Q3.bin`), and the 2026-12-20 V100
  work happened on a "console session, Q3 restored".
- `bench/mali-audit.sh:2` already names the crash precondition as "**tzgt-binding firmware**".

So the thermal-zone question is not "did we touch firmware" — we did, in both directions. It is:
**does the `tzgt` zone come from the vendor Q3 image, or from the factory image the machine shipped
with?** That single fact decides two very different things:
- vendor Q3 only → `docs/platform/upstream-cix-mali.md` defect #1 is a defect in vendor code we
  flashed onto the board; the report stands, though its framing should say the shipping (factory)
  image is unaffected.
- factory too → the `tzgt` name gap predates any flashing of ours, and the vendor report is fine but
  our "we broke it / we fixed it with a shim" narrative is wrong in both directions.

**What I tested offline, and why it did not settle it.** Byte-searched both 8 MiB images:

| image | md5 | `tzgt`/`TZGT`/`Tzgt` | `acpitz` | `MGp1` |
|---|---|---|---|---|
| `r1-spi-backup.bin` (factory) | `8f5ac3871a99bf7a92f637f76f64d8e5` | 0 | 0 | 2 |
| `ms-r1_2026Q3.bin` | `a8706fdc373d6e48b623eaa6732a1ff3` | 0 | 0 | 2 |

They are genuinely different images — 2,296,336 differing bytes over 621 4 KiB blocks, first
divergence at `0x100000` (the flash header region) — so the test had material to work with. And a
platform string (`MGp1`) is plaintext in both, so plaintext survives in these images. But the ACPI
tables themselves are not plaintext in either, so **absence of `TZGT` here is not evidence about
where `TZGT` comes from**. Inconclusive.

**The test that does settle it, still offline:** parse the UEFI firmware volumes out of both images
(`_FVH_` at offset 0x10 in each FV), locate the ACPI table storage, and LZMA-decompress the
candidates (Python has `lzma` built in), then search the decompressed output for `DSDT` and for the
`TZGT` name segment in both images. Equal presence ⇒ vendor's, present in Q3 only ⇒ introduced by
the image we chose to flash. Until that runs, `upstream-cix-mali.md` defect #1 is **provenance
unconfirmed** and must not be re-sent or quoted as established.

**Second-order consequence for objective 4 (thermal triggering).** Everything in the thermal chain —
`evidence/mali/thermal-zone-map-20261220.txt` (`thermal_zone4 = \_SB_.TZGT`, typed `acpitz`), the
98/85 °C trip values mirrored in `tzgt_shim.c:108-111`, and the fan-demand path built on top — was
captured while the board was running an image **we** selected. Those numbers describe a firmware
state, not a platform constant. If the image changes, they are stale by construction, which is the
same failure mode as C1 in a different layer.

### VERDICT (2026-12-21, resolved offline) — the `tzgt` gap came in on Q3. We brought it.

`tools/uefi-acpi-scan.py` decompresses the LZMA firmware volume in each image and searches it like
for like. Both yield the same table set (`DSDT`, `SSDT`, `APIC`, `MCFG`, `FACP`), so this is not a
coverage artifact:

| image | `TZGT` occurrences | what they are |
|---|---|---|
| `r1-spi-backup.bin` (factory, md5 `8f5ac387…`) | **0** | — |
| `ms-r1_2026Q3.bin` (md5 `a8706fdc…`) | **4** | `TZGT` zone object with `_PSV`/`_CRT`; GPU `_DSD` property `"tzgt"` → `\TZGT`; property `"thermal-zone" = "tzgt"` |

Decoded AML context from Q3, verbatim: `…\rgpu-microvolt\0…\rtzgt\0TZGT…\rpower-supply\0GPUP…` and
`…\rthermal-zone\0\rtzgt\0\08CLKT…\rgpu_clk_core\0…`.

Therefore:
1. **The operator was right, twice.** Mali works fine without our custom stack, and the reason is
   now visible in the firmware: the shipping image never had the name gap, so there was nothing to
   shim. Objective 4 ("wire up the broken Mali thermal triggering") describes a defect **that exists
   only because we flashed Q3**, not a platform property.
2. `upstream-cix-mali.md` defect 1 remains a defect in vendor `2026Q3` code — the AML is theirs —
   but the report now carries a provenance banner so it cannot read as "this board ships broken".
   Defects 2–5 are unaffected by this finding.
3. **The fix for what I installed is already in the tree**: restore `r1-spi-backup.bin` via
   `FU.efi -f backup.bin`, the procedure recorded as previously executed successfully in
   `evidence/firmware/flash-event-2026-12-19.md`. That is a firmware write on a bricking path and
   needs the box plus the operator present — neither of which I have — so it stays a runbook, not an
   action taken. After it, the tzgt shim and the enable/rearm units come off, and the thermal-zone
   map, the 98/85 trips, and the iGPU figures in C1 are re-taken on stock firmware.

---

## C3 — the same flash also replaced the display description (objective 1 is firmware-specific too)

Same tool, same comparison, counting the identifiers the display stack looks up inside the
decompressed ACPI blob of each image:

| identifier | factory `8f5ac387…` | Q3 `a8706fdc…` |
|---|---|---|
| `CIXH` (device namespace refs) | 166 | 173 |
| `CIXH5000` (Mali GPU `_HID`) | 1 | 1 |
| `CIXH502F` (DP-TX controller) | **5** | **5** |
| `linlon` | **0** | **5** |
| `dptx` / `DPTX` | **0 / 0** | **2 / 2** |
| `display` | **0** | **2** |
| `backlight` | 1 | 1 |
| `tzgt` / `TZGT` | 0 | 2 / 2 |

The DP-TX controller device is described in **both** images. What is Q3-only is the whole
`linlon` + `dptx` + `display` property set that the `linlon_dp` driver binds against — which is the
surface every conclusion in `docs/platform/video-stack.md` and `docs/platform/mali-display-path.md`
was measured on.

**What follows from that, and what does not.**
- *Follows:* the `linlon_dp` code path, `enable_fb`, the five `init hpd high is 0` readings, and the
  PD→HPD chain that §10 records as falsified are all observations of **Q3's** display description.
  They are not platform constants and cannot be cited as such. If restoring the factory image is
  chosen, the video investigation restarts from a different — and unmeasured — starting point, so the
  "known-good cable, re-read `init hpd high`" plan must be executed **against whichever firmware the
  board is left on**, or it produces an unattributable number.
- *Does not follow:* that video worked on factory firmware. The factory image has no `linlon`
  properties at all, which is equally consistent with (a) a display path that was never driven by a
  vendor DRM driver and came up via EFI GOP/`efifb` — the `efifb`/BAR1 thread in
  `docs/audit/2026-12-21-tree-audit.md` and commit `ce3428d` — or (b) a description under different
  names that this counter does not look for. Settling it needs the same AML read at the DSDT device
  level, or one boot on the restored image.
- *Standing assumption, named:* `r1-spi-backup.bin` is treated as the shipping firmware because
  `evidence/firmware/flash-event-2026-12-19.md` records restoring from it and reporting
  "factory firmware restored, BIOS 1.0". The backup's md5 matches that record, but the record does
  not prove the backup was taken before *any* modification ever.

**Net effect on the priority list.** Objectives 1 and 4 were both being pursued as platform defects.
For objective 4 the premise is now falsified outright (the gap does not exist in the factory image).
For objective 1 the premise is now **unattributed**: we do not know whether the display problem
survives a firmware restore, because nobody has measured video on the factory description. That
ordering matters more than any further analysis of the Q3 tables — a restore would answer objective 1
and objective 4 in one act, and would also remove the intervention the operator objected to.

### C3-addendum — the delta at table level (2026-12-21, offline)

Re-run with the decompression cap raised from 8 MiB to 128 MiB. Nothing hit the new cap, and every
artifact cited above sits below the old 8 MiB boundary (the furthest is Q3's `TZGT` at `0x564ac3`), so
the earlier counts were **not** truncation artifacts — verified rather than assumed.

ACPI inventory, taken from each table's own declared length:

| table | factory `8f5ac387…` | Q3 `a8706fdc…` | delta |
|---|---|---|---|
| `DSDT` | 65,836 B | **71,269 B** | **+5,433 B** |
| `SSDT` (a) | 3,328 B | 3,328 B | identical |
| `SSDT` (b) | 8,034 B | 8,034 B | identical |
| `SSDT` (c) | — | **3,229 B** | **Q3 adds an entire SSDT** |

Device level, from a readable window around each `CIXH502F` (AML triage, not a disassembly): the five
DP controllers `DP00…DP04` are described in **both** images on the same skeleton — `_HID CIXH502F`,
`_UID`, `_STA`, a `_DSD`, `port@0`/`endpoint@0` chained by `remote-endpoint` to `&DPU<n>.pipeline@1`,
a `CLKT` list (`vid_clk0.DPxx`, `vid_clk1.DPxx`, `apb_clk.DPxx`) and an `RSTL` list
(`DPxx.dp_reset`; `DP02` additionally `phy_reset` and `dp_rcsu_reset`), with `DLKL`/`EDP0` on the
factory `DP02` block. What differs is what the `_DSD` carries: Q3 adds the `linlon`/`dptx`/`display`
properties, plus a GPU-side package holding `tzgt` → `\TZGT` next to `gpu-microvolt` and
`power-supply` → `GPUP`.

So the display **hardware** description is not new in Q3 — the vendor **driver binding surface** is.
That sharpens the objective-1 statement instead of settling it: the same five DP controllers exist on
factory firmware with a `_DSD` naming none of the properties `linlon_dp` reads, which is why the
restore answer is "re-measure", not "expect video". What the factory `_DSD` does ask for
(`simple-framebuffer`, an EFI-GOP handoff, nothing) needs `iASL -d` on the extracted DSDT — answerable
from the images already in `firmware/`, and the next offline step.
