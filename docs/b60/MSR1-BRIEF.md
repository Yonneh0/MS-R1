# MSR1-BRIEF — MS-R1 ARM bench: distilled facts + prep (impl6, 2026-12-19)

UPSTREAM FACTS (lead, GitHub API 07:05 UTC): KleidiAI CPU-backend support MERGED upstream (#11390), pinned v1.24.0 (#22549); SVE q5_0/q5_1 dot-product kernels MERGED (#30867). Fork at master HEAD CARRIES ALL — R1 work = -DGGML_KLEIDIAI=ON build + patches 0001 (GCC<13 fix)/0003 (runtime GGML_CPU_KLEIDIAI opt-out) + A/B on MiniCPM5-2B. Sweep tool of record = GitHub API (general websearch is brand-polluted, useless).

Source: C:\Projects\docs\hardware\R1.md (read in full) + C:\Projects\MS-R1\ index + live probes.
Zero-risk prep only: nothing touched on the board; probes were ping + TCP-22 to the two documented IPs.

## 1. Board identity (distilled from R1.md)
- **Product**: Minisforum **MS-R1** (DMI product_name). Dev/inference bench — fleet's Arm64 box, no prod role.
- **SoC**: **CIX P1 (CP8180)**, platform codename **Sky1** (SKY1-*.dtb on ESP; fw string "CIX P1 CP8180 CPU @ 1.9GHz").
- **CPU**: **12 logical, no SMT, 1 NUMA node** — heterogeneous **Cortex-A720 (big, 8 threads in 4 freq domains:
  2600/2500/2300/2200 MHz) + Cortex-A520 (LITTLE, 4 threads @ 1800 MHz)**. cppc_cpufreq; boost CANNOT be enabled
  (highest_perf == nominal — firmware-locked OPP ladder; anything below = software cap). Vendor playbook suggests
  disabling A520 in BIOS for multicore; this box keeps them on schedutil.
- **RAM**: **62 GiB, NO SWAP** (size workloads accordingly). ⚠ 64 GB units carry an **open upstream corruption
  report** (silent wrong stores → synchronous external abort) — screen the unit (memtester et al.) before trusting
  long inference/build results.
- **Storage**: Kingston NVMe 953.9 G (root on NVMe; p1 500M vfat ESP, p2 ext4 /).
- **GPU/compute**: **no PCIe GPU**; display = vendor `linlon_dp` DRM stack (card0..4); mali_kbase present but inert.
  **llama.cpp on this box = CPU-only.** NEVER `rmmod linlon_dp` (deadlocks the box silently; watchdog disabled).
- **NPU**: CIX **AIPU** — /dev/aipu (char 10:115), module `aipu` on vendor kernel. No known llama.cpp backend (see levers).
- **OS**: Debian 12 bookworm, kernel **6.6.10-cix-build-generic** (vendor CIX BSP, aarch64 SMP PREEMPT).
  Mainline 7.3.9 attempt was reverted 2026-12-18 (vendor-only now); watch for silent boot drift (GRUB.CFG = boot policy).
- **Power/EC**: ITE EC owns power sequencing. **After AC loss it will NOT start unless the power key is pressed**
  (or internal auto-power-on switch ON). Fan: 3 firmware states (mute/normal/performance), no duty control;
  cix-fan-policy.service auto-manages (performance ≥50°C or loadavg/core >0.25). r1-performance.service +
  /etc/msr1/power.conf set the posture (A720 domains = performance OPP tops; A520 = schedutil).
- **Network**: enp1s0 RTL8127 = **10.255.0.2/24** (fleet link-local segment, no default route);
  wlp97s0 MT7922 Wi-Fi = **192.168.1.209/24** (egress); enp49s0 down. Fleet INPUT policy = DROP, SSH allowed
  only from 192.168.1.0/24 (X1 at 192.168.1.120 qualifies).
- **Access**: `ssh -i ~/.ssh/id_ai root@<ip>` (R1.md + host registry both confirm root/id_ai). No guaranteed
  console: IP-KVM is portable, black screen during vendor Linux is NORMAL; UART1 pads (back, by BIOS-flash-pin
  header) / UART2 (CPU side), 115200 8N1. Host registry note: Wi-Fi 192.168.1.209 was the reachable address on
  the mainline-kernel track; wired 10.255.0.2 works on the vendor 6.6 BSP (current).

## 2. Reachability probe TODAY (2026-12-19 ~01:50 ET, from X1)
- X1 has both segments (Wi-Fi 192.168.1.120, wired "Top" 10.255.0.3).
- 10.255.0.2: ping FAIL, TCP-22 closed/filtered. 192.168.1.209: ping FAIL, TCP-22 closed/filtered, TCP-80 too.
- Host registry: r1 last reachable **2026-12-18 17:26** (pinned entry). → **Board is down/off right now**;
  most likely EC power-off state (AC-loss behavior above). Per lead directive: no further hunting.

### What the operator must provide to get in
1. **Physical power-on**: press the power key (EC self-shuts after AC loss unless auto-power-on switch is ON).
2. Confirm which kernel track boots (vendor 6.6.10 = both NICs expected; GRUB entry 1 default).
3. Confirm an IP is actually assigned (wired 10.255.0.2 / Wi-Fi 192.168.1.209) — `ip a` via UART if unsure.
4. If up but SSH dead: check sshd running + fleet INPUT policy (SSH-from-192.168.1.0/24 must be allowed),
   else UART1/2 console (115200 8N1) or the portable IP-KVM.
5. Credentials already in hand: root + C:\Users\Yonneh\.ssh\id_ai. No password attempts needed/allowed.

## 3. C:\Projects\MS-R1\ contents index
- **patches/platform/** — ARM/kleidiai line + B60 line:
  - `0001-fix-kleidiai-build-on-GCC-13.patch` — build fix: keeps the KleidiAI tree compiling on GCC < 13.
  - `0002-fix-arm-keep-SVE2-DotProd-native.patch` — keeps SVE2 + DotProd kernels in the NATIVE build (stops
    them being compiled out as "not baseline" on ARM).
  - `0003-feat-cpu-GGML_CPU_KLEIDIAI-runtime-switch.patch` — adds GGML_CPU_KLEIDIAI=0 runtime opt-out switch
    (A/B-able without rebuilds).
  - `0004-convert-dflash-typed-vocab-handler.patch` — converter-side: dflash typed-vocab handler (fork branch
    docs-um780 @ 8c0c0a61).
  - `b60/` — B60/SYCL platform series (T6b per-device graph capture = pushed feat/b60-eff tip; op-prof
    diagnostic = NOT pushed, on request). Not ARM-relevant.
- **port/** — Qwen4 + DFlash2 port patch series 0001-0014 (vocab sharing, layer capture, adaptive draft width,
  server perf one-liner, docs) + conversion scripts (convert_hf_to_gguf / qwen / qwen4exp / constants) + README.
- **pcie-bifurcation.md** (11.9 KB) — PCIe bifurcation notes (not opened this round).
- **ref/** — reference material dir (empty at depth-2 listing).
- Knowledgebase root (boot chain, SPI map, images+hashes, mainline patch sets, recovery): C:\Projects\MS-R1.

## 4. ADDENDUM — baseline bench plan for an ARM llama.cpp box
**Canary-first (operator directive):** MiniCPM5-1B (688 MB) / 2B (1.56 GB) Q4_K_M GGUFs are the perfect first
canaries — tiny, fast to load, exercise the full CPU backend + KleidiAI paths. They currently live on R9
(~/models/MiniCPM5/) — transfer needed, or re-download. Then Qwen4-35B UD-IQ4_XS (~20 GB, fits 62 GB with
headroom; NO swap — size it) as capstone.
**Build:** `-DGGML_CPU=ON -DGGML_CPU_KLEIDIAI=ON -DCMAKE_BUILD_TYPE=Release` (+ native compiler; patches
0001-0003 make the KleidiAI path build/switch cleanly). A/B via GGML_CPU_KLEIDIAI=0/1 (patch 0003).
**Preflight (every row stamped):** `r1-power.sh status` (A720 domains at OPP ceilings, A520 schedutil);
governor = performance on big domains; THP: `/sys/kernel/mm/transparent_hugepage/enabled` (test madvise vs
always); `/proc/cpuinfo` per-core flags (verify sve2/dotprod/i8mm presence — big vs LITTLE); memtester screen
(64 GB-unit corruption report); fan policy active (auto-performance under load); nothing else loaded.
**Pinning experiments:** taskset A720-cluster-only vs all-12 (vendor recommends disabling A520 for multicore);
record both.
**Matrix:** llama-bench pp2048/tg128 r≥2 on 1B → 2B → 35B; record tg vs a bandwidth-bound ceiling estimate
(DDR5 dual-channel ≈ 80-90 GB/s theoretical → 1B-Q4 ≈ ~0.6 GB/token active ≈ >100 t/s ceiling; 2B ≈ ~50-60;
35B-A3B Q4 active ≈ ~2 GB/token ≈ ~30-40 t/s) — decode on this box is MEMORY-BOUND, prefill compute-bound.

## 5. Top-5 ARM levers to research (forum-verifiable)
1. **KleidiAI upstream status** — GGML_CPU_KLEIDIAI in llama.cpp: which release introduced/maintains it, current
   SVE2/i8mm kernel coverage for A720-class cores, ARM's kleidiai repo release notes. (Fleet already carries
   0001-0003 patches → path is proven; question is upstream drift.)
2. **SVE2 vs NEON dispatch + heterogeneous risk** — A720 expected SVE2+DotProd+i8mm; A520 (little) expected
   WITHOUT SVE — verify on-board via /proc/cpuinfo and confirm llama.cpp doesn't compile SVE-only kernels that
   crash/misrun when scheduled on LITTLE. Forum: llama.cpp ARM SVE2 discussions.
3. **CIX AIPU NPU reality-check** — no known upstream llama.cpp AIPU backend; check cixtech GitHub for any LLM
   stack / ONNX-runtime path. Assume CPU-only until proven otherwise. (Websearch for this came up empty today.)
4. **Memory-bandwidth ceiling** — measure with dense-small-model tg (leverage #1 bench plan); forum/MS-R1
   reviews for actual DDR5 speed configs (determines whether 35B decode is bandwidth-capped ~30-40 t/s).
5. **big.LITTLE scheduling/pinning** — taskset/BIOS CPU-disable experiments; forum: ARM big.LITTLE llama.cpp
   pinning threads. Complements preflight governor/THP checks.

**Honesty flag:** items 2-3 feature claims (A720 SVE2/DotProd/i8mm; A520 lacks SVE) are from prior knowledge —
websearch returned nothing usable today (2026-12-19); verify against ARM TRMs and /proc/cpuinfo on the board.