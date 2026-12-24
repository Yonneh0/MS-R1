#!/usr/bin/env python3
"""docs-lint.py — a durable style/consistency linter for this repo's markdown.

WHY: the standing rule for docs in this tree is "no diaries, no changelog narration,
no dated 'we previously thought X', and every factual claim carries an evidence tag".
That is a checkable property, so it lives here rather than in anyone's attention.

Five checks over every .md in the repo:

  1. LINKS      every relative markdown link/image target resolves (file:line + target).
  2. NARRATION  heading (and, for the distinctive phrases, any) line that reads as a
                diary/changelog entry rather than content — reported as *candidates*,
                because "as of" / "no longer" are legitimate in a correction sentence.
  3. SUPPORTED  a factual-looking line (number+unit, a 10de:1df0-style device id, a
                0x.. register/address, or a file:line cite) whose containing
                bullet/paragraph/table-row is backed by an explicit [EVIDENCE] tag or
                an evidence/** path (fully tagged), by a source cite only (cite-only),
                or by neither (unsupported). --strict counts cite-only as unsupported.
  4. ASSERTIONS ground-truth guard: docs/ASSERTIONS.txt lists canonical hardware facts
                plus regexes for phrasings that contradict them; a matching line is a
                violation and fails the run.
  5. --fix      ONLY the provably safe mechanical repair: rewriting a broken link whose
                basename has exactly one match in the repo to that match. Everything
                else (ambiguous links, narration, missing tags) is refused, never guessed.

Scope of "the repo": tracked markdown. The gitignored third-party/vendor clones
(nvdriver-msr1/, minisforum-docs/, v100-research/, ref/, build/, scratch/, …) and
reference/* (except the reference/README.md pointer file) are NOT ours to style or
repair, so they are skipped — same boundary tools/md-link-check.py already draws.
reference/, ref/ and node_modules/ are excluded per the tasking; the rest of the
gitignored trees are excluded because they are clones, not this repo's prose.

A file whose first non-blank line is an HTML comment containing `vendored:` is skipped
entirely — vendored extracts kept inside our own docs (e.g. docs/v100/_ref/) are
upstream's prose, not ours to style or repair.

Exit status: 1 if any broken link remains OR any ground-truth assertion is violated
(both hard defects), else 0. Narration and support findings are advisory candidates
and do not fail the run.

Pure standard library. No third-party dependencies.
"""
from __future__ import annotations

import argparse
import os
import re
import sys
from urllib.parse import unquote

# ----------------------------------------------------------------------------------
# scope
# ----------------------------------------------------------------------------------

# Directories that are never part of "the repo's own markdown": task-named excludes
# plus the gitignored third-party/vendor/scratch trees (see .gitignore). reference/
# is special-cased below because reference/README.md *is* tracked.
EXCLUDED_DIRS = {
    "reference", "ref", "node_modules", ".git",
    "nvdriver-msr1", "minisforum-docs", "v100-research",
    "build", "scratch", "_tmp", "_scratch", "temp", "__pycache__",
}

# A file is in scope unless it lives under an excluded dir, with one exception:
# reference/README.md is the tracked pointer file and is linted like any other doc.
def in_scope(rel_parts: list[str]) -> bool:
    if not rel_parts:
        return False
    if rel_parts[0] == "reference":
        return len(rel_parts) == 2 and rel_parts[1] == "README.md"
    for part in rel_parts[:-1]:
        if part in EXCLUDED_DIRS:
            return False
    return True


def _prune(dirnames: list[str]) -> None:
    """Drop excluded dirs in place, but keep walking `reference/` (its README.md is
    tracked; in_scope() gates which files inside it count)."""
    kept = []
    for d in dirnames:
        if d in EXCLUDED_DIRS and d != "reference":
            continue
        kept.append(d)
    dirnames[:] = kept


def collect_markdown(root: str) -> list[str]:
    out = []
    for dirpath, dirnames, filenames in os.walk(root):
        _prune(dirnames)
        rel = os.path.relpath(dirpath, root)
        rel_parts = [] if rel == "." else rel.replace(os.sep, "/").split("/")
        for fn in filenames:
            if not fn.endswith(".md"):
                continue
            if in_scope(rel_parts + [fn]):
                out.append(os.path.join(dirpath, fn))
    return sorted(out)


