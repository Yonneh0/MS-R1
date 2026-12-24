# Post-reflash restore record — what was deliberately NOT restored (2026-12-22)

R1's **firmware** was reflashed to factory on 2026-12-22 ("restoring the video mappings that
you destroyed"); the OS had already been re-imaged once before that. This file is the **one-time
record of what was deliberately left out** of the post-reflash bring-up, so nobody "restores" it
later. It is not a status page. **Current state lives in the live docs** (pointers at the bottom);
read those, not this file, for what R1 is doing now.

Probed 2026-12-22 06:30–07:05 UTC, board `r1` (`machine-id e1b5ef6c5c2d`), boot = GRUB entry 2
DT-nicfix (`acpi=off efi=noruntime console=ttyAMA2 root=PARTUUID=9b09cd6c-…`).

## Deliberately NOT re-applied (decisions, 2026-12-22)

| Item | Decision | What replaced it |
|---|---|---|
| **Host firewall** `msr1-netwall.service` (iptables-legacy INPUT DROP, tcp/22+5201 allow-list) | **Removed, not to be re-applied.** It broke iperf3 in practice (control port 5201 allowed, iperf3 data port 5202 dropped) and was never asked for. | R1 is back to factory posture: `-P INPUT ACCEPT`, zero rules, both families. The unit and its script are off the machine, and the netwall tooling is out of the repo entirely (no firewall script remains here). The fleet card's inbound-filter section was deleted to match. |
| **`iperf3.service`** | **Restored, enabled + running** (it had been blocked end-to-end by the above). | Enabled + active on tcp/5201. Throughput was **not** re-measured after the restore — do not quote a number for it. |
| **Lockdown pass** (`msr1-lockdown.sh`: apt/packagekit timers, ModemManager, cix-audio-switch, avahi, nftables disabled; `nullok` stripped from PAM) | **Reverted.** Out of scope for the task at hand. | All seven units restored to factory enabled-state (`nftables` enabled-but-fails, as shipped — `nf_tables` is not in this kernel); `/etc/pam.d/common-auth` restored from backup (`nullok` present, as shipped); script off `/usr/local/sbin`. |
| **OS fan policy** (`cix-fan-policy.service`, `/sys/cix_fan/mode` writes, `/run/msr1-fan-demand`) | **Retired — cannot work here, and must not be re-invented as a poller.** | [cooling.md](platform/cooling.md): the fan curve is PM-firmware data and the mode is re-asserted by UEFI at every boot; on a DT boot the ACPI-only driver never binds, so `/sys/cix_fan` does not exist. The fan-policy script is deleted from the repo, and the dead `--fan` branch is removed from `bench/mali-thermal-gate.sh` (it wrote to a node that cannot exist on this boot). |
| **Mali thermal monitor** (`msr1-gpu-thermal-monitor.service`, `mali-thermal-gate.sh` deployed) | **Not re-deployed.** | Its old sensor (`\_SB_.TZGT` / `acpitz`) and its fan kick do not exist on this boot; the surviving control is the firmware's own passive trip. If the Mali is ever used for sustained work, re-instate a gate against the real DT zone (`gpu0`) with **no** fan action. |
| **`mali_kbase` neutralisation** (blacklist + `install /bin/false` + `dpkg-divert` + out-of-tree `.ko`) | **RESOLVED 2026-12-22 — the cmdline blacklist is REMOVED; `mali_kbase` now loads.** | The blacklist was a band-aid for the Q3 `tzgt` thermal-zone defect (the ACPI boot-loop source). After the operator's **factory reflash** that defect is gone, and on the DT-nicfix boot the GPU `power_model@0` node reads `thermal-zone = "gpu1-thermal"`, which **exists and is registered** (`thermal_zone2`), so `thermal_zone_get_zone_by_name()` resolves — no `-517`, no NULL-deref, no loop. `module_blacklist=mali_kbase` was stripped from all GRUB entries and the box rebooted to verify: `mali_kbase` binds (`Probed as mali0`), `/dev/mali0` present, `cooling_device0 = devfreq-15000000.gpu` present, OPP table to 1 GHz, dmesg clean. Pre-change GRUB.CFG backed up at `/root/GRUB.CFG.pre-mali-unblacklist`. The Q3 board-safety rule still governs any move back to Q3 firmware — see [mali-kbase.md](platform/mali-kbase.md) and FACTS §6. |

## Standing constraint (from this episode)

**Never benchmark Qwen4/35B on this machine again.** It is explicitly withdrawn from the bench plan:
long unbounded runs on it produced hours of wall time with no captured output. Machine-level work on
R1 is **MiniCPM5-1B only**, run bounded (`timeout`), detached (`systemd-run`), output to a file, one
matrix per session. The record (KNOWN-BAD BASELINE) and the rule live in
`C:\Projects\llama\docs\bench-minicpm5-1b.md`; the policy statement is in
[../bench/README.md](../bench/README.md) §STANDING POLICY.

## Where current state lives (read these, not this file)

- **README.md** status line + **FACTS.md** — consolidated board state, firmware, memory, Mali, V100.
- **firmware/FLASH-HISTORY.md** — the flash ledger (E0…E17) and the PMCF-version identity method.
- **platform/cooling.md** — fan is PM-firmware owned; 13 named DT zones; no `/sys/cix_fan`.
- **platform/power-posture.md** — what is controllable: cpufreq via `msr1-scmi` built-in ladder, idle states, devfreq ceilings, `r1-performance.service`.
- **platform/mali-kbase.md** + **platform/opencl-mali-on-the-r1.md** — boot-mode-qualified `mali_kbase` rule; the DT-boot working configuration.
- `C:\Projects\llama\docs\bench-minicpm5-1b.md` — the only supported benchmark target and its record.
