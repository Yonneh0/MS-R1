# Citation integrity — 2026-12-21

Every claim in this repo is supposed to resolve to an artifact. Until today that was an
aspiration with no instrument: the 2026-12-21 audits found broken and misplaced citations by
hand-reading, and nothing prevented new ones. Now there is a checker.

## The instrument

```
python tools/md-link-check.py            # exit 1 if any citation fails to resolve
python tools/md-link-check.py --show all # also list the ignored-tree pointers
```

It resolves markdown links (`[x](path)`, `![x](path)`) and bare code-span paths
(`some/dir/file.ext`) against the repo root, then against the citing file's directory.

A bare filename is **not** a citation. `mali_kbase.ko`, `FU.efi`, `gv100.fw` in prose are
mentions of files that live on the board, in a firmware image, or in a third-party tree; they
carry no location claim about this repo. Requiring a `/` is what keeps the signal usable — the
first version flagged ~2 000 of these and buried the real defects.

## Classes, and why each exists

| Class | Meaning | Counts as failure |
|---|---|---|
| `resolved` | path exists in this repo | — |
| `missing` | claims a location here and has none | **yes** |
| `foreign` | belongs to another tree (llama.cpp / Strata / driver clone / vendor docs / on-board) | no |
| `ignored-tree` | points into a gitignored corpus (`ref/`, clones) | no |
| `legacy-declared` | file carries `<!-- legacy-paths -->`: it is a migration or audit record quoting paths that are gone **on purpose** | no |

The last three are reported, never hidden. Each entry in the tool's `FOREIGN_PREFIXES` names the
tree it belongs to, so the classification is auditable — a growing list that swallows failures is
how a metric becomes decorative, which is the failure mode this whole file is about.

`legacy-declared` exists because records must be allowed to quote dead paths. A from→to table
whose "from" side no longer exists is *correct*; "fixing" its links would destroy the thing it
records. Four files declare it (`docs/meta/migration-2026-12-20.md`,
`docs/meta/consolidation-2026-12-21.md`, `docs/audit/2026-12-20-msr1-docs-code-audit.md`,
`docs/audit/2026-12-21-claims-audit.md`, `docs/audit/2026-12-21-tree-audit.md`) with prose saying
why. `../../MS-R1/...` paths are deliberately **not** exempted anywhere: they assume this repo
sits beside a checkout of itself, which is a defect, not a class.

## State as of this writing

`resolved=493  foreign=157  legacy-declared=19  missing=160`

| Scope | missing | status |
|---|---|---|
| `README.md`, `FACTS.md`, `docs/platform/`, `docs/llama-cpp/`, `docs/firmware/`, `patches/`, `pcie/`, `bench/`, `evidence/` | **0** | clean, keep it that way |
| `docs/audit/` | 57 | historical records; findings quoted with `file:line` as of their date |
| `docs/v100/` | 40 | real backlog |
| `docs/b60/` | 34 | real backlog (B60 campaign ran on host R9; many cites are R9-side paths) |
| `docs/pcie/` | 14 | real backlog |
| `docs/meta/` | 10 | migration-record remnants |

The ~90 in `docs/v100`, `docs/b60`, `docs/pcie` are **not fixed yet, and were not bulk-rewritten
to make this table read zero**. Several categories need a hallucination decision each: a cite into the
closed-driver clone should become `nvdriver-msr1/nvdriver/...`, an R9-side path should name the
host, and a cite into a deleted temp tree should become an evidence file — the three look
identical to a regex and mean different things. Rewriting them blind would convert honest
"missing" into dishonest "resolved".

## Fixed during this pass

* `FACTS.md` — two `reports/...` cites that only resolve inside the closed-driver clone now name
  it (`nvdriver-msr1/nvdriver/reports/...`); the `patches/msr1/0010-...` cite points at where the
  document actually lives (`patches/llama-fork/series/0003-...`) with a note that the old path is
  gone; the fork reference became a URL rather than a path-shaped slug.
* `docs/meta/consolidation-2026-12-21.md` — the two audit links navigated to files in the same
  directory; they are in `docs/audit/`. Now `../audit/...`.
* `docs/platform/video-stack.md` §10, `docs/platform/mali-kbase.md` §3,
  `docs/llama-cpp/strata-portability.md` §5.4 — every new 2026-12-21 claim links to an archived
  capture under `evidence/` (`mali-enable-20261221.txt`, `clpeak-mali-bw-20261221.txt`,
  `clpeak-cpu-dram-bw-20261221.txt`, `strata/strata-ab-20261221.tgz`), so the day's findings are
  checkable rather than asserted.

## Standing rule

Run the checker before calling a documentation change done. If it reports `missing`, either fix
the citation, or declare the file legacy with a reason, or record the item here as backlog — but
do not let a cite float, and do not widen `FOREIGN_PREFIXES` without naming the tree it stands
for.
