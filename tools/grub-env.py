#!/usr/bin/env python3
"""Read and write a GRUB environment block (the 1024-byte `grubenv`) that GRUB really accepts.

Why this exists: the MS-R1 ESP carries no `grubenv` at all, and this GRUB build contains **no
built-in `next_entry`** (measured: `strings -a EFI/BOOT/BOOTAA64.EFI | grep -c next_entry` = 0,
while `load_env`, `save_env`, `list_env` and the block signature are each present once). So a
one-shot boot is only possible when GRUB.CFG explicitly loads and clears the variable — see
`tools/boot/GRUB.CFG.oneshot` and docs/platform/recovery-runbook.md Rung 1. This tool writes the
block; the config block reads it.

FORMAT — the exact bytes GRUB parses (`grub-core/lib/envblk.c`, `include/grub/lib/envblk.h`):

    * exactly 1024 bytes (the size `grub-editenv create` writes; envblk.c itself accepts any
      file >= 26 bytes, so match the convention rather than the minimum)
    * bytes 0..24  : `# GRUB Environment Block\n`  -- 25 bytes, leading "# ", TRAILING LF
    * bytes 25..   : one `name=value\n` record per variable, **LF-separated, no NULs anywhere**
    * remainder    : `#` (0x23) padding, because grub_envblk_set() finds free space by scanning
                     back over `#`
    * escaping inside a value: `\\` -> `\\\\`, literal LF -> `\\` + LF
    * **there is no checksum field.** `grub_envblk_open()` performs exactly two checks: size >= 26
      and memcmp(buf, signature, 25). Anything else -> GRUB_ERR_BAD_FILE_TYPE ("invalid environment
      block") and every variable in the file is ignored.

This file previously used `MAGIC = b"GRUB Environment Block\\x00"` with NUL-separated records. That
is not the format: the first byte alone differs (`G` vs `#`), so `grub_envblk_open` rejected every
block this tool wrote and `next_entry` steered nothing, silently. If a `grubenv` on the ESP starts
with `GRUB Environment Block` it is one of those dead files; `show` reports the signature it found.

    grub-env.py show    --path ESP/GRUB/grubenv
    grub-env.py verify  --path ESP/GRUB/grubenv          # re-parse + hexdump the head
    grub-env.py create  --path ...                       # empty, valid block
    grub-env.py set     --path ... next_entry=0          # repeatable k=v
    grub-env.py delete  --path ... next_entry
    grub-env.py wipe    --path ...                       # valid, empty block
    grub-env.py selftest                                 # byte-exact check of this module

ARMING A BOOT IS AN OPERATION ON THE ONLY COPY OF THE BOOT POLICY. `set next_entry=5` makes the
NEXT boot entry 5 and the config block clears it during parsing, so it cannot persist — provided
the block is present and the config block is installed. Prove the round trip with `next_entry=0`
(NORMAL, harmless) before ever arming a test entry.
"""
import argparse
import os
import re
import sys
import tempfile

SIGNATURE = b"# GRUB Environment Block\n"   # 25 bytes exactly, as GRUB's memcmp expects
SIZE = 1024
DEAD_MAGIC = b"GRUB Environment Block\x00"  # what this tool used to write; GRUB rejects it
NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def encode(env):
    """Serialize `env` to a 1024-byte block. Escaping follows grub_envblk_set()."""
    body = b""
    for k in sorted(env):
        v = env[k]
        if not NAME_RE.match(k):
            raise SystemExit("bad variable name %r" % k)
        if "\x00" in v:
            raise SystemExit("bad value for %s: NUL not allowed" % k)
        ev = v.replace("\\", "\\\\").replace("\n", "\\\n")
        body += k.encode("utf-8") + b"=" + ev.encode("utf-8") + b"\n"
    avail = SIZE - len(SIGNATURE)
    if len(body) > avail:
        raise SystemExit("env does not fit: %d bytes of records, %d available"
                         % (len(body), avail))
    blob = SIGNATURE + body + b"#" * (avail - len(body))
    assert len(blob) == SIZE, "encoded %d != %d" % (len(blob), SIZE)
    return blob


def decode(raw, path="<?>"):
    """Parse a block. Refuses anything GRUB would refuse, and says why."""
    if len(raw) < len(SIGNATURE) + 1:
        raise SystemExit("%s: short env block (%d < %d bytes) - GRUB would ignore it"
                         % (path, len(raw), len(SIGNATURE) + 1))
    if not raw.startswith(SIGNATURE):
        hint = ""
        if raw.startswith(DEAD_MAGIC):
            hint = (" - this is the OLD tools/grub-env.py format, which GRUB rejects as "
                    '"invalid environment block"; rewrite it with this tool')
        raise SystemExit("%s: bad signature %r - not a GRUB environment block%s"
                         % (path, raw[:len(SIGNATURE)], hint))
    env = {}
    # Records are LF-terminated, but an escaped newline inside a value is `\` + LF, so splitting on
    # LF would slice such a value in half (GRUB's own iterator reads the escape). Walk the body a
    # byte at a time instead: `#` only means padding when it appears where a record would start.
    body = raw[len(SIGNATURE):]
    i, n = 0, len(body)
    while i < n:
        if body[i:i + 1] == b"#":
            break                                  # padding begins where a record would
        chunk = bytearray()
        esc = False
        while i < n:
            c = body[i]
            if esc:
                chunk += b"\n" if c == 0x0A else (b"\\" if c == 0x5C else bytes([c]))
                esc = False
                i += 1
                continue
            if c == 0x5C:                          # backslash: escape next byte
                esc = True
                i += 1
                continue
            if c == 0x0A:                          # record terminator
                i += 1
                break
            chunk += bytes([c])
            i += 1
        if not chunk:
            continue
        name, sep, value = bytes(chunk).partition(b"=")
        if sep:
            env[name.decode("utf-8", "replace")] = value.decode("utf-8", "replace")
    return env


