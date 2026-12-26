#!/usr/bin/env python3
"""Assert the MS-R1 required kernel symbols survived a configure. No build, no root, no network.

    python3 tools/kconfig-check.py --fragment patches/msr1/config-6.18/6.18-required.fragment \
                                   --tree /usr/src/linux-6.18.71 \
                                   --config /boot/config-6.18.71-msr1+

Why this exists. Those symbols are set by hand on a tree whose base was copied from an older kernel's
/boot/config (docs/platform/kernel-upgrade.md sec.10.2), and `make olddefconfig` drops an assignment
for any symbol that has no prompt and no selecting symbol. It does not warn about that: it is silence,
and the symptom is a device that simply never appears. The USB Wi-Fi investigation's whole first
chapter was discovering after the fact that `CONFIG_RTW88_USB` "is not set ... exactly as the config
says" (docs/platform/wifi-usb.md sec.1) - weeks of a dongle doing nothing, and the same trap applies
to `CONFIG_OF_OVERLAY`, without which every device-tree iteration costs a boot. This turns that into
an exit code.

Three verdicts, because they are three different failures and only one of them is a value:

  OK        the config carries the required value.
  MISMATCH  the symbol is present with a different value: a defconfig reset it, or a `y`/`m` choice
            changed. Compare against the fragment, which is the tracked intent.
  ABSENT    the name appears nowhere in that file - neither `CONFIG_X=v` nor `# CONFIG_X is not set`.
            That is not a reset, it is a name this tree has never heard of, and the usual cause is a
            typo: `CONFIG_RTW_8822BU` (rtw89's spelling) is accepted by `scripts/config`, removed by
            `olddefconfig`, and leaves a config that reads as enabled while the radio stays dead.
            When a --tree is given, ABSENT says which it was by looking for the name in the tree's
            Kconfig files: "defined nowhere" (typo / wrong tree) versus "defined but not reached"
            (its Kconfig path is not enabled).

`--tree` is also how you check the build tree you are about to compile; `--config` is how you check a
kernel already installed or running, which is the same question asked of different evidence.
"""

import argparse
import os
import re
import sys
import tempfile

FRAG_RE = re.compile(r"^CONFIG_([A-Za-z0-9_]+)=(.*)$")
CFG_SET_RE = re.compile(r"^CONFIG_([A-Za-z0-9_]+)=(.*)$")
CFG_NOT_RE = re.compile(r"^#\s*CONFIG_([A-Za-z0-9_]+) is not set\s*$")

# Pruned from the Kconfig search: no Kconfig file of interest lives in them, and they are where the
# file count of a kernel tree actually is.
PRUNE = {".git", "Documentation", "samples", "tests"}


def unquote(v):
    v = v.strip()
    if len(v) >= 2 and v[0] == '"' and v[-1] == '"':
        return v[1:-1]
    return v


def read_fragment(path):
    """{SYMBOL: required_value}; `# CONFIG_X is not set` is a requirement of 'n'."""
    want, order = {}, []
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            m = FRAG_RE.match(line)
            if m:
                want[m.group(1)] = unquote(m.group(2))
                order.append(m.group(1))
                continue
            m = CFG_NOT_RE.match(line)
            if m:
                want[m.group(1)] = "n"
                order.append(m.group(1))
    return want, order


def read_config(path):
    """{SYMBOL: value} where an explicit `is not set` is recorded as 'n'."""
    got = {}
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            m = CFG_SET_RE.match(line)
            if m:
                got[m.group(1)] = unquote(m.group(2))
                continue
            m = CFG_NOT_RE.match(line)
            if m:
                got[m.group(1)] = "n"
    return got


def kconfig_names_tree(tree):
    """The set of CONFIG_ symbols DEFINED by this tree's Kconfig files.

    Bounded deliberately: only files named Kconfig* are opened, the heavy directories are pruned,
    and this runs only when something is ABSENT - the common case costs nothing.
    """
    names = set()
    sym = re.compile(r"^\s*config\s+([A-Za-z0-9_]+)", re.M)
    for root, dirs, files in os.walk(tree):
        dirs[:] = [d for d in dirs if d not in PRUNE]
        for f in files:
            if f != "Kconfig" and not f.startswith("Kconfig.") and not f.endswith(".Kconfig"):
                continue
            try:
                with open(os.path.join(root, f), encoding="utf-8", errors="replace") as fh:
                    text = fh.read()
            except OSError:
                continue
            for m in sym.finditer(text):
                names.add(m.group(1))
    return names


def check(want, order, cfg_path, tree_defined):
    """Returns (rows, bad). One row per required symbol."""
    got = read_config(cfg_path)
    rows, bad = [], 0
    for name in order:
        req = want[name]
        if name in got:
            ok = got[name] == req
            rows.append((ok, "%-28s want %-6s got %-6s" % (name, req, got[name])))
            bad += 0 if ok else 1
            continue
        why = "ABSENT - name is not in this config at all"
        if tree_defined is not None:
            why += "; symbol " + ("IS defined by this tree, so its Kconfig path is not enabled"
                                 if name in tree_defined else "is defined NOWHERE in this tree: typo or wrong tree")
        rows.append((False, "%-28s want %-6s %s" % (name, req, why)))
        bad += 1
    return rows, bad


