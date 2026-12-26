#!/usr/bin/env python3
"""Apply or probe the CIX patch series against a kernel tree, in the order that works.

Why this exists: the patch order is not cosmetic. Measured on the board against
/usr/src/cix-linux-main/patches-6.18 (105 patches) with `git am --3way`, glob/lex order
applies 103/105, while `sort -V` applies 94/105 — and the version sort is what breaks the
Sky1 PCIe host series (0031 add-cix-vendor-pci-driver, 0032 cix-fix-sky1-cix-vendor-pcie-driver,
0035 fix-clk-under-ACPI, 0039 add-PCI_SKY1_HOST_CIX) plus four display/audio patches, because
a version sort moves the five-digit `00063` patch and its neighbours between the four-digit
ones. The three ad-hoc shell scripts this replaces (`/usr/src/apply{,-series,3}.sh`) differed
only in that order, which is precisely how the wrong answer gets shipped. Order is a named
constant here, defaulting to the measured-good one.

Usage (on the board, as root):
    cix-patch-series.py --tree /usr/src/linux-6.18.71 --patches /usr/src/cix-linux-main/patches-6.18
    cix-patch-series.py --tree ... --patches ... --mode probe      # no change to the shipped tree
    cix-patch-series.py --tree ... --patches ... --mode apply      # only on a fresh base commit
    cix-patch-series.py --tree ... --patches ... --order version   # reproduce the broken run

probe (default) creates a detached `git worktree` from the tree's ROOT commit, applies the whole
series there, reports, and removes it — the shipped tree is never touched, so the result is
re-checkable at any time. apply refuses unless the tree is clean and sits on the root commit,
because applying onto a tree that already carries the series (or the msr1 follow-up commits)
measures nothing and can strand an `am` in progress.

The two patches that fail under every order are backports of cores that 6.18 already carries
(`00063-reset-backport-fwnode-based-reset-core-from-v7.1`, `0017-gpio-add-acpi-support-to-cadence-driver`);
they are reported, not silently skipped, and docs/platform/kernel-upgrade.md sec.10 records why.
"""

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

GIT_ID = ["-c", "user.email=lead@msr1", "-c", "user.name=lead"]
AM_ARGS = ["am", "--3way", "--whitespace=nowarn"]
ORDERS = ("glob", "version")


def run(args, cwd=None):
    """Return (rc, combined output). Never shells out: no quoting bugs on patch filenames."""
    p = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, encoding="utf-8", errors="replace")
    return p.returncode, (p.stdout or "")


def order_patches(paths, order):
    """glob == the measured-good order (byte-lexicographic on the basename, as a shell glob
    expands it); version == `sort -V`, kept only so the failure is reproducible."""
    if order == "version":
        # Natural-number sort: split the leading run of digits so 63 < 1000.
        def key(p):
            m = re.match(r"^(\d+)", os.path.basename(p))
            n = int(m.group(1)) if m else -1
            return (n, os.path.basename(p))
        return sorted(paths, key=key)
    return sorted(paths, key=os.path.basename)


def root_commit(tree):
    rc, out = run(["git", "rev-list", "--max-parents=0", "HEAD"], cwd=tree)
    if rc != 0:
        sys.exit("error: %s is not a git tree (%s)" % (tree, out.strip()[-200:]))
    return out.split()[-1]


def series(tree, patches, order):
    """Apply every patch with `git am --3way`; a failure aborts that patch only and is recorded."""
    ok, bad = [], []
    for p in patches:
        base = os.path.basename(p)
        rc, out = run(["git"] + GIT_ID + AM_ARGS + [p], cwd=tree)
        if rc == 0:
            ok.append(base)
            continue
        run(["git"] + GIT_ID + ["am", "--abort"], cwd=tree)
        why = [l.strip() for l in out.splitlines()
               if re.match(r"^(error|fatal):", l.strip())]
        bad.append((base, why[0][:150] if why else out.strip().splitlines()[-1][:150]))
    return ok, bad


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--tree", required=True, help="kernel tree (git checkout of the vanilla base)")
    ap.add_argument("--patches", required=True, help="directory of .patch files")
    ap.add_argument("--order", choices=ORDERS, default="glob",
                    help="patch order; 'glob' is the measured-good default, 'version' reproduces "
                         "the run that loses the Sky1 PCIe host patches")
    ap.add_argument("--mode", choices=("probe", "apply"), default="probe")
    ap.add_argument("--keep-worktree", action="store_true",
                    help="probe only: leave the worktree in place for inspection")
    a = ap.parse_args()

    tree = os.path.abspath(a.tree)
    if not os.path.isdir(os.path.join(tree, ".git")):
        sys.exit("error: no .git in %s" % tree)
    patches = [os.path.abspath(os.path.join(a.patches, f))
               for f in os.listdir(a.patches) if f.endswith(".patch")]
    if not patches:
        sys.exit("error: no .patch files in %s (empty dir? wrong path?)" % a.patches)
    patches = order_patches(patches, a.order)
    base = root_commit(tree)

    if a.mode == "apply":
        rc, out = run(["git", "status", "--porcelain"], cwd=tree)
        if out.strip():
            sys.exit("error: tree is dirty (%d paths); apply wants a clean base"
                     % len(out.splitlines()))
        rc, head = run(["git", "rev-parse", "HEAD"], cwd=tree)
        if head.strip() != base:
            sys.exit("error: HEAD is not the root commit — this tree already carries work.\n"
                     "       Use --mode probe to measure the series without touching it.")
        target, wt = tree, None
    else:
        wt = tempfile.mkdtemp(prefix="cix-series-probe-", dir=os.path.dirname(tree))
        target = os.path.join(wt, "wt")
        rc, out = run(["git", "worktree", "add", "--detach", target, base], cwd=tree)
        if rc != 0:
            sys.exit("error: cannot create probe worktree: %s" % out.strip()[-300:])

    try:
        ok, bad = series(target, patches, a.order)
        rc, head = run(["git", "rev-parse", "--short", "HEAD"], cwd=target)
        print("order=%s  patches=%d  applied=%d  failed=%d  tip=%s"
              % (a.order, len(patches), len(ok), len(bad), head.strip()))
        for name, why in bad:
            print("FAIL  %-72s %s" % (name, why))
        rc, missing = run(["git", "log", "--oneline", base + "..HEAD"], cwd=target)
        print("committed on top of base: %d" % len([l for l in missing.splitlines() if l.strip()]))
        if wt and not a.keep_worktree:
            run(["git", "worktree", "remove", "--force", target], cwd=tree)
            shutil.rmtree(wt, ignore_errors=True)
        else:
            print("worktree left at %s" % target)
        return 1 if bad else 0
    finally:
        if a.mode == "probe":
            run(["git", "worktree", "prune"], cwd=tree)


if __name__ == "__main__":
    sys.exit(main())
