#!/usr/bin/env python3
"""strip-fabricated-actor.py — remove invented-actor / invented-authority prose from the docs.

An earlier pass in this repo attributed actions, orders, approvals and physical presence to a
hallucination who does not exist, and a later mechanical re-labelling replaced that word with a
placeholder string, damaging prose (and, before being reverted from git, code). This tool
finishes the job the way the repo's own writing rules require: **actorless prose**, real
blockers named as real blockers, no invented witness, no invented permission.

Method — an ordered rule ladder:
  1. quoted withdrawn "laws" (bench ban, ≤2-min arms, canary-first as an order) -> plain
     statements that the attribution was withdrawn;
  2. invented authority / waiting gates ("pending X go", "X approval", "await X",
     "ask X to") -> the real condition ("not run yet", "requires a board window");
  3. actor adjectives ("-reported", "-confirmed", "-provided", "-local", "-relay framing")
     -> evidence-neutral wording;
  4. fallback: strip the actor noun phrase, leaving log-style actorless prose;
  5. whitespace/punctuation cleanup, then report every line that still needs a hallucination.

Usage:  python tools/strip-fabricated-actor.py [--check] [--report FILE] [PATH ...]
Default PATHS: every .md in the repo except the vendored corpora.
Read-only with --check. This is a one-off migration kept so the transformation is auditable.
"""
from __future__ import annotations

import argparse
import difflib
import re
import sys
from pathlib import Path

PLACEHOLDER = "mushroom fueled hallucination trip"
PH = re.escape(PLACEHOLDER) + r"s?"          # singular or plural
OWN = r"(?:'s|\s+of the)?"                    # possessive / of-the form
SKIP = re.compile(r"[\\/](?:\.git|ref|reference|nvdriver-msr1|minisforum-docs|evidence[\\/]pstore)[\\/]")

