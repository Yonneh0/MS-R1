# `patches/` — kernel patches for this board

The llama.cpp engine patch series are in the engine project tree, not here:
`C:\Projects\llama\patches\` — `llama-fork\series\` (0001–0013, mirrored on the fork),
`msr1\` (the Qwen4 / DFlash2 conversion port plus the branch sources), `platform\` (KleidiAI / ARM),
`strata\` (the cost-controller series).

What stays here is board-side kernel work, one directory per defect. **Each set carries its own
`README.md` with the status; read that before assuming any of them is in a running kernel** — two are
explicitly UNBUILT, and a patch that merely exists here proves nothing about the board.

| directory | defect | status (see its README) |
|---|---|---|
| `msr1\dvfs\` | SCMI / CPU-perf-domain `dev->fwnode` never set, so `cpufreq_register_driver()` fails with `-ENODEV` | draft patches + analysis |
| `msr1\sky1-wdt-618\` | no `cix,sky1-wdt` driver on the 6.18 tree, so no watchdog writer | port drafted from the 6.6 vendor source, **UNBUILT** |
| `msr1\pci-sky1-loglevel\` | every healthy PCIe port logs a normal link bring-up as `KERN_ERR` (dmesg-triage **B4**) | log-level-only patch, verified against the tracked reference copy by pre-image and by applying it, **UNBUILT** |
