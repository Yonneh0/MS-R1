# PACKAGE-READY-CHECKLIST — HEYMECO field report (MS-R1 / 2026Q3 boot loop)

> **INTERNAL AUDIT — NOT FOR POSTING.** Prepared 2026-12-19 by `pkg-audit` for the lead.
> Posting is gated; nothing here has been posted. Scope audited: the draft
> `docs/v100/heymeco-field-report-draft.md` plus its four attachments. Draft wording
> fixes were applied and committed; attachment-level issues are **FLAGGED** because this
> pass had edit authority over the draft only.

## Verdict

- **DRAFT: posting-ready** after 9 wording fixes (committed as `maintainer draft: final pass - 9 fixes`).
- **PACKAGE: NOT clear to post as-is.** Two attachments carry internal-workflow artifacts
  (internal role names / internal file refs / one host path) and one attachment carries real
  **MAC addresses**. These are outside the draft and must be sanitized or quarantined before
  posting — see **Flags** below.
- **NEW BLOCKER (surfaced during this audit):** concurrent commit `a94d18e` (12:48, "lead-driven"
  per FLASH-EVENT) flashes 0429 and declares it **clean — matrix COMPLETE, Q3-gen the sole
  kbase-poison generation**. That **supersedes the "0429 unknown-cell" framing** the task specified
  and the "0429 = untested, unknown" wording in draft fix #9. It does **not** touch the draft or the
  four attachments (so the file-level findings above stand), but it changes a fact the draft now
  states, and the captures it adds are **not** 0429-post-flash logs. **Lead must reconcile the
  matrix before posting** — see Flag F-4 (resolved downstream; F-4 carries the current state).

## Checklist