def read(path):
    if not os.path.exists(path):
        return {}
    with open(path, "rb") as fh:
        raw = fh.read(SIZE)
    return decode(raw, path)


def write(path, env):
    blob = encode(env)
    d = os.path.dirname(os.path.abspath(path))
    os.makedirs(d, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".grubenv.")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(blob)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, path)          # atomic on the same filesystem
        try:
            dfd = os.open(d, os.O_RDONLY)
            os.fsync(dfd)
            os.close(dfd)
        except OSError:
            pass
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    return blob


def selftest():
    """Byte-exact checks of the format, run offline, no ESP needed."""
    blob = encode({"next_entry": "5"})
    want = (SIGNATURE + b"next_entry=5\n" + b"#" * (SIZE - 25 - 13))
    assert blob == want, "next_entry=5 encoding is not the documented 25+13+986 layout"
    assert len(blob) == SIZE and blob.count(b"\x00") == 0, "NUL in block or wrong size"
    assert decode(blob, "<selftest>") == {"next_entry": "5"}
    assert decode(encode({"a": "x\\y", "b": "p\nq"}), "<selftest>") == {"a": "x\\y", "b": "p\nq"}
    assert decode(encode({}), "<selftest>") == {}
    try:
        decode(DEAD_MAGIC + b"x" * (SIZE - 24), "<selftest>")
    except SystemExit as exc:
        assert "OLD tools/grub-env.py" in str(exc), "dead-format hint missing"
    else:
        raise AssertionError("old-format block was accepted")
    print("selftest OK: signature %r, %d bytes, LF records, no NUL, no checksum field"
          % (SIGNATURE.decode(), SIZE))


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("cmd", choices=["show", "verify", "create", "set", "delete", "wipe",
                                    "selftest"])
    ap.add_argument("--path", help="path to grubenv (ESP .../GRUB/grubenv)")
    ap.add_argument("args", nargs="*")
    a, extra = ap.parse_known_args()
    # argparse cannot interleave an option with a `nargs="*"` positional: `set --path P k=v` would
    # leave `k=v` unrecognised, which is the opposite of what the usage block above says. Collect the
    # leftovers as the operand list, but never let a mistyped option hide inside it.
    for tok in extra:
        if tok.startswith("-"):
            raise SystemExit("unrecognised option %r (options go before the command's operands)" % tok)
    a.args = list(a.args) + extra

    if a.cmd == "selftest":
        selftest()
        return
    if not a.path:
        raise SystemExit("--path is required (the ESP block is .../GRUB/grubenv)")

    env = read(a.path)
    if a.cmd == "show":
        if not os.path.exists(a.path):
            print("# %s: absent (next_entry/fallback/recordfail are inert)" % a.path)
            return
        for k, v in sorted(env.items()):
            print("%s=%s" % (k, v))
        return
    if a.cmd == "verify":
        with open(a.path, "rb") as fh:
            raw = fh.read(SIZE + 64)
        parsed = decode(raw, a.path)
        print("# %s: %d bytes, signature OK, %d variable(s)"
              % (a.path, len(raw), len(parsed)))
        for k, v in sorted(parsed.items()):
            print("#   %s=%r" % (k, v))
        if len(raw) != SIZE:
            print("# WARNING: %d bytes, not the %d-byte convention" % (len(raw), SIZE))
        print("# head: " + " ".join("%02x" % b for b in raw[:48]))
        print("verify OK")
        return
    if a.cmd == "create":
        if os.path.exists(a.path):
            print("%s: already present, leaving it alone (use verify)" % a.path)
            return
        write(a.path, {})
        print("created %s (%d bytes)" % (a.path, SIZE))
        return
    if a.cmd == "wipe":
        write(a.path, {})
        print("emptied %s" % a.path)
        return
    if a.cmd == "set":
        for kv in a.args:
            name, sep, value = kv.partition("=")
            if not sep or not NAME_RE.match(name):
                raise SystemExit("bad assignment %r (want name=value)" % kv)
            env[name] = value
        write(a.path, env)
        print("set: %s" % " ".join("%s=%s" % (k, env[k]) for k in sorted(env)))
        return
    if a.cmd == "delete":
        for name in a.args:
            env.pop(name, None)
        write(a.path, env)
        print("after delete: %s" % " ".join("%s=%s" % (k, env[k]) for k in sorted(env)))


if __name__ == "__main__":
    sys.exit(main())
