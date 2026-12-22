#!/usr/bin/env python3
"""Read and write a GRUB environment block (the 1024-byte grubenv file).

Why this exists: the MS-R1 ESP has no grubenv, so `next_entry`, `fallback` and
`recordfail` are all inert on this machine - GRUB silently has nowhere to keep the
variable. This tool creates/edits the block so the boot loader can be steered from
Linux *before* a reboot, which is the only safe way to test anything that might not
come back.

Format (as produced by grub-editenv, see GRUB docs "Environment block"):
  * exactly 1024 bytes
  * bytes 0..23  : "GRUB Environment Block" + NUL  (24 bytes)
  * bytes 24..1023: `name=value` entries separated by NUL, remainder padded with '#'
Rules enforced here: names are [A-Za-z_][A-Za-z0-9_]*, values contain no NUL and no
newline, and the total must fit - a block that does not fit is refused rather than
silently truncated, because a truncated env is how a machine becomes unbootable.

    grub-env.py show      [--path ESP/GRUB/grubenv]
    grub-env.py create    [--path ...]
    grub-env.py set       k=v [k=v ...]
    grub-env.py delete    k [k ...]
    grub-env.py wipe      (leaves a valid, empty block)
"""
import argparse
import os
import re
import sys
import tempfile

MAGIC = b"GRUB Environment Block\x00"
SIZE = 1024
DATA = SIZE - len(MAGIC)
NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def read(path):
    """Return dict of variables. Missing file -> {} (not an error)."""
    if not os.path.exists(path):
        return {}
    with open(path, "rb") as fh:
        raw = fh.read(SIZE)
    if len(raw) < SIZE:
        raise SystemExit(f"{path}: short env block ({len(raw)} < {SIZE} bytes) - refusing")
    if not raw.startswith(MAGIC):
        raise SystemExit(f"{path}: bad magic {raw[:26]!r} - refusing to touch this file")
    out = {}
    for chunk in raw[len(MAGIC):].split(b"\x00"):
        if not chunk or chunk.startswith(b"#"):
            continue
        name, sep, value = chunk.partition(b"=")
        if not sep:
            continue
        out[name.decode("utf-8", "replace")] = value.decode("utf-8", "replace")
    return out


def encode(env):
    body = b"".join(
        f"{k}={v}".encode("utf-8") + b"\x00" for k, v in sorted(env.items())
    )
    if len(body) > DATA:
        raise SystemExit(
            f"env does not fit: {len(body)} bytes of entries, {DATA} available"
        )
    return MAGIC + body + b"#" * (DATA - len(body))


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
        os.replace(tmp, path)  # atomic on the same filesystem
        dirfd = os.open(d, os.O_RDONLY)
        try:
            os.fsync(dirfd)
        finally:
            os.close(dirfd)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    return blob


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("cmd", choices=["show", "create", "set", "delete", "wipe"])
    ap.add_argument("--path", required=True, help="path to grubenv (ESP .../GRUB/grubenv)")
    ap.add_argument("args", nargs="*")
    a = ap.parse_args()

    env = read(a.path)
    if a.cmd == "show":
        if not os.path.exists(a.path):
            print(f"# {a.path}: absent (next_entry/recordfail/fallback are inert)")
        for k, v in sorted(env.items()):
            print(f"{k}={v}")
        return
    if a.cmd == "create":
        if os.path.exists(a.path):
            print(f"{a.path}: already present, leaving it alone")
            return
        write(a.path, {})
        print(f"created {a.path}")
        return
    if a.cmd == "wipe":
        write(a.path, {})
        print(f"emptied {a.path}")
        return
    if a.cmd == "set":
        for kv in a.args:
            name, sep, value = kv.partition("=")
            if not sep or not NAME_RE.match(name):
                raise SystemExit(f"bad assignment {kv!r} (want name=value)")
            if "\x00" in value or "\n" in value:
                raise SystemExit(f"bad value for {name}: NUL/newline not allowed")
            env[name] = value
        write(a.path, env)
        print("set:", " ".join(f"{k}={v}" for k, v in sorted(env.items())))
        return
    if a.cmd == "delete":
        for name in a.args:
            env.pop(name, None)
        write(a.path, env)
        print("after delete:", " ".join(f"{k}={v}" for k, v in sorted(env.items())))


if __name__ == "__main__":
    sys.exit(main())