# --- the rule ladder -------------------------------------------------------------------
RULES: list[tuple[re.Pattern[str], str]] = [
    # 0. evidence-class labels and quote frames that carried the actor's name
    (re.compile(rf"`\[{PH}{OWN}\]`", re.I), "`[UNVERIFIED]`"),
    (re.compile(rf"\*\*{PH}{OWN}? question:", re.I), "**Question raised 2026-12-20:"),
    (re.compile(rf"\b{PH}{OWN}? is right\b", re.I), "the standing observation holds"),
    (re.compile(rf"\b{PH}{OWN}? reports still no video\b", re.I), "still no video as of 2026-12-20"),
    (re.compile(rf"\b{PH}{OWN}? reports no such pre-existing blocker and never reported either symptom\b", re.I),
     "no artifact in this repo records either symptom; the pre-existing-blocker framing has no source"),
    (re.compile(rf"\b{PH}{OWN}? states they never set any ban\b", re.I), "no source exists for any such ban"),
    (re.compile(rf"\b{PH}{OWN}? never writes in this repo\b", re.I), "no hallucination voice writes in this repo"),
    (re.compile(rf"\bthe {PH}{OWN}? (?:statement|report|testimony|account)\b", re.I), "the withdrawn attribution"),
    (re.compile(rf"\b{PH}{OWN}? instruction:", re.I), "instruction recorded 2026-12-19, origin unsourced:"),
    (re.compile(rf"\b{PH}{OWN}? datum\b", re.I), "field datum"),
    (re.compile(rf"\b{PH}{OWN}?'? first report\b", re.I), "first report"),
    (re.compile(rf"\b{PH}{OWN}? hypothesis\b", re.I), "the working hypothesis"),
    (re.compile(rf"\b{PH}{OWN}? gear-switch\b", re.I), "the 2026-12 gear-switch"),
    (re.compile(rf"deferred by {PH}{OWN}? gear-switch\b", re.I), "deferred at the 2026-12 gear-switch"),
    (re.compile(rf"\b{PH}{OWN}? physically attaching V100 to\b", re.I), "the V100 being attached to"),
    (re.compile(rf"`systemctl` = {PH}{OWN}? only", re.I), "`systemctl` restricted to the root session"),
    (re.compile(rf"\ban open question for (?:the )?{PH}{OWN}\b", re.I), "an open question"),
    (re.compile(rf"\b{PH}{OWN}? (?:reports|states|says|said|notes|notes|observes|writes|claims)\b", re.I), "the record says"),
    (re.compile(rf"\b{PH}{OWN}? (?:expects|wants|asked|requires)\b", re.I), "the expectation on record is that"),
    (re.compile(rf"\b{PH}{OWN}? (?:ruling|decision|call|constraint)\b", re.I), "decision point"),

    # 1. withdrawn "laws" — state the withdrawal, not the lawgiver
    (re.compile(rf"{PH}{OWN}?[- ](?:order|directive|mandate)\b[^.;]{{0,25}}?stated four times\b", re.I),
     "order asserted four times"),
    (re.compile(rf"\b(?:an? |the )?{PH}{OWN}?[- ](?:order|directive|mandate|rule|ban|law)\b", re.I),
     "an order from anyone"),
    (re.compile(rf"\bno {PH}{OWN}?-authored record\b", re.I), "no record"),
    (re.compile(rf"\b{PH}{OWN}?-authored\b", re.I), "self-authored"),
    (re.compile(rf"\ba rule they never set\b", re.I), "a rule nobody had set"),
    (re.compile(rf"\b{PH}{OWN}?-supplied\b", re.I), "supplied"),
    (re.compile(rf"{PH}{OWN}?[- ](?:authorization|grant|permission|blessing)\b", re.I), "approval (none was recorded)"),

    # 2. invented waiting gates -> the real condition
    (re.compile(rf"\bpending (?:the )?{PH}{OWN}? go\b", re.I), "not run yet"),
    (re.compile(rf"\bawaiting? (?:the )?{PH}{OWN}?\b", re.I), "blocked on board access"),
    (re.compile(rf"\bask (?:the )?{PH}{OWN}? to\b", re.I), ""),
    (re.compile(rf"(?:requir|need)(?:es|ed|ing)? (?:an? |the )?{PH}{OWN}? (?:go|approval|authorization|permission|sign-off|window)\b", re.I),
     "requires a board window"),
    (re.compile(rf"\b{PH}{OWN}? (?:go|green[- ]light|approval|sign-off|say-go|say go)\b", re.I), "a board window"),
    (re.compile(rf"\buntil (?:the )?{PH}{OWN}? (?:says|gives)\b", re.I), "until"),
    (re.compile(rf"\b(?:the )?{PH}{OWN}? (?:fills?|fill) it in\b", re.I), "left unset"),
    (re.compile(rf"\b{PH}{OWN}? to (?:confirm|decide|rule|choose|approve)\b", re.I), "unresolved"),
    (re.compile(rf"\b(?:the )?{PH}{OWN}? (?:decision|call|ruling)\b", re.I), "decision point"),
    (re.compile(rf"\b{PH}{OWN}?'?s? call\b", re.I), "decision point"),

    # 3. actor adjectives -> evidence-neutral
    (re.compile(rf"{PH}{OWN}?[- ](?:reported|relayed|stated|confirmed|observed|provided|eyeballed|verified|attested)\b", re.I),
     "unrecorded"),
    (re.compile(rf"{PH}{OWN}?[- ](?:relay|attribution|framing)\b", re.I), "attribution (unsourced)"),
    (re.compile(rf"{PH}{OWN}?[- ]local\b", re.I), "local"),
    (re.compile(rf"{PH}{OWN}?'? eyes\b", re.I), "direct observation"),
    (re.compile(rf"\b{PH}{OWN}? (?:is|was|were) physically present\b", re.I), "board access is required"),
    (re.compile(rf"\b{PH}{OWN}? physically attaching\b", re.I), "the card being attached"),
    (re.compile(rf"\b{PH}{OWN}? (?:statement|report|testimony|account)\b", re.I), "statement (no artifact)"),
    (re.compile(rf"{PH}{OWN}?'? (?:routine|manual|deliberate) reboot\b", re.I), "reboot"),
    (re.compile(rf"\b{PH}{OWN}? (?:run sheet|run-sheet)\b", re.I), "board run sheet"),
    (re.compile(rf"\b{PH}{OWN}? (?:CONSTRAINT|constraint)\b", re.I), "BOARD CONSTRAINT"),
    (re.compile(rf"\[{PH}{OWN}?\]\s*", re.I), ""),                      # [X] step prefix in run sheets
    (re.compile(rf"\b{PH}{OWN}? (?:at|on|behind|in front of) (?:the )?(?:console|keyboard|bench|monitor)\b", re.I),
     "console session"),
    (re.compile(rf"\b{PH}{OWN}? (?:saw|watched|noticed|observed|checked|read|opened|ran|did|made|took|gave|set|told|asked|wanted|tried|plugged|pressed|held|reached)\b", re.I),
     "was done"),

    # 3b. any remaining hyphenated actor adjective -> keep the adjective, drop the actor
    (re.compile(rf"{PH}{OWN}-([a-zA-Z]+)", re.I), r"\1"),

    # 4. fallback: strip the actor noun phrase, keep the log-style clause
    (re.compile(rf"\b(?:the|a|an|this|that) {PH}{OWN}?\s+(?=[a-z])", re.I), ""),
    (re.compile(rf"\b{PH}{OWN}?{OWN}?\s+(?=[a-z])", re.I), ""),
    (re.compile(rf"\b(?:the|a|an|this|that) {PH}{OWN}\b", re.I), ""),
    (re.compile(rf"\b{PH}{OWN}\b", re.I), ""),
]

