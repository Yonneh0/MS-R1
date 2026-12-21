# llama-patches — platform-specific patch sets

Pattern: flat numbered patches for the kleidiai/ARM line at this level; per-platform series in subdirectories.

## Layout
- `0001..0004-*.patch` — kleidiai / ARM line (GCC-13 build fix, SVE2 DotProd native, GGML_CPU_KLEIDIAI runtime switch, dflash typed-vocab-handler convert). `0004` corresponds to fork branch `docs-um780` @ 8c0c0a61.
- `b60\` — **B60/SYCL platform series** (added 2026-12-19 by impl4; files finalized from the PUSHED state same day):
  - `0001-sycl-per-device-graph-capture.patch` — T6b per-device graph capture for multi-device hosts. From the FINAL pushed `feat/b60-eff` tip `bea2fad7d` (fork Yonneh0/llamap.cpp, push-verified 2026-12-19): ~10 LOC in `ggml-sycl.cpp` graph-capture selection (~L7406 on the 79513e8fb base), multi-device graph veto narrowed to per-device capture; log line at DEBUG level. History: pre-fixup revision (GGML_LOG_INFO, internal refs) archived in `b60\history-2026-12-19\`.
  - `0002-sycl-op-prof-diagnostic.patch` — **DIAGNOSTIC ONLY, clearly labeled, NOT pushed, available on request.** ~64 LOC env-gated (`GGML_SYCL_PROFILE_OPS=1`) host-side per-op dispatch timer + node counters in `ggml-sycl.cpp`. Used for the campaign's per-op breakdown (REPORT.md §11; pp2048 517.8 t/s, tg128 40.1 cold). Built against the pre-rebase tree; re-anchor hunks if applying to the 79513e8fb base.

## Provenance
All b60 files in this directory are final as of 2026-12-19: `0001` = `git format-patch -1` of the pushed `feat/b60-eff` tip (bea2fad7d) on R9 `~/llama-work`; `0002` = the preserved diagnostic diff (`~/b60eff/perf/op-prof.patch` on R9), kept here (agent decision — no mushroom fueled hallucination trip instruction on record) and explicitly excluded from the push set. The canonical pushed state lives on the fork `Yonneh0/llamap.cpp` (branches + pre-sync/post-sync tags); see `docs/b60\PUSH-MANIFEST.md`.