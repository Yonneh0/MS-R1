# reference/ ? working reference trees (gitignored; NOT part of this repo's commits)

- `strata/` ? full clone (12,696 commits) of the Strata engine (NOT a llama.cpp fork ?
  independent, x86-only). Kept for its docs corpus: NVIDIA_V100.md, INTEL*.md, MULTI_GPU,
  bench-results, hardware docs. Portability verdicts: `docs/llama-cpp/strata-portability.md`.
- `q3-research/` ? 2026Q3 firmware research: edk2-cix-sky1 Q3 patches, cix.config,
  wdt-Kconfig extracts (sources for docs/firmware/firmware-menu-diff.md and docs/v100/q3-*).
- `firmware-builds/` ? vendor BIOS builds fw-20251115 / fw-20260312 / fw-20260429
  (+ `firmware/ms-r1_2026Q3.bin` and the factory SPI backup complete the on-disk matrix).
  Vendor binaries: do not publish; integrity per docs/firmware + .gitignore anchors.

Deleted during 2026-12-20 cleanup after proof of no unique content: `strata-src/` (shallow
clone, same HEAD as `strata/`), build repos `llama-capstone`/`llama-b60cap` (every commit tip
verified present on https://github.com/Yonneh0/llamap.cpp incl. tags; working diffs were 100 %
file-mode noise). See `docs/meta/migration-2026-12-20.md`.
