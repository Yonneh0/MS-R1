# Citation integrity — 2026-12-21

Every claim in this repo is supposed to resolve to an artifact. Until today that was an
aspiration with no instrument: the 2026-12-21 audits found broken and misplaced citations by
hand-reading, and nothing prevented new ones. Now there is a checker.

## The instrument

```
python tools/md-link-check.py            # exit 1 if any citation fails to resolve
python tools/md-link-check.py --show all # also list the ignored-tree pointers
```

It resolves markdown links (`[x](path)`, `![x](path)`) and bare code-span paths (`some/dir/file.ext`)
against the repo root, then against the citing file's directory.

## 2026-12-22 addendum: negative claims are the failure mode

The instrument above catches links that do not resolve. It cannot catch the class of error we
actually keep committing: **claiming something does not exist.** Every entry below was written this
month, by me, and every one was false. They share a shape — a universal negative asserted from a
search I did not do, or worse, from an artifact already sitting in this repo.

| claim as written | where | truth | verify in one command |
|---|---|---|---|
| "no public CIX 6.6 source exists to compile it against" | `pcie/aer-port/README.md:33` | `cixtech/cix_opensource__linux` @ `cix_p1_k6.6_master` is a public 6.6 BSP (6.6.89); the board's *exact* 6.6.10 tree is genuinely unpublished | `curl -s -o /dev/null -w '%{http_code}\n' https://api.github.com/repos/cixtech/cix_opensource__linux` → `200` |
| "No vendor config/efuse/strap tool exists: cixtech/cix_package-tool = packager only" | `docs/v100/enable-options.md:48-50` | that repo ships `fiptool`, `cert_create_rsa`, `cert_uefi_create_rsa`, **`cix_regen_trusted_key_cert`**, `cix-build.sh`, `spi_flash_config_all.json`; `edk2-non-osi` ships the FlashUpdate.efi build under its Sky1 FlashTool directory; there is also `tools__cix_binary` | `https://api.github.com/repos/cixtech/cix_package-tool/contents` |
| flash "not exposed to Linux"; implies we could not read it | chat + `firmware/APPLY-ONE-SHOT-UEFI-SHELL.md:146` gloss | `xspi@04180000` is `cdns,xspi-nor` with `status="disabled"` while `CONFIG_SPI_CADENCE_XSPI=y` and `CONFIG_MTD_SPI_NOR=y` are built in — **and two complete 8 MiB dumps were already committed** at `firmware/ms-r1_2026Q3.bin` and `firmware/r1-spi-backup.bin` | `git ls-files firmware \| xargs ls -l` |

The mechanism, stated plainly so it is recognisable next time: I checked **the mirrors I happened to
know** (`Sky1-Linux/linux-sky1`, `RandomLemon/linux-sky1`, both one-branch forks), found nothing, and
reported a statement about *the vendor* rather than about *my search*. In the flash case I generalised
from one empty `/sys/class/mtd` to a capability gap without listing our own `firmware/` directory —
which contained the thing I called unreachable. Both are the same error: **a negative claim dressed up
in the confidence of a measurement.**

### The rule

A negative existence claim must carry its search, or it is not a claim, it is a guess:

1. **Where looked** — named sources, not "checked upstream".
2. **The query** — the actual command or URL, in the sentence's parenthetical.
3. **Date**, and the **scope** it is limited to ("not in the 6.18 mirrors I checked", never "not public").
4. If any of those is missing, write **`[ABSENCE-UNVERIFIED]`**, or write *"not checked"*, or say nothing.

"I did not look" is an acceptable sentence in this repo. "There is no X" without a search behind it is not.

### Habit that prevents it

Before writing any `no … exists` / `unavailable` / `closed-source` / `nobody has …` sentence:

```sh
git ls-files | grep -i <thing>                                   # did we already have it?
# then the canonical upstream inventory — do not improvise locations:
```

The upstream inventory is kept in [boot-chain.md §3](../platform/boot-chain.md) (74 public `cixtech`
repos, the boot-relevant ones named with branches). "Where to look" is now a lookup, not a memory.

Related process findings: [`repo-qa-2026-12-19.md`](repo-qa-2026-12-19.md), and the withdrawn
"bench ban" in `docs/audit/2026-12-20-msr1-docs-code-audit.md:56` — same disease, different symptom:
our own writing treated as evidence of the world.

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
to make this table read zero**. Several categories need a human decision each: a cite into the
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
