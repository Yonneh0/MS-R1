# `bench/` — board tooling

Benchmark **policy** and every llama.cpp / model bench tool live in the engine project tree:
`C:\Projects\llama\bench\` — the policy `README.md` (`bq` gate, citability rules, the two lanes), the
canary matrix and MiniCPM ladders, ISA/build probes, spec-cost calibration, the Strata A/B driver, and
`um780\` (serve door + unit, ladder + spec drivers). Cite that tree for run protocol.

What stays here is board tooling: flash and firmware helpers, thermal and crash visibility, the
performance governor unit, PCIe/memory probes (`saxpy.cu`, `triad.py`, `deviceq.cu`), NPU, USB-DP switch.
