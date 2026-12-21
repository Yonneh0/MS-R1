#!/usr/bin/env python3
"""md-link-check.py — resolve every relative link/asset cited in this repo's markdown.

WHY: the 2026-12-21 docs audit found markdown links that pointed at files which do not
exist (and, worse, citations of bare paths like `reports/foo.txt` that only resolve inside
a gitignored third-party tree). A doc set whose citations do not resolve is not a knowledge
base, it is a rumour mill, so this is a check to RUN, not a note to believe.

What counts as a citation:
  * markdown links              [text](relative/path)  and  ![alt](relative/path)
  * bare inline code paths      `some/path.ext`  (only when the path exists-ability is
    checkable: it must look like a path — contain a `/` and end in a known extension)

Deliberately NOT checked: absolute paths, URLs, mailto, anchors alone, and anything inside a
gitignored tree — a citation into `ref/`, `nvdriver-msr1/`, `reference/*`, `minisforum-docs/`
or `v100-research/` is reported as `GITIGNORED-TREE` rather than `MISSING`, because those
corpora are third-party clones that are not this repo's to own. Cite them with the tree named
explicitly so a reader knows they must have the clone.

Exit 0 = every citation resolves or is explicitly an ignored-tree pointer.
Exit 1 = at least one MISSING citation.
"""
from __future__ import annotations
import argparse
import os
import re
import sys

# gitignored top-level trees, mirrored from .gitignore (keep in sync deliberately)
IGNORED_PREFIXES = ("ref/", "nvdriver-msr1/", "minisforum-docs/", "v100-research/", "reference/")
# Paths that belong to ANOTHER tree and are cited as such: llama.cpp / Strata source paths,
# kernel build trees, on-board artifacts. Reporting these as MISSING is noise that hides the
# real defects — so they are reported as FOREIGN, and prose citing them must name the owning
# tree ("in the fork: common/arg.cpp"), because a reader holding only this repo cannot open
# them.
FOREIGN_PREFIXES = (
    # --- llama.cpp (upstream + our fork https://github.com/Yonneh0/llamap.cpp) ---
    "common/", "ggml/", "src/", "include/", "arch/", "conversion/", "gguf-py/",
    "tools/py/", "tools/cli/", "tools/llama-bench/", "tools/server/", "vendor/",
    "examples/", "pocs/", "media/", "requirements/",
    # the fork's test dir: `tests/test-spec-cost.cpp` is cited from MS-R1 docs but lives in the
    # llama.cpp checkout (C:/Projects/llama/llama.cpp), never in this tree.
    "tests/",
    # --- Strata (github.com/Niko1221/Strata; clone at reference/strata) ---
    "engine/", "app/", "terminal/", "docs/DETAILS.md", "docs/SAFETY.md",
    "tools/routing_kfold.py",
    # --- vendor MS-R1-Docs clone (minisforum-docs/) ---
    "Datasheet/",
    # --- driver clone (nvdriver-msr1/) ---
    "kernel-open/", "analysis/", "nvdriver/",
    # --- on-board paths, cited from Linux docs prose, never repo files ---
    "sec2/", "drivers/", "kernel/", "extra/", "build/", "usr/share/", "usr/local/sbin/",
    "/root/", "GRUB/", "EFI/",
    # GitHub owner slugs written as code spans. The fork is literally named `llamap.cpp`, so
    # `Yonneh0/llamap.cpp` looks exactly like a repo path with a C++ extension. It is a remote
    # name, not a file in this tree.
    "Yonneh0/", "Niko1221/", "ggml-org/",
    # --- ref/ extraction subdirs ---
    "b60-efficiency/",
    # --- CIX firmware / EDK2 tree (a separate source drop; bifurcation-impl.md cites it by name) ---
    "Silicon/", "ACPI/", "Drivers/",
    # --- kernel source tree ---
    "Documentation/",
    # --- apt pool path, cited from the 6.18 kernel notes; lives on the mirror, not here ---
    "pool/",
    # --- llama.cpp backend dirs the fork actually has, missed by the "ggml/" prefix ---
    "ggml-sycl/", "ggml-cuda/", "site/", "sycl/", "htp/", "ipa/",
)
# Not paths, despite looking like them:
#   `compare/b13501...master`          GitHub URL fragment
#   `series/0001..0010.patch`          a RANGE GLOB (digits either side of the dots)
#   `pci-sky1.c/.h`                    shorthand for a file PAIR
# `../..` is deliberately NOT exempt: a citation that assumes this repo sits beside a checkout
# of itself is broken wherever it does not, and it stays reported so it cannot become normal.
URLISH = re.compile(r"\.{3}|\d\.\.\d|\.\w+/\.\w+$")
# A code span whose FIRST segment is a dotted hostname is a remote URL that lost its scheme
# (`raw.githubusercontent.com/jb.../HISTORY.md`, `sky1-linux.github.io/apt/key.gpg`). It can never
# name a file in this tree, so it is FOREIGN, not MISSING. Only the first segment is examined, and
# it must end in a plausible TLD, so `docs/hardware/R1.md` and `v100-research/x.md` are unaffected.
REMOTE_HOST = re.compile(r"^[\w-]+(\.[\w-]+)*\.(com|io|org|net|dev|cn)/")
# A file may declare that its citations are as-written at an earlier date and may not resolve
# after a migration. The marker must appear in the file's first 40 lines; it converts MISSING
# into a reported-but-not-failing class, so the declaration is visible, never silent.
LEGACY_MARKER = "<!-- legacy-paths -->"
EXTS = (".md", ".txt", ".sh", ".py", ".ps1", ".c", ".h", ".hpp", ".ko", ".bin", ".dsl",
        ".json", ".csv", ".png", ".jpg", ".svg", ".pdf", ".efi", ".nsh", ".service",
        ".timer", ".conf", ".yml", ".yaml", ".7z", ".zip", ".gz", ".log", ".ics")
