#!/usr/bin/env python3
"""MS-R1 DT fix: enable real HDA audio path, disable phantom EVB nodes.

Runs on the board against a decompiled SKY1-EVB-NICFIX DTB (/tmp/rt.dts).

WARNING (root cause of the 2026-12-22 audio5 panic, do not regress):
  /tmp/rt.dts MUST be a decompile of the last-known-good DTB binary
  (dtc -I dtb -O dts <known-good.dtb>), NOT `dtc -I fs /proc/device-tree`.
  The fs decompile cannot represent top-level /memreserve/ reservations, so
  any DTB rebuilt from it silently frees reserved memory (0x80000000+0x6000000
  here) to the kernel -> early panic, no journal, no pstore. The audio-fix5
  DTB died exactly this way; NICFIX-r2.dtb is the corrected rebuild.
Changes (all evidence-backed, see docs/platform/audio-msr1.md):
  1. ipb-hda@070c0000: compatible "cix,sky1-ipbloq-hda" (matches the
     snd-hda-cix-ipbloq driver of_match; vendor DTB said "ipbloq,hda" which
     binds nothing), status okay, drop depop-mute-gpios (points at the
     phantom EC gpio expander; driver uses gpiod_get_optional -> NULL ok).
  2. sound (cix,sky1-sound-card): disabled. The I2S codec links it binds
     (RT5682/ALC5682, ALC1019, DP/BT audio) are EVB hardware; the MS-R1
     jack is the HDA codec. Keeping it enabled defers the card forever.
  3. Phantom i2c clients on dead buses disabled: i2c-hid-dev@68 + codec@1a
     (i2c-2: nothing ACKs), ec@76 + children (i2c-6: no EC on MS-R1; power
     is PMIC-based per block diagram), rts5453@30/@31 on i2c-1 (real PD
     chips are on i2c-7), wlan-poweren fixed regulator (no consumers left
     after the legit nicfix removed wlan-en-supply; wifi works without it).
"""
import re
import sys

SRC = "/tmp/rt.dts"

with open(SRC, "r") as f:
    lines = f.read().split("\n")


def find_block(name_re, lo=0, hi=None):
    hi = len(lines) if hi is None else hi
    pat = re.compile(name_re)
    for i in range(lo, hi):
        if pat.search(lines[i]):
            # walk to matching close brace at same indent
            indent = len(lines[i]) - len(lines[i].lstrip())
            depth = 0
            for j in range(i, hi):
                depth += lines[j].count("{") - lines[j].count("}")
                if depth == 0 and j > i:
                    return i, j
                if depth == 0 and j == i and "{" not in lines[i]:
                    return i, i
            return i, hi
    return None


def set_status(lo, hi, want):
    for j in range(lo, hi + 1):
        if re.search(r'status\s*=\s*"', lines[j]):
            lines[j] = re.sub(r'"(okay|disabled)"', '"%s"' % want, lines[j])
            return True
    lines.insert(lo + 1, "\t\t\tstatus = \"%s\";" % want)
    return True


changes = []

# 1. ipb-hda@070c0000
b = find_block(r"ipb-hda@070c0000\s*\{")
assert b, "ipb-hda node not found"
lo, hi = b
for j in range(lo, hi):
    if "compatible = \"ipbloq,hda\"" in lines[j]:
        lines[j] = lines[j].replace(
            "compatible = \"ipbloq,hda\"",
            "compatible = \"cix,sky1-ipbloq-hda\", \"ipbloq,hda\"")
        changes.append("ipb-hda compatible")
for j in range(lo, hi):
    if "depop-mute-gpios" in lines[j]:
        lines.pop(j)
        changes.append("ipb-hda depop-mute-gpios removed")
        break
set_status(lo, hi, "okay")
changes.append("ipb-hda status okay")
assert any("cix,sky1-ipbloq-hda" in l for l in lines[lo:hi]), "compatible rewrite failed"

# 2. sound node -> disabled
b = find_block(r"^\tsound \{")
assert b, "sound node not found"
lo, hi = b
set_status(lo, hi, "disabled")
changes.append("sound card node disabled")

# 3. phantom i2c clients
for name in (r"i2c-hid-dev@68", r"codec@1a", r"ec@76"):
    b = find_block(name + r"\s*\{")
    assert b, name + " not found"
    set_status(b[0], b[1], "disabled")
    changes.append(name + " disabled")

# 4. rts5453@30/@31 only inside i2c@04020000 (bus 1); bus-7 copies stay okay
b = find_block(r"i2c@04020000\s*\{")
assert b, "i2c@04020000 not found"
bus_lo, bus_hi = b
for name in (r"rts5453@30", r"rts5453@31"):
    bb = find_block(name + r"\s*\{", bus_lo, bus_hi)
    assert bb, name + " (bus1) not found"
    set_status(bb[0], bb[1], "disabled")
    changes.append(name + " (bus1) disabled")

# 5. wlan-poweren fixed regulator
b = find_block(r"wlan-poweren\s*\{")
assert b, "wlan-poweren not found"
set_status(b[0], b[1], "disabled")
changes.append("wlan-poweren disabled")

with open("/tmp/rt-fixed.dts", "w") as f:
    f.write("\n".join(lines))
print("CHANGES: " + "; ".join(changes))
