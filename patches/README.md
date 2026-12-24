# `patches/` — kernel patches for this board

The llama.cpp engine patch series are in the engine project tree, not here:
`C:\Projects\llama\patches\` — `llama-fork\series\` (0001–0013, mirrored on the fork),
`msr1\` (the Qwen4 / DFlash2 conversion port plus the branch sources), `platform\` (KleidiAI / ARM),
`strata\` (the cost-controller series).

What stays here is board-side kernel work: `msr1\dvfs\` — SCMI / CPU-perf-domain fwnode fixes that belong
with this machine's CPU bring-up.
