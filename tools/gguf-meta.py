#!/usr/bin/env python3
"""gguf-meta.py — read GGUF metadata without llama.cpp, and answer the question draft-simple
actually asks: can model B speculate for model A?

`draft-simple` feeds a draft model's logits into the target's verification pass. That is only
meaningful when the two share a tokenizer: same vocabulary size AND the same token strings, in
the same order. llama.cpp refuses at init when they differ, but the refusal costs a board run and
a build; the GGUF metadata answers it in milliseconds, offline.

Why a stdlib parser and not `llama-cli --model-draft`: this must run on a machine with no build,
no GPU and no model loaded, and it must be checkable by a reader who has only this file.

Usage:
  python tools/gguf-meta.py MODEL.gguf                     # all scalar metadata
  python tools/gguf-meta.py MODEL.gguf --keys 'tokenizer.*'  # regex on keys
  python tools/gguf-meta.py A.gguf B.gguf                  # draft-compatibility verdict
"""
import argparse
import hashlib
import re
import struct
import sys

MAGIC = b"GGUF"
# GGUF type ids -> (struct code, name), per ggml's gguf.h enum order:
#   0 UINT8, 1 INT8, 2 UINT16, 3 INT16, 4 UINT32, 5 INT32, 6 FLOAT32, 7 BOOL,
#   8 STRING, 9 ARRAY, 10 UINT64, 11 INT64, 12 FLOAT64
# Getting one width wrong silently desyncs the whole KV section by a few bytes — which is what
# this comment is here to prevent, because that is exactly the bug this tool had: reading type 4
# as i16 instead of u32 under-read every `*.block_count` by 2 bytes and the next key came back
# as "unknown GGUF type 2730801346". Strings (8) and arrays (9) are handled in value().
SCALAR = {
    0: ("<B", "u8"), 1: ("<b", "i8"), 2: ("<H", "u16"), 3: ("<h", "i16"),
    4: ("<I", "u32"), 5: ("<i", "i32"), 6: ("<f", "f32"), 7: ("<B", "bool"),
    10: ("<Q", "u64"), 11: ("<q", "i64"), 12: ("<d", "f64"),
}
T_STRING, T_ARRAY = 8, 9


class GGUFError(Exception):
    pass


class Reader:
    def __init__(self, fh):
        self.fh = fh

    def need(self, n):
        b = self.fh.read(n)
        if len(b) != n:
            raise GGUFError(f"unexpected EOF reading {n} bytes at {self.fh.tell()}")
        return b

    def u32(self):
        return struct.unpack("<I", self.need(4))[0]

    def u64(self):
        return struct.unpack("<Q", self.need(8))[0]

    def string(self, wide=True):
        n = self.u64() if wide else self.u32()
        if n > (1 << 30):
            raise GGUFError(f"implausible string length {n}")
        return self.need(n).decode("utf-8", errors="replace")

    def value(self, vtype, wide=True):
        if vtype == T_STRING:
            return self.string(wide)
        if vtype == T_ARRAY:
            elem = self.u32()
            count = self.u64() if wide else self.u32()
            if count > (1 << 26):
                raise GGUFError(f"implausible array length {count}")
            return [self.value(elem, wide) for _ in range(count)]
        if vtype not in SCALAR:
            raise GGUFError(f"unknown GGUF type {vtype}")
        code, _ = SCALAR[vtype]
        return struct.unpack(code, self.need(struct.calcsize(code)))[0]


def read_metadata(path):
    """Return (version, n_tensors, kv dict). Arrays are returned as Python lists."""
    out = {}
    with open(path, "rb") as fh:
        r = Reader(fh)
        if r.need(4) != MAGIC:
            raise GGUFError(f"{path}: not a GGUF file")
        version = r.u32()
        if version not in (1, 2, 3):
            raise GGUFError(f"{path}: unsupported GGUF version {version}")
        wide = version >= 2  # counts and string lengths widened in v2
        n_tensors = r.u64() if wide else r.u32()
        n_kv = r.u64() if wide else r.u32()
        for _ in range(n_kv):
            key = r.string(wide)
            out[key] = r.value(r.u32(), wide)
    return version, n_tensors, out


