# firmware-menu reproduction tooling

These seven scripts produced the working data behind
[`../../../docs/firmware/firmware-menu-diff.md`](../../../docs/firmware/firmware-menu-diff.md)
(the setup-menu surface compared across the three BIOSes). They were originally scratch in
`_scratch/`, which was deleted during the 2026-12-21 cleanup.

**Provenance — recovered, not rewritten.** Each file was extracted from an orphaned git blob
(`git cat-file blob <hash>`) left behind when `_scratch/` had been staged and then unstaged, and
each recovered byte-for-byte at the size shown. Nothing here was reconstructed from memory.

| File | Blob | Bytes |
|---|---|---|
| `fwattribute.py` | `abd5bdb542dbfdbd175a0b91c38aac81c3ec9a5e` | 5,231 |
| `fwdebug.py` | `769201c3f49cb30d96d1a8b64b1ab72c7f7f5701` | 2,785 |
| `fwdebug2.py` | `3ad354ade5bda51025fcd09cb93fb5329fa57395` | 1,847 |
| `fwextract.py` | `225f77e7553c42587f5f53d5d9cfaddc7738f94a` | 4,389 |
| `fwfinal.py` | `db4aa751e31a0bf6d6833917b91d1cbfafdd2a1b` | 4,443 |
| `fwoffset.py` | `2e63ffc88bd39b02fd0bda411574f5f99ed86618` | 2,882 |
| `fwsetup.py` | `13f7097ee453736889f2c86f9164e253bfc451fe` | 4,691 |

**One line changed in each, deliberately:** their `sys.path.insert(0, …)` pointed at
`staging/nvidia/_research/edk2-cix-sky1/scripts/extract`, a tree dissolved by the 2026-12-20
migration. It now points at the live equivalent,
`reference/q3-research/edk2-cix-sky1/scripts/extract/` (`uefi.py` et al.). No other edit; all seven
`py_compile` clean.

**Not recovered (and how to get them back):** the report families the scripts wrote —
`fwattr-report*` (349,811 B), `fwfinal-report*` (229,917 B), `fwsetup-report*` (127,472 B),
`pool2_*`, `setuppool_*` — are still orphan blobs. Find them by size
(`git cat-file --batch-all-objects --batch-check` piped through a size filter) and extract with
`cmd /c "git cat-file blob <hash> > out"` (PowerShell `>` would re-encode to UTF-16 and corrupt
them). This must happen before any `git gc --prune=now`, which is what destroys them.