| # | Item | Status | Evidence |
|---|------|--------|----------|
| 1 | Every named attachment EXISTS at the exact path | **PASS** | All four present on disk: `docs/platform/forensics/crash-2026-12-19.md` (6,126 B), `docs/platform/forensics/oops-decode-dec20.md` (23,995 B), `evidence/pstore/console-ramoops-dec20-microboot.txt` (52,848 B / 568 lines), `evidence/pstore/pstore-oops-dec18.txt` (246,198 B, UTF-16LE, 1,115 decoded lines). Draft now names all four (dec18 added by fix #8 below). |
| 2 | No claim contradicts another (draft↔draft, draft↔attachments) | **FIXED** | Six draft contradictions found and fixed (fixes #1–#6 below). Attachments are mutually consistent: `OOPS-DECODE-DEC20.md §6` corrects the earlier "console-deadlock = second bug class" read to ONE kbase fault class, and `CRASH-FORENSICS-2026-12-19.md:31-32` already carries that correction inline (struck-through interim read). No unfixed cross-claim contradiction found. |
| 3 | No internal-workflow artifacts leak | **FIXED** (draft) / **FLAG** (attachments) | Draft: the single role-name mention (old line 127) removed → fix #7. No run-ids, `bq` refs, agent names, or forum-harvest cites in the draft; "issue #4 / cix-acpi 7.3.4" is the vendor's own public issue tracker (acceptable). **Attachments still leak** — see Flags F-1/F-2 (not editable in this pass). |
| 4 | Timeline dates/times consistent & offset-labeled (CST = UTC+8) | **FIXED** | Draft addendum storm window now reads `2026-12-19 16:38-16:41 UTC = 2026-12-20 00:38-00:41 board-local CST, UTC+8` (fix #8). Cross-checked against `CRASH-FORENSICS:4` (Q3 crash-era 22:43–23:38 CST = 14:43–15:38 UTC), `:21` (storm window), dec18 wall-clock `[2026:12:18 12:24:40]` at t=8416 s, and dec20 kernel t 4.057→8.719 s — all consistent. |
| 5 | The three asks are crisp; each maps to attachment evidence | **PASS** | Ask (1) NULL guard in `kbase_get_real_power_locked` → dec20 capture lines 9–12 (−517/IPA/no-devfreq), 34 (pc), 41 (x22=0), 213–219 (trace + `Code: (f9400ac2)`), decoded in `OOPS-DECODE §1/§2/§7`. Ask (2) −517 BIOS-dependency → firmware matrix: dec18 (no −517, BIOS 10/25/2025, 2 h 20 m uptime) vs dec20 (−517, BIOS 11/17/2026) + Q3 journals; `CRASH-FORENSICS:54-60`, `OOPS-DECODE §3/§5`. Ask (3) `tzgt` expectation → Q3-journal `Error -19 getting thermal zone 'tzgt'` (`CRASH-FORENSICS:6`), dec18 benign `No thermal zone specified … 55000` (dec18:341), consumer `CIXH5000_EN_G3` in 10/25/2025 DTS - **no artifact behind it**: neither oops-decode copy has a §7.3 (both run §0-§8 flat) and `CIXH5000_EN_G3` appears nowhere else in this repo or in any local `.dts/.dtsi/.dsl`, so that half of the ask rests on a DTS read made before the 2026-12-21 log disposal and is [UNVERIFIED] until the DTS is re-fetched. |
| 6 | DMI firmware matrix stated exactly once, prominently | **FIXED** | Was absent from the draft (only a 2-cell parenthetical inside ask 2; the `0429` cell was missing). Added one prominent sentence to the addendum — factory `10/25/2025` = no crash / `0429` (April 2026 build) = untested-unknown / Q3-gen (`2026Q3` image, banner `11/17/2026`) = crash loop — and trimmed ask (2) to reference it, so the matrix is stated exactly once (fix #9). Attachments discuss the same dependence (`CRASH-FORENSICS:58-60`, `OOPS-DECODE §5`) as supporting detail; the draft now holds the single canonical statement. **Caveat: concurrent commit `a94d18e` now claims 0429 = clean — the `0429` cell wording may be stale; see Flag F-4.** |
| 7 | Sensitive-info scan (no MACs / IPs / credentials / path disclosure; SSH-key note internal-only) | **PASS** (draft) / **FLAG** (dec18, OOPS-DECODE) | Draft: clean — no MACs, no IPs, no credentials, no host paths (repo-relative attachment names only). dec20 capture: clean (only the vendor's own kernel build string). **dec18 carries real MACs** and **OOPS-DECODE carries a host path** — see Flags F-3/F-2. SSH-key material note is confined to non-package files (see Notes). |

## Draft fixes applied (commit `maintainer draft: final pass - 9 fixes`)

1. UPDATE: "NULL pointer dereference at 0x10 in a **display-init workqueue**" → "in the vendor
   **power-model workqueue (`sky1_power_wq`)**" — removes the tension with the addendum's decoded
   `sky1_power_wq → sky1_power_model_work_handler` path (and with `OOPS-DECODE §2`, which rules
   display hotplug out).
2. Questions → Q2 (SMMU toggle): "We have **not toggled it yet** … our next test is … disabled" →
   "We have **already toggled it both ways — no change** (see negative results above) … whether it
   is nonetheless a supported setting." (Old text contradicted the negative-results table, line 73.)
3. Artifacts: "Nothing else yet: … **no pstore** (the board never reaches a shell)" → names the two
   attached pstore captures and clarifies the crashing boot never reaches a shell but the factory-
   restored board does (that is how the captures were copied). (Old text contradicted the attached
   captures and the addendum.) Also names `pstore-oops-dec18.txt`, which the draft had not named.
4. Artifacts: "our **plan is to roll back**" → "we **have already restored** the factory firmware"
   (old text contradicted the UPDATE's "We restored factory firmware meanwhile").
5. "Original hypothesis" header: dropped the trailing "**(what we are testing at time of writing)**"
   (contradicted "superseded by UPDATE above").
6. Queued test 2 (SMMU disabled): "if it boots, the IORT-SMMU path is the trigger" → "already run,
   no change … the IORT-SMMU path is not the trigger" (the test had already been run — line 73).
7. Artifacts: the "requested from <role>" framing → "we have requested them" (removes the only
   internal-workflow word in the draft).
8. Addendum storm window: "(16:38-16:41 UTC = 00:38-00:41 board-local)" → "(2026-12-19 16:38-16:41
   UTC = 2026-12-20 00:38-00:41 board-local **CST, UTC+8**)" (dates + offset label).
9. Addendum: inserted the **firmware matrix** sentence (item 6) and trimmed ask (2)'s parenthetical
   to "(see the firmware matrix above)" so the matrix is stated exactly once.

## Flags — attachment issues (require action on the board or on the attachments; NOT editable in this pass)

- **F-1 — `CRASH-FORENSICS-2026-12-19.md` internal-workflow leaks (item 3).** role names ×6 and
  `lead` ×1 at lines 9, 24, 31, 52, 55, 56 (e.g. L31 the struck interim-read line — the
  strikethrough words are still present in raw text). Internal file refs also leak:
  `docs/llama-cpp/needle-mtp-checkpoint.md:67` (file since consolidated — git history) (L53), `Q3-KPATHS:81-89` (L15), `FLASH-EVENT RESOLUTION`
  (L53), and `ET` wall-clock timing (L21, L24). Action: translate to neutral engineering voice or
  move these passages to a section clearly marked "not for posting." (Minor: L9 still says
  "display-init workqueue path" — the imprecise label the draft fix #1 corrects; `OOPS-DECODE §2`
  supersedes it.)
- **F-2 — `OOPS-DECODE-DEC20.md` internal-workflow leaks + host path (items 3 & 7).** L3
  "**Delegated by lead**, 2026-12-19"; L231 the interim read; L13 host-path disclosure
  ``C:\Projects\docs\hardware\R1.md`` (item 7: path beyond a filename) plus internal refs
  `docs/meta/repo-qa-2026-12-19.md` (L13) and `R1.md:41/48/56/151-155` (L190-193, 297-298); L216 "not run
  here." Action: strip the delegation/role framing and the host path, or quarantine.
- **F-3 — `pstore-oops-dec18.txt` contains real MAC addresses (item 7: "no MACs").** Board NIC MACs
  `enp1s0 38:05:25:34:15:0f` and `enp49s0 38:05:25:34:15:10` (decoded lines 376, 378) and an access-
  point MAC `58:9b:4a:9b:1e:d7` (wpa_supplicant auth/assoc, lines 388–394). Action: redact the MACs
  from the capture, or exclude dec18 from the posting package. (dec18 is evidence for ask (2) and
  the firmware matrix, so redaction is preferred over dropping it.)
- **F-4 — Concurrent firmware-matrix update supersedes the draft's "0429 unknown" cell
  (items 5/6).** Commit `a94d18e` (2026-12-19 12:48, landed *during* this audit) added
  `firmware/FLASH-HISTORY.md` §1 E12 + §2 § "RESOLUTION 2026-12-20 01:44 CST"`: *"0429 BIOS flashed, board
  healthy … Firmware matrix COMPLETE: Q3-generation = kbase -517 poison; factory 10/25/2025 =
  clean; 0429 = clean (probe-level). 0429 is now the working BIOS baseline."* That contradicts the
  "0429 unknown-cell" the task specified and the "0429 = untested, unknown" wording in draft fix
  #9. It does **not** modify the draft or the four attachments, so this audit's file-level findings
  stand — but it changes a fact the draft now states. Note the two captures it adds are **not**
  0429-post-flash evidence: `evidence/pstore/dmesg-ramoops-dec20.txt` reads `DMI … BIOS 1.0 11/17/2026`
  ("Panic#2", Q3-generation) and `evidence/pstore/dmesg-ramoops-dec18-2024.txt` is an unanalyzed Dec18
  event. So the "0429 = clean" claim was asserted in FLASH-EVENT with **no matching capture in the
  posting package**. **Status: resolved — the gate no longer blocks.** The reconciliation it demanded
  exists downstream: `firmware/FLASH-HISTORY.md` §6 records the 0429 cell as *clean at probe level*
  (16 GiB hard-wired, cannot host a 32 GiB BAR1), with E12 as the successful surgical flash;
  `maintainer-package/crash-forensics.md:64` carries the 2026-12-21 correction (both halves
  superseded, cell filled); and the draft's own matrix line now reads "0429 … boots clean, Mali
  probe normal with no `-517` (runtime stability under further validation; capture to follow)".
  Residual: the 0429 verification capture is still pending, and the draft is superseded for the
  asks by `docs/platform/upstream-cix-mali.md`.

## Notes

- **SSH-key material note is internal-only and correctly OUT of the package.** The board SSH details
  (`root@10.255.0.2`, key `id_ai`, `C:\Users\Yonneh\.ssh\id_ai`, LAN `10.255.0.0/24`) live in
  `README.md` and `docs/v100/armbian-session-pack.md` — neither is one of the four attachments,
  so nothing key-related is in the posting set. Do not add those files to the package.
- **Cleared false positives in dec18:** the "IP" `15.10.0.5` is part of the rtl8852be driver version
  string (`v1.15.10.0.5-…`, line 371), and the credential-word hit is the systemd unit
  `systemd-ask-password-wall.path` (line 153). Neither is sensitive.
- dec20 capture's `svc.swciuser@wuh-build01.cixtech.com` is the vendor's own kernel-build identity
  string — the vendor already knows it; not reporter-sensitive, left as-is.
- Draft is UTF-8 (no BOM); edits preserved en/em dashes, arrows, and code spans. Working tree was
  clean before this pass; only the draft and this checklist changed.