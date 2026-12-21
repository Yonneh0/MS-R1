# CORRECTIONS 2026-12-19 — retracted claims register

Every claim below was asserted earlier in-session (or in older docs) and is RETRACTED against
probes/docs. Rule applied going forward: `C:\Projects\docs\hardware\R1.md` + `C:\Projects\docs\local.md` are static truth (absolute paths — both live outside this repo, per the docs/03:4 + docs/06:3 convention);
raw artifacts are live truth; session memory is neither. Auditors: verify fixes landed.

| # | Retracted claim | Truth (evidence) |
|---|---|---|
| H1 | "R1 boots direct UEFI, **no GRUB**; cmdline edits need efibootmgr clone+bootnext" | GRUB = ESP text file `/boot/efi/GRUB/GRUB.CFG` (default=1); **entry 2 already carries `linlon_dp.enable_fb=1`** (vendor). Bounce = `grub-reboot 2` one-shot. |
| H2 | "linlon_dp is IN the initramfs → /etc/modprobe.d changes invisible at boot" | Grep hit the **rootfs** `/boot/initrd.img-*` copy, which is NOT what boots. ESP-carried initrd contains no display modules (R1.md Constraints, probed). `/etc/modprobe.d` applies normally. Stale on-board conf removed 2026-12-19. |
| H3 | "Spec chain arms DIED at logo; bq killed its own children; numbers fake" | Arms RAN: plain 10.4 / MTP 12.9 t/s `[Generation]` lines at output tails (early greps looked at heads + wrong format string). bq's float-arith bug was real (fixed via bench/fix-bq.sh) but didn't kill arms. |
| H4 | "dflash2-f16.gguf drafter pairs with Qwen4" → my 1st correction said "MiniCPM5-2B drafter" — **WRONG IN BOTH DIRECTIONS** | Truth (audit-1, raw .err): it **is** a Qwen4-family drafter — MiniCPM5-1B dies `dflash target layer id 28 is out of range [0, 24]`, MiniCPM5-2B says `draft reads the attention input, which this target does not expose` and **silently PLAIN-FALLBACKS** (so "m2-dflash 23.1 t/s" is NOT a dflash number — it is 2B plain under spec args). On Qwen4 it initialized (`ctx_other` line is normal fitting) and generated at **7.1 t/s = −32% vs plain** — acceptance ≈ 0. Root cause candidate: **upstream #33695 (merged Dec 16, `6d44fea`) fixes exactly this** (attn_mix tap feeding); our tree pre-dates/lacks it — **update: ancestry check completed, and this clause is itself corrected: `6d44fea` IS in the b1 tree** (base commit 76559a2 = the b13501 tag; `merge-base --is-ancestor` YES; see GAP UPSTREAM HARVEST + PSHAPE). |
| H5 | "CPU = A73-class @1.9 GHz, big8 = 0,1,6-11" | Cortex-**A720**×8 (CPU 0,1,6-11; domains 2600/2500/2300/2200) + Cortex-**A520**×4 (CPU 2-5, ≤1800); firmware ceiling, boost not settable (R1.md). |
| H6 | "adaptive drafting" progress/expectations | **No adaptive draft-length code exists in b1.** Only `--adaptive-target/--adaptive-decay` = adaptive-p *sampling* (PR-17927), unrelated. Nothing measured, nothing proofed. |
| H7 | "tg128 5.54 (k1t12) was independently reproduced / matrix is 12/12 complete" | RETRACTED: k1t12 = **ONE complete run** (2nd attempt truncated at pp512; board's own bench-summary omits it). 5.54±1.03 = within-run spread, not cross-run. t12 dead-end still holds for k0 (6.50, triple-run) and directionally for k1; cite as single-sample. k0t8 pp512: quoted 37.23 = run-1; true median **37.26**. |
| H9 | bq "status=valid" treated as "measurement good" | bq valid = *no contention spike* ONLY — exit code and output presence unchecked; two crashed ladder arms and three hollow-captured spec runs sat marked valid. Fix: exit≠0 ⇒ status=failed (bench/fix-bq2.sh) + `bq invalidate` on the five. Policy line "citable from valid runs" now enforced. |
| H8 | Spec-decode "must upgrade binary" narrative | b1 (b13501-line) HAS `--spec-type`; MTP works TODAY. DFlash2 was a DEAD-END (H4), not a binary-timing problem. "30+ t/s" target retired pending real accept-rate data. |

Also folded into doctrine (operator, 2026-12-19): **every benchmark ≤ 2 minutes** — small-model
canary ladder FIRST before any big-model arm; 3 pinned subagent slots (2×x1 + 1×r9-llama,
qwen4-35b-a3b) run continuous audits.
