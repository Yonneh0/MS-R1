# `evidence/v100/` — V100 bring-up run logs

Driver bring-up run logs used as evidence by
[`docs/v100/arm64-nvidia-bringup.md`](../docs/v100/arm64-nvidia-bringup.md). They were promoted from
untracked scratch on **2026-12-25** so that the claims citing them are checkable from a clone; before
that promotion five claims in that document carried an `[UNVERIFIED]` marker whose only backing was a
file that existed on one workstation.

**Read a file the way it was written.** These are kernel log excerpts of `nvidia_rs` "bringup note"
events (a `note <id> <value>` protocol defined in the rb2 driver), each line prefixed by the kernel
timestamp. They are UTF-8 with LF endings. Line numbers are load-bearing: the documents cite them
(e.g. "R1: halt at `L979`", "`golden-clamped`: PMU completes at `L962`"), so **these files must stay
byte-identical to the capture**. Nothing here carries a provenance header for exactly that reason —
provenance lives in this README.

| File | Bytes | Lines | Whose run | What it settles | sha256 |
|---|---|---|---|---|---|
| `golden-open-x86.txt` | 69 297 | 1155 | reference host, **first** driver open | the reference host's first open *did* run cold devinit: carries the five-line `4449` block (`44490001 = 1, 2`, `44490002 = 2`, `44490003 = 0x20a`) that later successful runs lack | `394e08988116e4eb04c4fa1942f57c3d0f5a57518a3adb93826667ddd41e67ad` |
| `golden-clamped.txt` | 62 341 | 1014 | reference host **with `vram_limit_mb=4096`** | the absolute-placement hypothesis: emits `504d0018 = 000ff77d`, identical to R1, with `15`/`16`/`17` identical, and its PMU still boots (`41430001 = 0x00080000` STAGE_COMPLETED, no `0x17b3a` anywhere) | `83461470976dc8c05b70e0ff9d15ab40055710a12ca66cca7c86e65682e9024c` |
| `golden-fprime.txt` | 62 297 | 1013 | reference host, run F′ | third successful run without the `4449` block — the "already posted by the first run" half of the devinit conclusion | `51715ce43adee35be49d67b5a6c8bbec485b611efe80a800723a6464aebf8998` |
| `r1-halt-gatecodes.txt` | 90 913 | 1099 | **MS-R1**, boot 2026-12-25 (wall-clock stamp `2026:12:25 16:01:18`) | the halt dump and gate codes: `504d0063 = 0x200`, `64 = 0x11`, `66 = 0x17b3a`; halt at `L979`, unload at `L1047` | `63bd97acc61f06b2b504fec79e53d9e9691f229ce1fccf6e84f1bff11b185c59` |
| `r1-up68-default.txt` | 250 522 | 2645 | **MS-R1**, full boot dmesg, 2026-12-25 (`2026:12:25 18:44:31`) | the ICD halt register dump quoted in the bring-up doc (`80 00001854`, `81 00000528`, `82 0001d41d`, `83 001d1140`, `96 00ff6c81`, `98 00000050`); secondary: `macb` random MAC, RTL8127 MACs, WiFi association behaviour | `a2829afd3e2f384ef9a7350245d26c6780f244c9f3ce033cd8ab9dff35725b7b` — **masked**, see below |

## Two hosts, and why that limits comparison

The `golden-*` files come from the **x86 KVM reference guest** — the device appears there as
`nvidia_rs 0000:00:03.0`, a virtio/assigned-function address — while the R1 files show the physical
`0000:c1:00.0`. Register *values* compare fine; **DMA/bus addresses do not** (guest IOVA vs physical),
which is the caveat the bring-up document states where it compares `504d0013`/`504d0014`. Do not treat
a bus-address difference between a `golden-*` and an `r1-*` file as a finding.

## Sanitization applied (the only deviation from byte-identity)

`r1-up68-default.txt` contained network identifiers. Five unique MAC addresses (13 occurrences) were
replaced in place, same length, so **line numbers and columns are unchanged** and citations into the
file remain exact:

| Original | Replaced with | What it is |
|---|---|---|
| `38:05:25:34:15:0f` | `02:00:00:00:00:01` | this board's NIC `enP3p1s0` (burned-in) |
| `38:05:25:34:15:10` | `02:00:00:00:00:02` | this board's NIC `enP4p49s0` (burned-in) |
| `58:9b:4a:9b:1e:d8` | `02:00:00:00:00:03` | a third-party access point BSSID (association timed out) |
| `58:9b:4a:9b:1e:d7` | `02:00:00:00:00:04` | the same access point's second BSSID |
| `9e:40:38:f4:32:a4` | `02:00:00:00:00:05` | `macb eth0`'s **random** MAC for that boot (`invalid hw address, using random`) |

Every replacement uses the `02:` prefix (locally administered), so no placeholder implies a real
manufacturer OUI. No IPv4 address, credential, key, hostname, or user path was present: the two
candidates that a naive scan flags are a MegaRAID firmware version string (`megasas:
07.725.01.00-rc1`) and a WiFi driver version (`RTW: rtl8852be v1.15.10.0.5-…`), and the two
password-looking lines are `systemd-ask-password-{console,wall}.path` unit names.

The unsanitized originals stay in untracked scratch on the workstation. That is deliberate but it is
**not** a citation — repo rule 6 says nothing under `temp/` is evidence — so quote only the masked
copy in `evidence/`.

## For future promotions

Copy the file unchanged, add no header, record size/line-count/sha256 plus a one-line "what it settles"
here, mask identifiers in place at equal length with the mapping written down, and re-check every
`file:NNNN` citation in the documents that point at it. If a needed masking would change line lengths,
say so here and cite by timestamp instead of by line.