MD_LINK = re.compile(r"!?\[[^\]]*\]\(([^)\s]+)")
BARE_PATH = re.compile(r"`([^`\n]+)`")
# a bare token is treated as a path only if it looks like one
# It MUST contain a "/": a bare `mali_kbase.ko` or `FU.efi` is a mention of a file that
# lives on the board or in a firmware image, not a citation of a repo path, and flagging
# those buries the real defects (citations that claim a location here and miss).
LOOKS_LIKE_PATH = re.compile(r"^[\w.\-@][\w.\-/@#]*/[\w.\-/@#]*\.[A-Za-z][A-Za-z0-9]{0,5}$")


def is_ignored(rel: str) -> bool:
    return any(rel == p.rstrip("/") or rel.startswith(p) for p in IGNORED_PREFIXES)


def clean(target: str) -> str:
    """Strip anchor, query, and surrounding angle brackets."""
    target = target.strip().strip("<>")
    target = target.split("#", 1)[0].split("?", 1)[0]
    return target


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=".")
    ap.add_argument("--show", choices=["missing", "all"], default="missing")
    args = ap.parse_args()
    root = os.path.abspath(args.root)

    md_files = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames
                       if d != ".git" and not is_ignored(os.path.relpath(
                           os.path.join(dirpath, d), root).replace(os.sep, "/") + "/")]
        for fn in filenames:
            if fn.endswith(".md"):
                md_files.append(os.path.join(dirpath, fn))

    missing, ignored, foreign, stale, resolved = [], [], [], [], 0
    for md in sorted(md_files):
        md_rel = os.path.relpath(md, root).replace(os.sep, "/")
        try:
            text = open(md, encoding="utf-8", errors="replace").read()
        except OSError as exc:
            missing.append((md_rel, 0, f"<unreadable: {exc}>"))
            continue
        legacy = LEGACY_MARKER in "\n".join(text.splitlines()[:40])
        for lineno, line in enumerate(text.splitlines(), 1):
            targets = [clean(m) for m in MD_LINK.findall(line)]
            targets += [clean(m) for m in BARE_PATH.findall(line)
                        if LOOKS_LIKE_PATH.match(m.strip())
                        and not URLISH.search(m.strip())]
            for t in targets:
                if not t or t.startswith(("http://", "https://", "mailto:", "//")):
                    continue
                # try repo-root-relative first, then relative to the citing file
                cands = [os.path.join(root, t), os.path.join(os.path.dirname(md), t)]
                hit = next((c for c in cands if os.path.exists(c)), None)
                if hit is not None:
                    resolved += 1
                    continue
                rel = t.lstrip("./")
                if is_ignored(rel):
                    ignored.append((md_rel, lineno, t))
                elif any(rel.startswith(p) for p in FOREIGN_PREFIXES) or REMOTE_HOST.match(rel):
                    foreign.append((md_rel, lineno, t))
                elif legacy:
                    stale.append((md_rel, lineno, t))
                else:
                    missing.append((md_rel, lineno, t))

    if args.show in ("all", "missing"):
        for f, ln, t in missing:
            print(f"MISSING  {f}:{ln}  ->  {t}")
    print(f"\nresolved={resolved}  ignored-tree={len(ignored)}  foreign={len(foreign)}"
          f"  legacy-declared={len(stale)}  missing={len(missing)}")
    if foreign:
        print("foreign-tree citations (prose must name the owning tree), first 8:")
        for f, ln, t in foreign[:8]:
            print(f"  {f}:{ln}  ->  {t}")
    if ignored:
        print("ignored-tree citations (point into third-party clones; name the tree in prose):")
        for f, ln, t in ignored[:12]:
            print(f"  {f}:{ln}  ->  {t}")
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
