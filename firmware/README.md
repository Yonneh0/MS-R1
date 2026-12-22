# `firmware/` — what belongs here

Firmware domain for R1. **Read [`FLASH-HISTORY.md`](FLASH-HISTORY.md) before touching firmware** —
reflashing is not routine and R1 has needed manual recovery more than once.

| File | What it is |
|---|---|
| [`FLASH-HISTORY.md`](FLASH-HISTORY.md) | ★ The flash event ledger (E0–E18), the verified surgical `-s <pkg> 7` procedure, the `-mem` flow, failure taxonomy, poisoned-claims register, standing rules. |
| [`FLASH-SPEC.md`](FLASH-SPEC.md) | Container + CDCB format RE (0x55AA55AA container, typed entries, checksums). |
| [`MEM-6400.md`](MEM-6400.md) | The 6400 MT/s memory OC record. |
| [`APPLY-ONE-SHOT-UEFI-SHELL.md`](APPLY-ONE-SHOT-UEFI-SHELL.md) | How to arm + run + verify a one-shot UEFI-shell flash/memconfig. |
| `post-oc/` | Dated post-OC evidence (dmidecode 6400, clk_summary, BENCH1). |
| `tools/` | `memconfig-cdcb.ps1`, `open-flashupdate/` (open FU source + rebuilt EFI variants). |
| vendor binaries | gitignored; sha anchors documented in `../.gitignore`. |

Recovery kit (SPI dump, ESP images) is gitignored and anchored in `.gitignore` — never commit them.