def vocab_fingerprint(kv):
    """A digest over the token table IN ORDER. Two models may share n_vocab and still be
    incompatible — order is what maps a logit row to a token."""
    toks = kv.get("tokenizer.ggml.tokens")
    if not isinstance(toks, list):
        return None, 0
    h = hashlib.sha256()
    for t in toks:
        h.update((t or "").encode("utf-8"))
        h.update(b"\x00")
    return h.hexdigest()[:16], len(toks)


KEYS_THAT_DECIDE_SPEC = [
    "general.architecture",
    "tokenizer.ggml.model",
    "tokenizer.ggml.tokens",
    "tokenizer.ggml.bos_token_id",
    "tokenizer.ggml.eos_token_id",
    "tokenizer.ggml.add_bos_token",
    "tokenizer.ggml.pre",
    "tokenizer.ggml.byte_fallback",
    "tokenizer.ggml.add_space_prefix",
]


def summarize(path, pattern=None):
    try:
        version, n_tensors, kv = read_metadata(path)
    except (GGUFError, OSError) as exc:
        print(f"{path}: ERROR {exc}")
        return None
    rx = re.compile(pattern) if pattern else None
    digest, n_tok = vocab_fingerprint(kv)
    print(f"{path}")
    print(f"  gguf v{version}  tensors={n_tensors}  kv={len(kv)}  vocab={n_tok}  tokens-sha256/16={digest}")
    for k in sorted(kv):
        if rx and not rx.search(k):
            continue
        v = kv[k]
        if isinstance(v, list):
            head = ", ".join(str(x) for x in v[:4])
            extra = f", ... ({len(v)} items)" if len(v) > 4 else ""
            print(f"  {k} = [{head}{extra}]")
        elif isinstance(v, bool):
            print(f"  {k} = {v}")
        elif isinstance(v, float):
            print(f"  {k} = {v!r}")
        else:
            s = str(v)
            print(f"  {k} = {s if len(s) < 160 else s[:157] + '...'}")
    return kv


def draft_verdict(target_kv, target_path, draft_kv, draft_path):
    """Exactly what common_speculative_init needs to be true for draft-simple."""
    t_arch = target_kv.get("general.architecture")
    d_arch = draft_kv.get("general.architecture")
    t_digest, t_n = vocab_fingerprint(target_kv)
    d_digest, d_n = vocab_fingerprint(draft_kv)
    ok = True
    print(f"\ndraft verdict: {draft_path} -> {target_path}")
    print(f"  target: arch={t_arch} n_vocab={t_n} tokens={t_digest}")
    print(f"  draft : arch={d_arch} n_vocab={d_n} tokens={d_digest}")
    if t_digest is None or d_digest is None:
        print("  RESULT: INCONCLUSIVE — a model has no tokenizer.ggml.tokens table")
        return False
    if t_n != d_n:
        print(f"  FAIL: vocabulary size differs ({t_n} vs {d_n})")
        ok = False
    if t_digest != d_digest:
        print("  FAIL: token tables differ (or same size, different order — the digest is ordered)")
        ok = False
    else:
        print("  ok: identical token table, same order")
    for key in ("tokenizer.ggml.pre", "tokenizer.ggml.model"):
        tv, dv = target_kv.get(key), draft_kv.get(key)
        if tv != dv:
            print(f"  WARN: {key} differs: {tv!r} vs {dv!r}")
    print(f"  RESULT: {'COMPATIBLE for draft-simple' if ok else 'NOT usable as a draft for this target'}")
    print("  note: this checks the tokenizer contract only. Draft/context sizes, the chat template,")
    print("  and whether the pairing is any good are separate questions.")
    return ok


def main():
    ap = argparse.ArgumentParser(description="GGUF metadata reader and draft-compatibility check")
    ap.add_argument("models", nargs="+")
    ap.add_argument("--keys", default=None, help="regex filter on metadata keys")
    ap.add_argument("--compare", action="store_true", help="first model is the target, second the draft")
    a = ap.parse_args()

    if a.compare or len(a.models) == 2:
        if len(a.models) != 2:
            ap.error("comparison needs exactly two models: TARGET DRAFT")
        tv, _, tkv = read_metadata(a.models[0])
        dv, _, dkv = read_metadata(a.models[1])
        return 0 if draft_verdict(tkv, a.models[0], dkv, a.models[1]) else 1

    rc = 0
    for m in a.models:
        if summarize(m, a.keys) is None:
            rc = 1
    return rc


if __name__ == "__main__":
    sys.exit(main())