def main(argv=None):
    ap = argparse.ArgumentParser(description="assert required kernel config symbols")
    ap.add_argument("--fragment", help="tracked fragment of required symbols")
    ap.add_argument("--tree", help="kernel build tree (checks its .config, and resolves ABSENT)")
    ap.add_argument("--config", action="append", default=[],
                    help="a .config or /boot/config-* to check; repeatable")
    ap.add_argument("--no-kconfig-search", action="store_true",
                    help="do not walk the tree's Kconfig files to explain an ABSENT symbol")
    ap.add_argument("--selftest", action="store_true", help=argparse.SUPPRESS)
    a = ap.parse_args(argv)

    if a.selftest:
        return selftest()
    if not a.fragment or (not a.tree and not a.config):
        ap.error("need --fragment and at least one of --tree / --config")

    want, order = read_fragment(a.fragment)
    if not want:
        print("FRAGMENT: %s parsed to zero symbols - that is not a check" % a.fragment)
        return 2

    targets = list(a.config)
    if a.tree:
        inner = os.path.join(a.tree, ".config")
        if os.path.isfile(inner):
            targets.insert(0, inner)
        elif not targets:
            print("TREE: %s has no .config - it has never been configured, so there is nothing to "
                  "check" % a.tree)
            return 2
        else:
            # Worth saying out loud: a build tree with no .config is a tree that has never been
            # configured, which is exactly the state in which the required symbols cannot be there.
            print("NOTE: %s has no .config; used here only to resolve ABSENT symbols." % a.tree)

    tree_defined = None
    total_bad = 0
    for cfg_path in targets:
        rows, bad = check(want, order, cfg_path, tree_defined)
        print("== %s" % cfg_path)
        for ok, line in rows:
            print("  %s %s" % ("OK      " if ok else "FAIL    ", line))
        if bad and a.tree and not a.no_kconfig_search and tree_defined is None:
            # Only now pay for the walk, and only once, then re-print the ABSENT rows explained.
            tree_defined = kconfig_names_tree(a.tree)
            rows2, bad = check(want, order, cfg_path, tree_defined)
            print("  (re-checking the %d failure(s) against %d symbols this tree defines)"
                  % (bad, len(tree_defined)))
            for ok, line in rows2:
                if not ok:
                    print("    %s" % line)
        total_bad += bad
        print("  -> %s" % ("all %d required symbols present as specified" % len(order) if not bad
                           else "%d of %d NOT as required" % (bad, len(order))))

    print("-" * 62)
    if total_bad:
        print("KCONFIG: FAIL (%d problem(s) across %d config(s))" % (total_bad, len(targets)))
        return 1
    print("KCONFIG: PASS (%d symbols x %d config(s))" % (len(order), len(targets)))
    return 0


def selftest():
    """The checker must fail the three ways the real failure happens, not just pass the good case."""
    bad = 0
    with tempfile.TemporaryDirectory() as tmp:
        tree = os.path.join(tmp, "linux")
        os.makedirs(os.path.join(tree, "drivers", "net", "wireless", "realtek", "rtw88"))
        with open(os.path.join(tree, "drivers", "net", "wireless", "realtek", "rtw88", "Kconfig"),
                  "w", encoding="utf-8") as fh:
            fh.write("config RTW88_USB\n\tbool\nconfig RTW88_8822BU\n\ttristate\n")
        frag = os.path.join(tmp, "f.fragment")
        with open(frag, "w", encoding="utf-8") as fh:
            fh.write("CONFIG_OF_OVERLAY=y\nCONFIG_RTW88_USB=m\nCONFIG_RTW88_8822BU=m\n")
        # The typo fragment is the failure this tool exists for: rtw89's `rtw_` spelling in place of
        # rtw88's `rtw88_`. It is valid to write, and this tree defines no such symbol.
        frag_typo = os.path.join(tmp, "f-typo.fragment")
        with open(frag_typo, "w", encoding="utf-8") as fh:
            fh.write("CONFIG_OF_OVERLAY=y\nCONFIG_RTW88_USB=m\nCONFIG_RTW88_8822BU=m\n"
                     "CONFIG_RTW_8822BU=m\n")

        cases = [
            # label, fragment, config body, expected rc
            ("all carried", "CONFIG_OF_OVERLAY=y\nCONFIG_RTW88_USB=m\nCONFIG_RTW88_8822BU=m\n", 0),
            ("defconfig reset one", "CONFIG_OF_OVERLAY=y\n# CONFIG_RTW88_USB is not set\n"
                                    "CONFIG_RTW88_8822BU=m\n", 1),
            ("wrong choice", "CONFIG_OF_OVERLAY=y\nCONFIG_RTW88_USB=y\nCONFIG_RTW88_8822BU=m\n", 1),
            ("transport dropped by base config", "CONFIG_OF_OVERLAY=y\nCONFIG_RTW88_8822BU=m\n", 1),
            ("typo'd symbol, good config", "CONFIG_OF_OVERLAY=y\nCONFIG_RTW88_USB=m\n"
                                           "CONFIG_RTW88_8822BU=m\n", 1),
        ]
        for label, body, want_rc in cases:
            f = frag_typo if label.startswith("typo'd") else frag
            cfg = os.path.join(tmp, "c.config")
            with open(cfg, "w", encoding="utf-8") as fh:
                fh.write(body)
            rc = main(["--fragment", f, "--config", cfg, "--tree", tree])
            ok = rc == want_rc
            bad += 0 if ok else 1
            print("%s selftest %-26s rc=%d want=%d\n" % ("ok  " if ok else "BAD ", label, rc, want_rc))
    print("SELFTEST %s" % ("OK" if not bad else "FAILURES: %d" % bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
