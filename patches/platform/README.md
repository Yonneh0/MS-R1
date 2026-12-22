# llama-patches — platform-specific patch sets

Pattern: flat numbered patches for the kleidiai/ARM line at this level; per-platform series in subdirectories.

## Layout
- `0001..0004-*.patch` — kleidiai / ARM line (GCC-13 build fix, SVE2 DotProd native, GGML_CPU_KLEIDIAI runtime switch, dflash typed-vocab-handler convert). `0004` corresponds to fork branch `docs-um780` @ 8c0c0a61.

> **2026-12-22:** the `b60\` subdirectory (B60/SYCL platform series — `0001` per-device graph
> capture, `0002` op-prof diagnostic) was **removed** from this repo. It belonged to the R9 /
> Intel-Arc-Pro-B60 campaign, not the MS-R1; recover via the removal commit if ever needed.
> The kleidiai/ARM line above is unchanged.

## Provenance
The `0001..0004` kleidiai/ARM patches are unchanged. (The former `b60\` series came from R9
`~/llama-work` and the fork `Yonneh0/llamap.cpp`; that provenance went with the removed
subdirectory — see the note under Layout.)