def collect_all_files(root: str) -> dict[str, list[str]]:
    """basename -> [abs paths], over every in-scope file (for --fix basename lookup)."""
    index: dict[str, list[str]] = {}
    for dirpath, dirnames, filenames in os.walk(root):
        _prune(dirnames)
        rel = os.path.relpath(dirpath, root)
        rel_parts = [] if rel == "." else rel.replace(os.sep, "/").split("/")
        for fn in filenames:
            if in_scope(rel_parts + [fn]):
                index.setdefault(fn, []).append(os.path.join(dirpath, fn))
    return index


# ----------------------------------------------------------------------------------
# vendored extracts
# ----------------------------------------------------------------------------------

# A vendored extract (a copied upstream file kept inside our own docs, e.g. under
# docs/v100/_ref/) is marked by an HTML comment containing `vendored:` on its first
# non-blank line. Such files are skipped entirely: they are upstream's prose, not ours.
def is_vendored(lines: list[str]) -> bool:
    for line in lines:
        if line.strip():
            s = line.strip()
            return s.startswith("<!--") and "vendored:" in s
    return False


# ----------------------------------------------------------------------------------
# check 1 — relative link resolution
# ----------------------------------------------------------------------------------

# [text](target)  and  ![alt](target); reference-style definitions [ref]: target.
# The (?!\^) keeps footnote definitions ([^1]: …) out — their body is prose, not a link.
INLINE_LINK = re.compile(r"!?\[[^\]]*\]\(\s*(<[^>]*>|[^)\s]+)(?:\s+\"[^\"]*\")?\s*\)")
REF_DEF = re.compile(r"^ {0,3}\[(?!\^)[^\]]+\]:\s*(<[^>]*>|[^)\s]+)")
SCHEME = re.compile(r"^(?:[a-zA-Z][a-zA-Z0-9+.-]*:|//)")


def parse_target(raw: str) -> str:
    """Pull the path out of a link target, stripping <> wrappers, anchor, query."""
    raw = raw.strip()
    if raw.startswith("<") and ">" in raw:
        raw = raw[1:raw.index(">")]
    else:
        raw = raw.split()[0] if raw.split() else ""
    path = raw.split("#", 1)[0].split("?", 1)[0]
    return path.strip()


def link_iter(text: str):
    """Yield (lineno, raw_target, kind) for every markdown link in *text*."""
    for lineno, line in enumerate(text.splitlines(), 1):
        for m in INLINE_LINK.finditer(line):
            yield lineno, m.group(1), "inline"
        m = REF_DEF.match(line)
        if m:
            yield lineno, m.group(1), "refdef"


def resolves(target: str, md_dir: str, root: str) -> bool:
    if not target or SCHEME.match(target):
        return True  # absolute URL / mailto / etc. — not ours to resolve
    t = unquote(target)
    if t.startswith("#"):
        return True  # same-file anchor
    candidates = []
    if t.startswith("/"):
        candidates.append(os.path.join(root, t.lstrip("/")))
    else:
        candidates.append(os.path.normpath(os.path.join(md_dir, t)))
        candidates.append(os.path.normpath(os.path.join(root, t)))
    return any(os.path.exists(c) for c in candidates)


# ----------------------------------------------------------------------------------
# check 2 — narration candidates
# ----------------------------------------------------------------------------------

# Full list applies to headings; the distinctive subset also applies to body text
# ("as of"/"no longer" are too common in prose to flag outside a heading).
NARRATION_HEAD = re.compile(
    r"\b(previously|we thought|was dropped|were dropped|retracted|now fixed|"
    r"updated 20|changelog|as of|no longer|since then|originally|previously|"
    r"we (?:said|believed|assumed|wrong)|correction|revis(?:ed|ion))\b", re.I)
NARRATION_BODY = re.compile(
    r"\b(previously|we thought|was dropped|were dropped|retracted|now fixed|"
    r"changelog|we (?:said|believed|assumed|wrong)|correction)\b", re.I)
HEADING = re.compile(r"^#{1,6}\s")


# ----------------------------------------------------------------------------------
# check 3 — factual-claim support
# ----------------------------------------------------------------------------------

# Evidence tags actually used in this tree (plus any future ALL-CAPS bracket token).
# The (?!\() keeps a link/image whose text happens to look like a tag ([USB4](…)) from
# counting as an evidence tag; a real tag is never immediately followed by "(".
TAG = re.compile(r"\[[A-Z][A-Z0-9_-]{2,}\](?!\()")

