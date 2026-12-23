#!/usr/bin/env python3
"""The only interface to MS-R1 boot state. One CLI, one verb per action, run on the board.

  status                 read everything and print it (never writes)
  stage    --variant V   build/V.dtb -> ESP, with collision guard + backup + manifest check
  probe    [--tag T]     arm the one-shot chain with a PRODUCTION payload: proves the chain
  arm      --variant V   arm the one-shot chain with V's tree (requires stage)
  boot-check --variant V prove from the running kernel which blob booted
  promote  --variant V   make V the standing default (refuses unless V is running now)
  disarm                 remove startup.nsh/ONESHOT.CFG, delete BootNext
  revert                 default -> 0, drop [TEST] entries, disarm

The one-shot chain is: efibootmgr BootNext -> active UEFI Shell entry -> ESP startup.nsh ->
BOOTAA64.EFI --configfile=GRUB/ONESHOT.CFG. BootNext is consumed by the firmware, so a hung
or dead tree cannot loop: the next power cycle is an ordinary boot of entry 0. GRUB.CFG is
never edited to test a tree, so an experiment cannot damage the recovery path.

Rules this implements, all measured the hard way on this board:
  * A tool's own success text is not evidence: every write is read back and compared.
  * set default is only ever pointed at an entry this board has booted successfully.
  * SKY1-MSR1.DTB and SKY1-EVB-PROBE.DTB are boot files of the SAFE/RESCUE and NORMAL
    entries; no build may overwrite a device tree a foreign entry references.
  * SAFE.MANIFEST must verify before and after any ESP write, or everything is restored.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys

ESP_DEV = "/dev/nvme0n1p1"
ESP = "/mnt/esp"
CFG = ESP + "/GRUB/GRUB.CFG"
ONESHOT_CFG = ESP + "/GRUB/ONESHOT.CFG"
STARTUP = ESP + "/startup.nsh"
GRUB_EFI = r"EFI\BOOT\BOOTAA64.EFI"
# The config that was live before a one-shot armed. GRUB loads GRUB.CFG, so a one-shot is a file
# swap, and this is what makes it undoable from the UEFI Shell without an OS.
PROD_KEEP = ESP + "/GRUB/GRUB.PROD"
BUILD = "build"
VARIANTS = ("identity", "cache", "opp-capped", "full")
# Files a menu entry boots that are not ours. Never written, never removed.
PROTECTED = {"SKY1-MSR1.DTB": "booted by SAFE and RESCUE",
             "SKY1-EVB-PROBE.DTB": "booted by NORMAL and VERBOSE"}
PROMOTE_ID_FILE = "/proc/device-tree/msr1-dtb-id"

BACKUP = {}
# Set only when THIS invocation wrote BootNext. NVRAM is outside restore()'s reach, and a stale
# BootNext means the next power cycle walks into an unfinished one-shot, so it is cleared
# explicitly on any failure.
ARMED_NEXT = None


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")


def run(cmd, check=True):
    p = subprocess.run(cmd, shell=isinstance(cmd, str), capture_output=True, text=True)
    if check and p.returncode != 0:
        # Through fail(), not sys.exit(). By the time arm() reaches `efibootmgr -n` there are ESP
        # writes to undo and possibly a BootNext to clear; exiting here skipped the rollback.
        fail("command failed: %s -> %s" % (cmd, (p.stderr or p.stdout).strip()[:300]))
    return (p.stdout or "").strip()


def fail(msg):
    disarm_bootnext()
    restore()
    sys.exit("FAIL: %s  (rolled back)" % msg)


def remember(path):
    if path in BACKUP:
        return
    BACKUP[path] = open(path, "rb").read() if os.path.exists(path) else None


def restore():
    for path in reversed(list(BACKUP)):
        data = BACKUP.pop(path)
        try:
            if data is None:
                if os.path.exists(path):
                    os.remove(path)
            else:
                with open(path, "wb") as f:
                    f.write(data)
                    f.flush()
                    os.fsync(f.fileno())
        except OSError as e:
            print("WARN  could not restore %s: %s" % (path, e))


MD5 = lambda p: hashlib.md5(open(p, "rb").read()).hexdigest()
# Resolved relative to this script, not to the caller's cwd, because the staleness check compares
# the master an artifact was derived from against the master on disk right now.
MASTER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "dtb", "sky1-msr1.dts")


def master_stamp(variant):
    """Master md5 recorded at derive time (derive.py writes it into build/<variant>.report).
    Without this, editing the master and then running arm is invisible: the board-operation targets
    have no make prerequisites, so nothing re-derives and the stale tree rides on a green marker."""
    p = os.path.join(BUILD, variant + ".report")
    m = re.search(r"master_md5=([0-9a-f]+)", open(p).read()) if os.path.exists(p) else None
    return m.group(1) if m else None


def refuse_stale(variant):
    cur, was = MD5(MASTER), master_stamp(variant)
    # derive.py records only 8 hex digits (the same 8 it embeds in the dtb_id), so the comparison
    # has to be a prefix test. Full-32-vs-truncated-8 made this true on every single run: promote
    # refused unconditionally, with a message printing two IDENTICAL 8-char prefixes.
    if was and not cur.startswith(was):
        sys.exit("STALE: %s was derived from master %s but the master on disk is %s. "
                 "Run: make %s" % (variant, was, cur[:len(was)], variant))


class Esp:
    """Mounts the ESP only if needed; unmounts only if it mounted it."""

    def __enter__(self):
        self.did = False
        run("mkdir -p %s" % ESP)
        if not os.path.ismount(ESP):
            run("mount %s %s" % (ESP_DEV, ESP))
            self.did = True
        probe = ESP + "/.msr1-rw"
        try:
            open(probe, "w").close()
            os.remove(probe)
        except OSError:
            self.close()
            sys.exit("FAIL: ESP is read-only; refusing to continue")
        return self

    def close(self):
        if self.did:
            run("sync", check=False)
            run("umount %s" % ESP, check=False)

    def __exit__(self, *exc):
        self.close()


def read_cfg():
    if not os.path.exists(CFG):
        sys.exit("FAIL: no %s" % CFG)
    return open(CFG, encoding="utf-8", errors="surrogateescape").read()


def write_cfg(text):
    remember(CFG)
    shutil.copy2(CFG, CFG + ".bak-" + now())
    with open(CFG, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())


# GRUB's header syntax is `menuentry [options] TITLE [menuentry_id_option] {`, and the options
# (--class, --id, --unrestricted, --hotkey) may sit before or after the title. An entry this
# pattern cannot see is an entry the count guard cannot count and revert cannot remove, so the
# block is matched loosely and the title is taken as the first quoted string on the header line.
ENTRY_RE = re.compile(r"(?ms)^menuentry\b[^\n]*\{.*?^\}")
TITLE_RE = re.compile(r"""["']([^"']*)["']""")


def entries(text):
    out = []
    for m in ENTRY_RE.finditer(text):
        head = m.group(0).split("{", 1)[0]
        t = TITLE_RE.search(head)
        out.append((t.group(1) if t else head.strip(), m.start(), m.end(), m.group(0)))
    return out


def prologue(text):
    """Everything before the first real entry block. Anchored on the entry pattern, not on
    text.find("menuentry "): this config carries a prose header, and if that prose ever contains
    the phrase "menuentry " the naive form truncates there and silently loses the set lines
    (default, timeout, rootpart, baseargs, initrdname) between the prose and the first entry."""
    m = ENTRY_RE.search(text)
    return text[:m.start()] if m else text


def set_line(text, key, value):
    new, n = re.subn(r"(?m)^set %s=.*$" % key, "set %s=%s" % (key, value), text)
    if n == 0:
        new = text.rstrip("\n") + "\nset %s=%s\n" % (key, value)
    return new


def read_default(text):
    m = re.search(r"(?m)^set default=(\S+)$", text)
    return m.group(1) if m else None


def manifest_check():
    if not os.path.exists(ESP + "/SAFE.MANIFEST"):
        return "no SAFE.MANIFEST"
    p = subprocess.run("cd %s && sha256sum -c SAFE.MANIFEST" % ESP, shell=True,
                       capture_output=True, text=True)
    return "OK" if p.returncode == 0 else "BROKEN: " + (p.stdout or "").strip()[:200]


def entry_references(text):
    """{dtb filename: [entry titles]}"""
    out = {}
    for title, _, _, body in entries(text):
        m = re.search(r"devicetree\s+/(\S+)", body)
        if m:
            out.setdefault(m.group(1).upper(), []).append(title.strip())
    return out


def esp_name(variant):
    return "SKY1-MSR1-%s.DTB" % variant.upper()


def boot_cmdline_marker(tag):
    return "msr1.oneshot=%s" % tag


def running_id():
    try:
        return open(PROMOTE_ID_FILE, "rb").read().split(b"\0")[0].decode()
    except OSError:
        return None


def marker_path(name, suffix):
    return os.path.join(BUILD, "%s.%s" % (name, suffix))


def read_marker(name, suffix):
    p = marker_path(name, suffix)
    if not os.path.exists(p):
        return None
    try:
        return json.load(open(p))
    except ValueError:
        return {"raw": open(p).read().strip()}


def require_gate(variant):
    if not os.path.exists(marker_path(variant, "gate")):
        sys.exit("BLOCKED: %s has not passed the gate. Run: make %s" % (variant, variant))
    dtb = os.path.join(BUILD, variant + ".dtb")
    if not os.path.exists(dtb):
        sys.exit("BLOCKED: no artifact at %s" % dtb)
    return dtb


def artifact_id(variant):
    p = os.path.join(BUILD, variant + ".id")
    return open(p).read().strip() if os.path.exists(p) else None


# ---------------------------------------------------------------- build an entry body
# Set from --panic by main(). None means the command line gets no panic= at all, and that is the
# default on purpose. panic=N does two damaging things at once here: it wipes a console that would
# otherwise show the oops or lockup, and the reset it triggers is PSCI SYSTEM_RESET with no DRAM
# preserved, so pstore/ramoops captures nothing either. The persisted sysctls still panic once
# userspace is running - readable early, automatic late - which is the ordering we want.
_PANIC = None


def build_entry(template_body, title, dtb_file, marker, extra=""):
    """Derive a boot stanza from the NORMAL entry so it inherits whatever this board's
    bootloader actually needs (root, initrd, console args). Only the device tree and the proof
    marker change; a panic timeout appears only when --panic asked for it."""
    body = template_body
    if dtb_file is None:
        pass  # probe: keep the entry's own device tree, so the payload is production
    elif re.search(r"(?m)^\s*devicetree\s+", body):
        body = re.sub(r"(?m)^\s*devicetree\s+\S+\s*$", "\tdevicetree /%s" % dtb_file, body)
    elif re.search(r"(?m)^\s*initrd\s+\S+\s*$", body):
        body = re.sub(r"(?m)^(\s*initrd\s+\S+\s*$)", r"\1\n\tdevicetree /%s" % dtb_file, body)
    else:
        # Silently omitting the devicetree is the one way an arm can report success and then boot
        # something other than the tree that was staged and gated.
        fail("the normal entry has neither a `devicetree` nor an `initrd` line to anchor after: "
             "the variant device tree (%s) could not be placed, so arming would boot the wrong "
             "tree" % dtb_file)

    def add_args(m):
        parts = [p for p in (("panic=%s" % _PANIC) if _PANIC else "", marker, extra) if p]
        args = " " + " ".join(parts)
        line = m.group(0)
        if line.rstrip().endswith("\\"):
            # Do NOT append a newline: re.sub leaves the file's own newline in place, so adding one
            # here inserts a blank line inside a line continuation, and GRUB treats that as the end
            # of the command - silently orphaning every argument on the following line.
            return line.rstrip()[:-1].rstrip() + args + " \\"
        return line.rstrip() + args

    body = re.sub(r"(?m)^\s*linux.*$", add_args, body, count=1)
    body = re.sub(r"(?m)^menuentry '[^']*'", "menuentry '%s'" % title, body, count=1)
    return body


def oneshot_text(cfg, entry_body, timeout="0"):
    head = set_line(set_line(prologue(cfg), "default", "0"), "timeout", timeout)
    return head.rstrip("\n") + "\n\n" + entry_body + "\n"


# ---------------------------------------------------------------- one-shot chain
def shell_entry():
    run("mount -t efivarfs efivarfs /sys/firmware/efi/efivars", check=False)
    out = run("efibootmgr -v", check=False)
    for line in out.splitlines():
        m = re.match(r"^(Boot[0-9A-F]{4})\*.*UEFI Shell", line)
        if m:
            return m.group(1)
    return None


def bootnext():
    m = re.search(r"^BootNext:\s*([0-9A-F]{4})", run("efibootmgr", check=False), re.M)
    return m.group(1) if m else None


def write_oneshot(cfg, entry_body):
    remember(ONESHOT_CFG)
    os.makedirs(ESP + "/GRUB", exist_ok=True)
    with open(ONESHOT_CFG, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(oneshot_text(cfg, entry_body))
        f.flush()
        os.fsync(f.fileno())


def write_startup(tag, cfg_arg):
    remember(STARTUP)
    # The EFI Shell parser is NOT cmd.exe. A single-line `if not exist X copy Y` is a parse error
    # there ("no matching endif", measured 2026-12-23) and the interpreter aborts the WHOLE script
    # before executing any line, so BootNext was consumed and nothing was swapped. Two consequences
    # are encoded here: the script uses no `if` at all, and shell_script_check() below refuses to
    # emit one. Snapshotting unconditionally is also strictly better than `if not exist` - this line
    # runs before the swap in the same script, so GRUB.PROD always holds the pre-swap config.
    # Measured 2026-12-23: BOOTAA64.EFI is a GRUB core image with an EMBEDDED configuration, and
    # such an image ignores command-line arguments. `BOOTAA64.EFI --configfile=...` therefore
    # silently boots the standing default: BootNext did fire (BootCurrent=0003), startup.nsh did
    # run, and the kernel cmdline was still entry 4's. cfg_arg is kept in the signature for the
    # callers but is deliberately not passed - the one-shot must swap the file GRUB loads.
    # GRUB.PROD is written before the swap so the UEFI Shell can always undo it by hand:
    #     FS0:  copy \GRUB\GRUB.PROD \GRUB\GRUB.CFG
    text = ("@echo off\r\n"
            "echo MSR1 one-shot %s\r\n"
            "FS0:\r\n"
            "copy \\GRUB\\GRUB.CFG \\GRUB\\GRUB.PROD\r\n"
            "copy \\GRUB\\ONESHOT.CFG \\GRUB\\GRUB.CFG\r\n"
            "%s\r\n"
            "copy \\GRUB\\GRUB.PROD \\GRUB\\GRUB.CFG\r\n"
            "reset -cold\r\n"
            "reset\r\n" % (tag, GRUB_EFI))
    shell_script_check(text)
    return _write_startup_text(text)


def _write_startup_text(text):
    with open(STARTUP, "w", newline="") as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())
    return text


def shell_script_check(text):
    """Refuse a startup.nsh the EFI Shell will not parse, instead of discovering it from a console."""
    lines = [l.strip() for l in text.replace("\r\n", "\n").split("\n") if l.strip()]
    opens = sum(1 for l in lines if l.lower().startswith("if "))
    closes = sum(1 for l in lines if l.lower() == "endif")
    if opens != closes:
        fail("startup.nsh would not parse in the EFI Shell: %d `if` vs %d `endif`" % (opens, closes))
    for l in lines:
        if l.lower().startswith("if ") and not l.lower().endswith(" then"):
            fail("startup.nsh `if` needs a standalone `then` for the EFI Shell: %r" % l)
    for i, l in enumerate(lines):
        low = l.lower()
        if low.startswith("fs0:") and len(l) > 4 and not low.startswith("fs0:\\"):
            fail("startup.nsh drive line should be bare `FS0:` with the path in the next command"
                 " (found %r at line %d)" % (l, i + 1))
    with open(STARTUP, "w", newline="") as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())
    return text


def disarm_bootnext():
    global ARMED_NEXT
    if not ARMED_NEXT:
        return
    run("efibootmgr -B", check=False)
    left = bootnext()
    print("DISARMED BootNext%s" % ("" if not left else
                                   " - STILL SET (%s): clear it before rebooting" % left))
    ARMED_NEXT = None


def arm_common(cfg, entry_body, tag, cfg_arg):
    global ARMED_NEXT
    before = entries(cfg)
    default_before = read_default(cfg)
    # Refuse before writing anything if someone else's one-shot is already pending: arming twice
    # would silently overwrite it and a failure would then clear a BootNext we did not set.
    pending = bootnext()
    if pending:
        sys.exit("BLOCKED: BootNext already armed (%s). Run: make disarm" % pending)
    write_oneshot(cfg, entry_body)
    want_startup = write_startup(tag, cfg_arg)
    # Snapshot the live config first: without it a swapped GRUB.CFG is only recoverable by editing
    # FAT from another machine.
    remember(PROD_KEEP)
    with open(PROD_KEEP, "w", newline="") as f:
        f.write(cfg)
        f.flush()
        os.fsync(f.fileno())
    if open(PROD_KEEP, newline="").read() != cfg:
        fail("GRUB.PROD does not read back byte-identical")

    got = open(ONESHOT_CFG, encoding="utf-8", errors="surrogateescape").read()
    if got != oneshot_text(cfg, entry_body):
        fail("ONESHOT.CFG does not read back byte-identical")
    if open(STARTUP, newline="").read() != want_startup:
        fail("startup.nsh does not read back byte-identical")
    print("WROTE   %s (%d B)  %s (%d B)" % (ONESHOT_CFG, len(got), STARTUP, os.path.getsize(STARTUP)))

    num = shell_entry()
    if not num:
        fail("no active UEFI Shell boot entry to one-shot into")
    # shell_entry() yields 'Boot0003'; `efibootmgr -n` takes only the bare hex digits, and
    # bootnext() parses back the bare form, so comparing either string form to num would abort
    # on a successful write (measured: "Invalid BootNext valueBoot0003").
    want = num[-4:]
    ARMED_NEXT = want  # before the call: if efibootmgr writes BootNext and then exits non-zero,
    run("efibootmgr -n %s" % want)  # fail() still has to disarm something this run did set
    got_next = bootnext()
    if got_next != want:
        fail("BootNext reads %r, expected %s" % (got_next, want))

    now_cfg = read_cfg()
    if len(entries(now_cfg)) != len(before):
        fail("GRUB.CFG entry count changed during arming")
    if read_default(now_cfg) != default_before:
        fail("GRUB.CFG default changed during arming")
    print("ARMED   BootNext=%s (UEFI Shell) consumed on use; GRUB.CFG untouched (default=%s)"
          % (got_next, default_before))
    print("        GRUB.PROD=%d B (the config this swap replaces)" % os.path.getsize(PROD_KEEP))
    print("NEXT    reboot once, then from Linux run: make disarm   # restores GRUB.PROD -> GRUB.CFG")
    print("RECOVER if that boot never reaches Linux: UEFI Shell (Boot0003, or the SHELL menu entry),"
          " then  FS0:  copy \\GRUB\\GRUB.PROD \\GRUB\\GRUB.CFG")
    return num


# ---------------------------------------------------------------- verbs
def cmd_stage(a):
    dtb = require_gate(a.variant)
    # The board-operation targets have no make prerequisites, so nothing re-derives when the master
    # changes; the stale artifact would be staged with a green gate marker on top of it.
    refuse_stale(a.variant)
    want_id, esp_file = artifact_id(a.variant), esp_name(a.variant)
    if esp_file in PROTECTED:
        fail("%s is a recovery boot file" % esp_file)
    with Esp():
        cfg = read_cfg()
        refs = entry_references(cfg)
        foreign = [t for t in refs.get(esp_file, []) if "[TEST]" not in t and "MSR1" not in t]
        if foreign:
            fail("%s is referenced by foreign entry %s - refusing to overwrite" % (esp_file, foreign))
        if manifest_check().startswith("BROKEN"):
            fail("SAFE.MANIFEST does not verify before any write: %s" % manifest_check())

        remember(os.path.join(ESP, esp_file))
        if os.path.exists(os.path.join(ESP, esp_file)):
            shutil.copy2(os.path.join(ESP, esp_file), os.path.join(ESP, esp_file + ".bak-" + now()))
        shutil.copy2(dtb, os.path.join(ESP, esp_file))
        if MD5(dtb) != MD5(os.path.join(ESP, esp_file)):
            fail("ESP copy md5 differs from build artifact")

        chk = manifest_check()
        if chk.startswith("BROKEN"):
            fail("SAFE.MANIFEST broken by the write: %s" % chk)
        os.makedirs(BUILD, exist_ok=True)
        json.dump({"variant": a.variant, "esp": esp_file, "md5": MD5(dtb), "id": want_id,
                   "ts": now()}, open(marker_path(a.variant, "staged"), "w"), indent=1)
        print("STAGED  %s -> %s (%s)  manifest: %s" % (dtb, esp_file, MD5(dtb)[:12], chk))


def cmd_probe(a):
    tag = a.tag or "probe-" + now()
    with Esp():
        cfg = read_cfg()
        tpl = entries(cfg)
        if not tpl:
            fail("no menu entries found")
        body = build_entry(tpl[0][3], "0  [PROBE] one-shot chain proof", None, boot_cmdline_marker(tag))
        arm_common(cfg, body, tag, a.cfg_arg)


def cmd_arm(a):
    staged = read_marker(a.variant, "staged")
    if not isinstance(staged, dict):
        sys.exit("BLOCKED: %s is not staged. Run: make stage-%s" % (a.variant, a.variant))
    want_id = artifact_id(a.variant)
    if staged.get("id") != want_id:
        sys.exit("BLOCKED: staged %s but the artifact is now %s - rebuild and re-stage"
                 % (staged.get("id"), want_id))
    # That comparison is stale-vs-stale: editing the master and re-running make arm-<v> leaves both
    # sides holding the old id, so BootNext gets set against a tree not derived from the current
    # master. arm is deliberately not file-driven (BootNext is consumed on use), which is exactly
    # why this check belongs in the tool rather than in make prerequisites.
    refuse_stale(a.variant)
    with Esp():
        cfg = read_cfg()
        tpl = entries(cfg)
        body = build_entry(tpl[0][3], "0  [TEST] %s" % a.variant,
                           staged["esp"], boot_cmdline_marker(want_id))
        arm_common(cfg, body, want_id, a.cfg_arg)


def cmd_boot_check(a):
    want = artifact_id(a.variant)
    if not want:
        # Comparisons against "" would all be vacuously true and certify a tree this command never
        # looked at - which is exactly what fed promote's None == None hole.
        sys.exit("BLOCKED: no %s/%s.id - run: make check-%s" % (BUILD, a.variant, a.variant))
    cmd = open("/proc/cmdline").read()
    rid = running_id()
    tag = re.search(boot_cmdline_marker(r"(\S+)"), cmd)
    ok = True
    print("cmdline marker  : %s" % (tag.group(1) if tag else "ABSENT"))
    print("device-tree id  : %s" % (rid or "ABSENT (production tree has no stamp)"))
    print("expected id     : %s" % want)
    if rid != want:
        print("MISMATCH        : the running kernel did not boot %s" % want)
        ok = False
    if tag and tag.group(1) != want and not tag.group(1).startswith("probe"):
        print("MISMATCH        : cmdline says %s" % tag.group(1))
        ok = False
    if getattr(a, "fdt_diff", False):
        run("dtc -I dtb -O dts /sys/firmware/fdt -o %s/running.dts" % BUILD, check=False)
        out = run("python3 tools/msr1-dt-diff.py %s/running.dts %s/%s.dts" % (BUILD, BUILD, a.variant),
                  check=False)
        lines = [l for l in out.splitlines() if l.strip()]
        print("fdt diff        : %s" % (lines[0][:200] if lines else "identical"))
    os.makedirs(BUILD, exist_ok=True)
    json.dump({"variant": a.variant, "id": rid, "ok": ok, "cmdline": cmd.strip(), "ts": now()},
              open(marker_path(a.variant, "booted"), "w"), indent=1)
    print(("BOOT-OK   " if ok else "BOOT-BAD  ") + a.variant)
    sys.exit(0 if ok else 1)


def cmd_promote(a):
    booted = read_marker(a.variant, "booted")
    if not booted or not booted.get("ok"):
        sys.exit("BLOCKED: %s is not boot-verified. Run: make boot-check-%s" % (a.variant, a.variant))
    want = artifact_id(a.variant)
    rid = running_id()
    # `not want` first: a never-built variant has id None and a production kernel reports id None,
    # and `None != None` is False - so the old guard promoted a tree that had never been built.
    if not want or rid != want:
        sys.exit("BLOCKED: refusing to promote. Running tree is %r, artifact is %r. This is the "
                 "rule that costs a recovery boot when broken: default must be an entry this "
                 "board has booted successfully." % (rid, want))
    esp_file = esp_name(a.variant)
    with Esp():
        if not os.path.exists(os.path.join(ESP, esp_file)):
            sys.exit("BLOCKED: %s is not on the ESP; promoting would make an unbootable default. "
                     "Run: make stage-%s" % (esp_file, a.variant))
        refuse_stale(a.variant)
        cfg = read_cfg()
        before = entries(cfg)
        title = "MSR1 %s (%s)" % (a.variant, want)
        if any(title in t for t, _, _, _ in before):
            sys.exit("BLOCKED: entry %r already exists; revert first" % title)
        body = build_entry(before[0][3], title, esp_file, boot_cmdline_marker(want))
        write_cfg(cfg.rstrip("\n") + "\n\n" + body + "\n")
        cfg2 = read_cfg()
        after = entries(cfg2)
        idx = [i for i, (t, _, _, _) in enumerate(after) if title in t]
        if len(idx) != 1:
            fail("entry not uniquely present after write")
        if len(after) != len(before) + 1:
            fail("entry count changed by %d, expected +1" % (len(after) - len(before)))
        set_idx = idx[0]
        write_cfg(set_line(cfg2, "default", str(set_idx)))
        cfg3 = read_cfg()
        if read_default(cfg3) != str(set_idx):
            fail("default did not stick")
        if manifest_check().startswith("BROKEN"):
            fail("SAFE.MANIFEST broken")
        json.dump({"variant": a.variant, "index": set_idx, "id": want, "ts": now()},
                  open(marker_path(a.variant, "promoted"), "w"), indent=1)
        print("PROMOTED  default=%d -> %r  (%d entries, manifest %s)"
              % (set_idx, title, len(entries(cfg3)), manifest_check()))


def cmd_disarm(a):
    with Esp():
        # A one-shot boot leaves GRUB.CFG == ONESHOT.CFG. Restoring the snapshot is the revert, and
        # it is the only way back that does not depend on the tree that just booted being sane.
        if os.path.exists(PROD_KEEP):
            keep = open(PROD_KEEP, newline="").read()
            write_cfg(keep)
            os.remove(PROD_KEEP)
            print("RESTORED  %s -> %s (default=%s)" % (PROD_KEEP, CFG, read_default(read_cfg())))
        for p in (STARTUP, ONESHOT_CFG):
            if os.path.exists(p):
                remember(p)
                os.remove(p)
                print("REMOVED %s" % p)
        out = run("efibootmgr", check=False)
        if re.search(r"^BootNext:", out, re.M):
            run("efibootmgr -B", check=False)
            print("BootNext: %s" % (bootnext() or "cleared"))
        else:
            print("BootNext: none set")


def cmd_revert(a):
    cmd_disarm(a)
    with Esp():
        cfg = read_cfg()
        before = entries(cfg)
        test = [t for t, _, _, _ in before if "[TEST]" in t or "[PROBE]" in t]
        # Remove right-to-left first: the recorded offsets stay valid for the remaining,
        # earlier slices. Applying set_line first would shift every offset and corrupt the file.
        text = cfg
        for title, s, e, body in reversed(before):
            if "[TEST]" in title or "[PROBE]" in title:
                text = text[:s] + text[e:]
        text = set_line(text, "default", "0")
        text = re.sub(r"\n{3,}", "\n\n", text)
        write_cfg(text)
        cfg2 = read_cfg()
        after = entries(cfg2)
        if read_default(cfg2) != "0":
            fail("default is not 0 after revert")
        if len(after) > len(before):
            fail("entry count grew during revert")
        if manifest_check().startswith("BROKEN"):
            fail("SAFE.MANIFEST broken")
        print("REVERTED default=0; dropped %d test entries (%d -> %d); manifest %s"
              % (len(test), len(before), len(after), manifest_check()))


def cmd_status(a):
    print("MS-R1 device-tree status                                  %s" % now())
    print("\nPIPELINE  (a marker exists only if that stage completed successfully)")
    print("  %-11s %-7s %-4s %-5s %-7s %-7s %-9s %s"
          % ("variant", "derived", "dtc", "gate", "staged", "booted", "promoted", "id"))
    for v in VARIANTS:
        row = ["yes" if os.path.exists(marker_path(v, s)) else "-"
               for s in ("dts", "dtb", "gate", "staged", "booted", "promoted")]
        print("  %-11s %-7s %-4s %-5s %-7s %-7s %-9s %s"
              % (v, row[0], row[1], row[2], row[3], row[4], row[5], artifact_id(v) or "-"))

    print("\nBOARD")
    # Did the one-shot actually take? A tree from this pipeline embeds its own id, so an empty
    # reading here means the running kernel is on somebody else's DTB - the exact state that made a
    # failed S1 look like a healthy boot.
    running = ""
    if os.path.exists(PROMOTE_ID_FILE):
        running = open(PROMOTE_ID_FILE, "rb").read().split(b"\0")[0].decode("ascii", "replace")
    print("  running   : %s" % (running or
          "(no msr1-dtb-id -> vendor tree; a staged tree of ours would identify itself)"))
    did = False
    if not os.path.ismount(ESP):
        run("mkdir -p %s" % ESP)
        run("mount %s %s" % (ESP_DEV, ESP), check=False)
        did = os.path.ismount(ESP)
    try:
        if not os.path.exists(CFG):
            print("  grub      : %s not found (ESP not mounted?)" % CFG)
        else:
            cfg = read_cfg()
            ent = entries(cfg)
            titles = [t.strip() for t, _, _, _ in ent]
            print("  grub      : %d entries, default=%s -> %r"
                  % (len(ent), read_default(cfg),
                     titles[int(read_default(cfg))] if (read_default(cfg) or "").isdigit()
                     and int(read_default(cfg)) < len(titles) else "?"))
            print("              recovery entries: %s"
                  % ", ".join(t for t in titles if t.startswith(("0", "1", "3"))))
            print("              ours: %d test/probe entr%s"
                  % (sum(1 for t in titles if "[TEST]" in t or "[PROBE]" in t),
                     "y" if sum(1 for t in titles if "[TEST]" in t or "[PROBE]" in t) == 1 else "ies"))
            ours = {esp_name(v): v for v in VARIANTS}
            refs = entry_references(cfg)
            for fname in sorted(f for f in os.listdir(ESP)
                                if f.upper().startswith("SKY1") and f.upper().endswith(".DTB")):
                upper = fname.upper()
                who = PROTECTED.get(upper) or ("staged: " + ours[upper] if upper in ours else "orphan")
                booters = len(refs.get(upper, []))
                print("              %-26s md5=%-12s %-9s referenced by %d entr%s  (%s)"
                      % (fname, MD5(os.path.join(ESP, fname))[:12],
                         "PROTECTED" if upper in PROTECTED else "ours" if upper in ours else "?",
                         booters, "y" if booters == 1 else "ies", who))
            print("  manifest  : %s" % manifest_check())
        print("  one-shot  : startup.nsh=%-5s ONESHOT.CFG=%-5s BootNext=%-6s shell=%s"
              % (os.path.exists(STARTUP), os.path.exists(ONESHOT_CFG), bootnext() or "-",
                 shell_entry() or "-"))
    finally:
        if did:
            run("umount %s" % ESP, check=False)

    rid = running_id()
    print("\nRUNNING KERNEL")
    print("  dtb-id    : %s" % (rid or "none - this is a pre-stamp (production) tree"))
    print("  cmdline   : %s" % open("/proc/cmdline").read().strip()[:160])
    print("  boot      : /sys/firmware/efi/fw_platform=%s" % os.path.exists("/sys/firmware/efi"))


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name, doc in (("stage", "build/V.dtb -> ESP (requires the gate)"),
                      ("arm", "one-shot boot V via BootNext (requires stage)"),
                      ("promote", "make V the standing default (requires V running now)"),
                      ("boot-check", "prove from the running kernel what booted")):
        p = sub.add_parser(name, help=doc)
        p.add_argument("--variant", required=True, choices=VARIANTS)
        p.add_argument("--cfg-arg", default="(hd0,gpt1)/GRUB/ONESHOT.CFG",
                       help="GRUB device path of the one-shot config")
        p.add_argument("--panic", default=None, metavar="N",
                       help="add panic=N to the kernel command line; by default NO panic= is "
                            "written, so a hang stays readable on the console")
        if name == "boot-check":
            p.add_argument("--fdt-diff", action="store_true",
                           help="also semantic-diff the running fdt against the artifact")
    s = sub.add_parser("probe", help="arm one-shot with a production payload")
    s.add_argument("--tag", default=None)
    s.add_argument("--cfg-arg", default="(hd0,gpt1)/GRUB/ONESHOT.CFG")
    s.add_argument("--panic", default=None, metavar="N",
                   help="add panic=N to the kernel command line (off by default: keep the console)")
    s = sub.add_parser("disarm", help="remove startup.nsh/ONESHOT.CFG and BootNext")
    s = sub.add_parser("revert", help="default=0, drop test entries, disarm")
    sub.add_parser("status", help="print all state")
    a = ap.parse_args()
    global _PANIC
    _PANIC = getattr(a, "panic", None)
    {"stage": cmd_stage, "probe": cmd_probe, "arm": cmd_arm, "boot-check": cmd_boot_check,
     "promote": cmd_promote, "disarm": cmd_disarm, "revert": cmd_revert,
     "status": cmd_status}[a.cmd](a)


if __name__ == "__main__":
    main()
