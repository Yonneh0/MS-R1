# PATCH-AUDIT-08 — common: apply GGUF-embedded sampling defaults (general.sampling.*)

Patch: `series/0008-...patch` (From 8cd2b6b3e; pre/post blob images verified against 4068b226f / 8cd2b6b3e)
Scope: `common/sampling.cpp` (+20), `include/llama.h` (+3), `src/llama-model.cpp` (+23). New public API:
`llama_model_meta_val_f32` / `llama_model_meta_val_i32`.

## Verdict: RELEASE-READY (one recommended hardening follow-up)

## (a) Correctness — PASS
- Missing key → sentinel default returned (`-1.0f` / `-1`); non-numeric value → caught, default returned.
- Applied only when the param is still at the built-in default (`temp==0.80f`, `top_k==40`, `top_p==0.95f`),
  so explicit CLI args win. The one edge case (user passes exactly the built-in value) is documented
  in-code — honest and acceptable.
- `top_k == 0` in GGUF is applied (`gg_top_k >= 0`) — correct "disable top-k" semantics.
- `temp > 0.0f` guard skips nonsense/negative; `top_p >= 0.0f` likewise.
- Lookup path verified: `llama_model::load_hparams` stores every non-array KV via `gguf_kv_to_str`
  (src/llama-model.cpp:1614), whose default branch is `gguf_data_to_str(type, data, 0)` — numeric KV
  become parseable strings, so f32/i32/u32 `general.sampling.*` values are found. (unsloth UD quants
  carry these; campaign verified the feature end-to-end.)

## (b) Memory safety — PASS
Read-only map lookup; exceptions caught at the boundary; no allocations beyond the returned strings.

## (c) Dead code / leftovers — PASS
None. (0010 improves the log line to list only actually-changed params.)

## (d) Style — PASS with one nit
Nit: the default-comparison magic numbers (`0.80f`, `40`, `0.95f`) duplicate `common_params_sampling`
defaults in another file; if those defaults ever change, this silently stops applying. Cleaner: compare
against a default-constructed `common_params_sampling`. Non-blocking.

## (e) Documentation — PASS
Commit message states what/why and the precedence rule. Scope is honest: only temp/top_k/top_p of the
`general.sampling.*` family are honored (gguf-py also defines min_p, xtc_*, penalty_last_n, sequence —
ignored here; fine, but note for future work).

## (f) Upstream-PR outlook
Would survive review. New public C API is reasonable and minimal; the precedence rule is the kind of
thing reviewers ask about — it is documented in the comment. Recommended pre-PR polish: replace
`std::stoi` with a parse that tolerates float-formatted integers (see below).

## Recommended hardening (non-blocking)
`llama_model_meta_val_i32` uses `std::stoi`: if a model ships `general.sampling.top_k` as an f32 KV
("40.0"), stoi throws → caught → silently not applied. Parse via `std::stof` + round (or try both) so
int-typed and float-typed encodings both work. Same consideration for any future i32 accessor.