UNITS = (r"Gi?B|Ti?B|Pi?B|GB|MB|KB|TB|PB|GHz|MHz|kHz|GT/s|Gbps|Mbps|kbps|"
         r"KB/s|MB/s|GB/s|GiB/s|MiB/s|ms|µs|us|ns|ps|mV|uV|kV|V|mA|uA|A|"
         r"kW|mW|W|Ah|mAh|ppm|dB|nm|µm|um|mm|cm|%|°C|bytes?|bits?|TDP|C|K|s|m")
NUM_UNIT = re.compile(r"\b\d+(?:[.,]\d+)?\s*(?:" + UNITS + r")\b", re.I)
# Explicit lane widths only — NOT \bx\d+\b, which would swallow the x86/x86_64
# architecture name. "×4" (U+00D7) is the other spelling these docs use.
LANE = re.compile(r"\bx(?:1|2|4|8|16|32)\b|×\d{1,2}")
DEV_ID = re.compile(r"\b[0-9a-fA-F]{4}:[0-9a-fA-F]{4}\b")  # 10de:1df0
HEXREG = re.compile(r"\b0x[0-9a-fA-F]+\b")          # 0x1800000000 / 0x08
FILELINE = re.compile(r"\.[A-Za-z]{1,6}:\d+")      # pci-sky1.c:123 / Alcor.dsc:326
BACKTICK_LINE = re.compile(r"`:\d+(?:-\d+)?`")     # `:73-74`
# A source cite that counts as [SOURCE] support but not as a real evidence tag:
# file:line, a path into reference/**, or a vendor device-tree source.
DT_SRC = re.compile(r"\.dtsi?\b")


def is_factual(line: str) -> bool:
    return bool(NUM_UNIT.search(line) or LANE.search(line) or DEV_ID.search(line)
                or HEXREG.search(line) or FILELINE.search(line)
                or BACKTICK_LINE.search(line))


def has_source_cite(block: str) -> bool:
    return bool(FILELINE.search(block) or "reference/" in block or DT_SRC.search(block))


def _snip(line: str) -> str:
    s = line.strip()
    return s if len(s) <= 110 else s[:107] + "..."


def segment_blocks(lines: list[str]):
    """Yield (start, end, kind) inclusive line indices for each prose block.

    Code fences are skipped entirely. A 'block' is what an evidence tag must live
    in: a heading, one table row, one list item (+ its indented continuations), or
    one paragraph run.
    """
    n = len(lines)
    i = 0
    while i < n:
        line = lines[i]
        s = line.strip()
        if s.startswith("```") or s.startswith("~~~"):
            fence = s[:3]
            i += 1
            while i < n and not lines[i].strip().startswith(fence):
                i += 1
            i += 1
            continue
        if s == "":
            i += 1
            continue
        if HEADING.match(line):
            yield (i, i, "heading")
            i += 1
            continue
        if s.startswith("|"):
            while i < n and lines[i].strip().startswith("|"):
                yield (i, i, "tablerow")
                i += 1
            continue
        m = re.match(r"^(\s*)([-*+]|\d+\.)\s+", line)
        if m:
            indent = len(m.group(1))
            j = i + 1
            while j < n:
                ls = lines[j]
                if ls.strip() == "":
                    break
                cur = len(ls) - len(ls.lstrip())
                if cur > indent:
                    j += 1
                else:
                    break
            yield (i, j - 1, "list")
            i = j
            continue
        j = i
        while (j < n and lines[j].strip() != ""
               and not HEADING.match(lines[j])
               and not lines[j].strip().startswith(("|", "```", "~~~"))
               and not re.match(r"^\s*([-*+]|\d+\.)\s+", lines[j])):
            j += 1
        yield (i, j - 1, "para")
        i = j


# ----------------------------------------------------------------------------------
# check 5 — ground-truth assertions (docs/ASSERTIONS.txt)
# ----------------------------------------------------------------------------------

