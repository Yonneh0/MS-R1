# Evidence — raw captures kept as proof

Every entry below names a directory or file that exists in this tree; sizes, line counts and
sha256 values are measured, not estimated. Read a capture the way it was written — do not
reformat it.

## Directory inventory

- `pstore/` — board pstore/ramoops captures: **Dec-18 `linlon_dp` rmmod oops** (`Comm: modprobe`,
  `pc : __clk_put+0x12c/0x158` — read from the capture, not from a label: it is not a kbase oops,
  though `kbase` appears in its module list), Dec-19 Q3 crash-loop console, **Dec-20 micro-boot storm
  console** (568 lines; this is the kbase one — `kbase` ×20, `mali` ×18), Dec-18 20:24 second-event
  dmesg, framebuffer probe script + shot. Witnesses for the crash-class analyses in
  `docs/platform/mali-kbase.md` §2 and `docs/platform/dmesg-triage.md`, and for the flash ledger E1/E8.
  Several of these are UTF-16 on disk (`mojibake-scan.py` reports them as such): read them as written,
  do not reformat or "fix" the encoding.
- `bench/` — 6400 OC bench1 transcripts + BENCH2 finals (pre-`bq` era; cited by MEM-6400/FACTS).
- `boot-20261222/` — 2026-12-22 boot-diagnostic probes (`dmesg-full.txt`, `probe2.txt`,
  `probe3.txt`, `diag-full.txt`, `diag-live-1616Z.txt`, `neg-live-1616Z.txt`); source for the
  SCMI/PCIe triage in `docs/platform/dmesg-triage.md`.
- `firmware/` — SPI/PMCF flash map + Intel-ME blob scan results (`flash-map-20261222.txt`,
  `fw-intel-*`).
- `gpu/` — Mali `clpeak` runs (`clpeak-20261222.txt`, `clpeak-full-20261222T175945Z.txt`).
- `kernel/` — kernel build/apply logs (`build-6.18.1-sky1-on-r1-20261221.txt`,
  `routeD-bsp6.6.89-apply-20261221.txt`).
- `mali/` — the Mali kbase / tzgt / thermal-zone / clpeak capture set (param-off state, thermal
  zone map + attrs, task-4 run records, kbase probe/deadlock, vendor-switch boot paths). Cited by
  `docs/platform/mali-kbase.md` and `docs/platform/opencl-mali-on-the-r1.md`.
- `minisforum/` — vendor block diagram + GPIO datasheet (`MS-R1-P1WSB-Block.png`,
  `MS-R1-P1WSB-GPIO-Datasheet.md`, `block-dp-path-zoom.png`).
- `r1-acpi-boot-20261224/` — the proven `acpi=force` boot capture (measured below). Cited by
  `FACTS.md`, `docs/platform/dmesg-triage.md` and `docs/platform/recovery-runbook.md` (Rung 2).
- `touch/` — touchscreen coordinate captures (`dec22-4corner-centre.txt`).
- `usbdp/` — USB-DP forensics session (2026-12-18) small captures; the big journal dumps were
  deleted after their analysis was archived in the docs.
- `v100/` — V100 bring-up run logs (read `v100/README.md` first). **V100 work is CLOSED** — see
  the note below; this is not an iommu-on/off capture pair.
- `video-audit/` — video-stack probe scripts + outputs feeding `docs/platform/video-stack.md`.
- `video/` — display-path captures (`no-sink-and-gop-path-20261221.txt`).
- Top level: `acpi-tables-20261224.tgz`, `acr-e4-run-dmesg-20261220.txt`,
  `acr-image-readback-20261220.txt`, `display-check.png`, `display-reverted.png`,
  `display-solidroot.png`, `GRUB.CFG.espsnap-20261224` (a **superseded** 8-entry layout — entry 5 is
  ALT-ROOT and entry 6 is ACPI there; the flashed config's entry map is
  [`docs/platform/boot-chain.md`](../docs/platform/boot-chain.md) §5), `GRUB.CFG.espsnap-20261226`
  (the **currently flashed** config, `md5 edca698c99472bd863a72bc3c87825f4`, 6,053 B, taken from a
  read-only mount on 2026-12-26 — entries 0–5, `set default=0`, `module_blacklist=mali_kbase` on
  entry 4 only, no `grubenv`; this is the file to compare against when an entry number matters),
  `mmiosnap-*` / `mmiotrace*`
  (MMIO trace snapshots), `variantC-falcon-regs-20261225.txt`, `variantC-pmu-notes-20261225.txt`,
  `variantC-readback-20261225.txt`.

## `r1-acpi-boot-20261224/` — the proven `acpi=force` capture

| File | Bytes | Lines | sha256 |
|---|---|---|---|
| `dmesg.log` | 123,617 | 1,228 | `65D8C5CD0F9CD53257BF9C02E3EF217AD7268A1C14666021B2FC5BB152A826D7` |
| `lspci.log` | 38,781 | 699 | `7E1951A54EFFF7E3B4EDDC773DF7FD26B349D0D5A3901272BA4E5C468B2A8788` |
| `lsusb.log` | 59,657 | 1,746 | `632657C25797DA3E327225B0B6818103F8CE331B6F0589C84636B208BC4545DC` |

Lines are LF counts, which equal `wc -l` here because all three files end in LF and contain no CR
bytes (measured: LF 1,228 / 699 / 1,746, CR 0 in all three) — quote that basis rather than re-counting,
since a tool that reads CR or CRLF as a line break reports different numbers for the same bytes.

## Note on `v100/`

`evidence/v100/` holds V100 **bring-up run logs** (full table in `v100/README.md`): three x86
reference-host `golden-*` logs, `r1-halt-gatecodes.txt`, and `r1-up68-default.txt` (250,522 B —
the full MS-R1 boot dmesg). It is **not** an iommu-on/iommu-off capture pair, and V100 work is
**closed** — do not re-open it or schedule a V100 test against it.