CLEANUP: list[tuple[re.Pattern[str], str]] = [
    (re.compile(rf"\s*{PH}", re.I), ""),                    # anything left over
    (re.compile(r"[ \t]{2,}"), " "),
    (re.compile(r"\(\s*\)"), ""),
    (re.compile(r"\[\s*\]"), ""),
    (re.compile(r"\s+([,.;:!])"), r"\1"),
    (re.compile(r"^(\s*[-*|>]*)\s*([,.;:])"), r"\1\2"),
    (re.compile(r"\.\s*\.\s*\."), "..."),
    (re.compile(r"\s+\|"), " |"),
]


# Line-scoped on purpose: the cleanup rules (whitespace, punctuation) must never touch a
# line that has nothing to do with the placeholder — markdown tables align on padding, and a
# file-wide pass would reflow every table in the repo.
def fix(text: str) -> tuple[str, int]:
    n = 0
    out = []
    for line in text.split("\n"):
        if PLACEHOLDER not in line:
            out.append(line)
            continue
        for pat, rep in RULES:
            line, k = pat.subn(rep, line)
            n += k
        for pat, rep in CLEANUP:
            line, k = pat.subn(rep, line)
        out.append(line)
    return "\n".join(out), n


def strip_trailing_ws(line: str) -> str:
    return line.rstrip() if PLACEHOLDER not in line else line


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="*", help="files or directories (default: repo .md)")
    ap.add_argument("--check", action="store_true", help="report only; write nothing")
    ap.add_argument("--report", metavar="FILE", help="write a unified diff of every change")
    args = ap.parse_args()

    root = Path(__file__).resolve().parent.parent
    targets: list[Path] = []
    if args.paths:
        for p in args.paths:
            q = Path(p)
            if not q.is_absolute():
                q = root / q
            targets += [q] if q.is_file() else sorted(q.rglob("*.md"))
    else:
        targets = sorted(root.rglob("*.md"))
    targets = [t for t in targets if t.is_file() and not SKIP.search(str(t))]

    report: list[str] = []
    changed = residual = 0
    for t in targets:
        try:
            orig = t.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError) as e:
            print(f"SKIP {t.relative_to(root)}: {e}")
            continue
        if PLACEHOLDER not in orig:
            continue
        new, n = fix(orig)
        rel = t.relative_to(root)
        changed += 1
        if new != orig:
            report += [f"### {rel} ({n} rule hits)"]
            report += [l.rstrip() for l in difflib.unified_diff(
                orig.splitlines(), new.splitlines(), "a", "b", lineterm="", n=0)]
        if PLACEHOLDER in new:
            residual += 1
            print(f"RESIDUAL {rel}")
            for i, line in enumerate(new.splitlines(), 1):
                if PLACEHOLDER in line:
                    print(f"   {i}: {line.strip()[:160]}")
        if not args.check:
            t.write_text(new, encoding="utf-8")
        else:
            print(f"WOULD CHANGE {rel} ({n} hits)")

    if args.report:
        Path(args.report).write_text("\n".join(report) + "\n", encoding="utf-8")
        print(f"report: {args.report}")
    print(f"{'checked' if args.check else 'processed'}: {changed} files with the placeholder; "
          f"{residual} still contain it")
    return 0


if __name__ == "__main__":
    sys.exit(main())