# docs/ASSERTIONS.txt holds canonical hardware facts plus regexes for phrasings that
# contradict them. "@assert <id> :: <fact> :: read-by: <cmd>" declares a fact; one or
# more "@bad <id> :: <regex>" lines give the contradicting phrasings. A markdown line
# matching any @bad regex is a violation. "#" comments and blank lines are ignored.
def parse_assertions(path: str):
    if not os.path.exists(path):
        return []
    by_id: dict[str, dict] = {}
    order: list[str] = []
    with open(path, encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("@assert"):
                parts = [p.strip() for p in line[len("@assert"):].split("::")]
                aid = parts[0] if parts else ""
                if aid not in by_id:
                    by_id[aid] = {"fact": "", "readby": "", "bads": []}
                    order.append(aid)
                by_id[aid]["fact"] = parts[1] if len(parts) > 1 else ""
                by_id[aid]["readby"] = parts[2] if len(parts) > 2 else ""
            elif line.startswith("@bad"):
                parts = [p.strip() for p in line[len("@bad"):].split("::", 1)]
                aid = parts[0] if parts else ""
                pat = parts[1] if len(parts) > 1 else ""
                if aid not in by_id:
                    by_id[aid] = {"fact": "", "readby": "", "bads": []}
                    order.append(aid)
                if pat:
                    try:
                        by_id[aid]["bads"].append((pat, re.compile(pat)))
                    except re.error as exc:
                        print(f"WARNING  ASSERTIONS.txt: bad regex for {aid}: {pat!r} ({exc})")
    return [(aid, by_id[aid]) for aid in order]


def check_assertions(md_files, root, assertions):
    """(rel, lineno, assertion_id, pattern, line) for every markdown line that matches
    an @bad regex. Vendored files are skipped, same as every other check."""
    out = []
    if not assertions:
        return out
    for md in md_files:
        rel = os.path.relpath(md, root).replace(os.sep, "/")
        try:
            lines = open(md, encoding="utf-8", errors="replace").read().splitlines()
        except OSError:
            continue
        if is_vendored(lines):
            continue
        for lineno, line in enumerate(lines, 1):
            for aid, spec in assertions:
                for pat, rx in spec["bads"]:
                    if rx.search(line):
                        out.append((rel, lineno, aid, pat, line.strip()))
                        break
    return out


# ----------------------------------------------------------------------------------
# driver
# ----------------------------------------------------------------------------------

def main() -> int:
    # The repo is full of em-dashes, ×, ≈, °C; the Windows console default (cp1252)
    # cannot encode them. Force UTF-8 with replacement so a stray glyph never crashes
    # the run.
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except (AttributeError, ValueError):
            pass
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--root", default=".")
    ap.add_argument("--fix", action="store_true",
                    help="rewrite broken links whose basename has exactly one match; "
                         "refuse everything else")
    ap.add_argument("--no-tags", action="store_true", help="skip the support check")
    ap.add_argument("--no-narration", action="store_true", help="skip the narration check")
    ap.add_argument("--strict", action="store_true",
                    help="require a real [EVIDENCE] tag or evidence/** path; a bare "
                         "source cite no longer counts as support")
    ap.add_argument("--no-assertions", action="store_true",
                    help="skip the ground-truth assertion check (docs/ASSERTIONS.txt)")
    args = ap.parse_args()
    root = os.path.abspath(args.root)

    md_files = collect_markdown(root)
    all_files_index = collect_all_files(root)
    broken = []          # (relfile, lineno, target)
    narration = []       # (relfile, lineno, kind, text)
    findings = []        # (relfile, lineno, snippet, bucket)  bucket: cite-only|unsupported
    n_fully = n_cite = n_unsup = 0
    scanned = skipped_vendored = 0

    for md in md_files:
        rel = os.path.relpath(md, root).replace(os.sep, "/")
        try:
            text = open(md, encoding="utf-8", errors="replace").read()
        except OSError as exc:
            print(f"ERROR     {rel}: unreadable ({exc})")
            continue
        lines = text.splitlines()
        if is_vendored(lines):
            skipped_vendored += 1
            continue
        scanned += 1
        md_dir = os.path.dirname(md)

        # -- links -------------------------------------------------------------
        for lineno, raw, _kind in link_iter(text):
            target = parse_target(raw)
            if not target:
                continue
            if SCHEME.match(target):
                continue
            if not resolves(target, md_dir, root):
                broken.append((rel, lineno, raw.strip()))

        # -- narration ---------------------------------------------------------
        if not args.no_narration:
            for lineno, line in enumerate(lines, 1):
                if HEADING.match(line):
                    m = NARRATION_HEAD.search(line)
                    if m:
                        narration.append((rel, lineno, "heading", line.strip()))
                else:
                    m = NARRATION_BODY.search(line)
                    if m:
                        narration.append((rel, lineno, "body", line.strip()))

        # -- factual-claim support --------------------------------------------
        # One finding per *block* (bullet/paragraph/table-row) that carries factual
        # content, classified by what backs it: an explicit [EVIDENCE] tag or an
        # evidence/** path (fully tagged), a source cite only (cite-only), or neither
        # (unsupported). Reported at the block's first factual line.
        if not args.no_tags:
            for (start, end, kind) in segment_blocks(lines):
                if kind == "heading":
                    continue
                block_text = "\n".join(lines[start:end + 1])
                if not any(is_factual(lines[o]) for o in range(start, end + 1)):
                    continue
                if TAG.search(block_text) or "evidence/" in block_text:
                    n_fully += 1
                    continue
                if has_source_cite(block_text):
                    n_cite += 1
                    if args.strict:
                        off = next(o for o in range(start, end + 1) if is_factual(lines[o]))
                        findings.append((rel, off + 1, _snip(lines[off]), "cite-only"))
                    continue
                n_unsup += 1
                off = next(o for o in range(start, end + 1) if is_factual(lines[o]))
                findings.append((rel, off + 1, _snip(lines[off]), "unsupported"))

    # -- ground-truth assertions ---------------------------------------------
    assertions = [] if args.no_assertions else parse_assertions(
        os.path.join(root, "docs", "ASSERTIONS.txt"))
    violations = check_assertions(md_files, root, assertions)

    # -- report ---------------------------------------------------------------
    skip_note = f" (skipped {skipped_vendored} vendored)" if skipped_vendored else ""
    print(f"scanned {scanned} markdown files under {root}{skip_note}\n")

    print(f"== LINKS: {len(broken)} broken ==")
    for rel, lineno, target in broken:
        print(f"  BROKEN  {rel}:{lineno}  ->  {target}")

    if not args.no_narration:
        print(f"\n== NARRATION candidates: {len(narration)} (rewrite, do not auto-fix) ==")
        for rel, lineno, kind, text in narration:
            t = text if len(text) <= 90 else text[:87] + "..."
            print(f"  NARRATION[{kind}]  {rel}:{lineno}  {t}")

    if not args.no_tags:
        print(f"\n== SUPPORTED factual claims: fully-tagged={n_fully}  "
              f"cite-only={n_cite}  unsupported={n_unsup} ==")
        for rel, lineno, snippet, bucket in findings:
            print(f"  {bucket.upper():11s}  {rel}:{lineno}  {snippet}")

    if not args.no_assertions:
        print(f"\n== ASSERTIONS: {len(violations)} violation(s) ==")
        for rel, lineno, aid, pat, text in violations:
            t = text if len(text) <= 92 else text[:89] + "..."
            print(f"  VIOLATION[{aid}]  {rel}:{lineno}  {t}")
            print(f"              regex: {pat}")

    # -- fix ------------------------------------------------------------------
    fixed = refused = 0
    if args.fix:
        print("\n== FIX ==")
        # group broken links by file so we can rewrite each file once
        by_file: dict[str, list[tuple[int, str]]] = {}
        for rel, lineno, target in broken:
            by_file.setdefault(rel, []).append((lineno, target))
        for rel, items in by_file.items():
            path = os.path.join(root, rel.replace("/", os.sep))
            try:
                lines = open(path, encoding="utf-8").read().splitlines()
            except OSError:
                continue
            dirty = False
            for lineno, raw in items:
                target = parse_target(raw)
                base = os.path.basename(unquote(target))
                cands = all_files_index.get(base, [])
                if len(cands) == 1:
                    new_rel = os.path.relpath(cands[0], os.path.dirname(path))
                    new_rel = new_rel.replace(os.sep, "/")
                    idx = lineno - 1
                    if 0 <= idx < len(lines) and raw in lines[idx]:
                        lines[idx] = lines[idx].replace(raw, new_rel)
                        dirty = True
                        fixed += 1
                        print(f"  FIXED    {rel}:{lineno}  {target}  ->  {new_rel}")
                    else:
                        refused += 1
                        print(f"  REFUSED  {rel}:{lineno}  line changed under us")
                else:
                    refused += 1
                    why = "no match" if not cands else f"{len(cands)} matches (ambiguous)"
                    print(f"  REFUSED  {rel}:{lineno}  {target}  ({why})")
            if dirty:
                with open(path, "w", encoding="utf-8", newline="") as fh:
                    fh.write("\n".join(lines) + "\n")
        print(f"  fixed={fixed} refused={refused}")

    print(f"\nSUMMARY  broken_links={len(broken)}  narration={len(narration)}  "
          f"fully_tagged={n_fully}  cite_only={n_cite}  unsupported={n_unsup}  "
          f"assertion_violations={len(violations)}")
    return 1 if (broken or violations) else 0


if __name__ == "__main__":
    sys.exit(main())