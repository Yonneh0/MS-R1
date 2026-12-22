# Post-reflash re-application ledger — every README item, checked against the board

Operator reflashed the MS-R1's **firmware** to factory on 2026-12-22 ("restoring the video mappings that
you destroyed"). Everything this project had deployed to the OS had already been lost once by the earlier
OS re-image, so this ledger re-walks **every claim in [README.md](../README.md)** against the live board
and records: re-applied / verified-already-there / **deliberately not re-applied** / open.

Probed 2026-12-22 06:30–07:05 UTC, board `r1` (`machine-id e1b5ef6c5c2d`), boot = GRUB entry 2
DT-nicfix (`acpi=off efi=noruntime console=ttyAMA2 root=PARTUUID=9b09cd6c-…`). Two read-only audits back
this file: [audit/2026-12-22-doc-vs-board.md](audit/2026-12-22-doc-vs-board.md) (99 claims) and the
tree/strata audit summarised in §4 below.

## 1. Re-applied or verified on the board

| README item | Live state now | How it was re-established | Read-back command |
|---|---|---|---|
| Memory **6400 MT/s** (rabbit-hole 1) | ✅ live, survived the firmware flash (memconfig lives in SPI, not the OS) | not needed — verified | `dmidecode -t 17 \| grep 'Configured Memory Speed'` (expect 4 × 6400) |
| Firmware = Q3-era (rabbit-hole 3) | ✅ BIOS `1.0`, release date **11/17/2026** — README said 03/12/2026, corrected | operator's factory flash | `dmidecode -s bios-version -s bios-release-date` |
| Boot entry 2 = DT-nicfix (fleet card, [boot-chain.md](boot-chain.md)) | ✅ running with exactly those parameters; 27 DTBs present on the ESP | survived | `cat /proc/cmdline` · `ls /mnt/esp.chk/*.DTB \| wc -l` |
| `getty@tty1` autologin removed (Constraints) | ✅ override dir absent, backup still at `/root/backups/20261222/getty-tty1-autologin.conf` | survived | `ls /etc/systemd/system/getty@tty1.service.d 2>&1` |
| Performance posture (devfreq ceilings, deep idle off) | ✅ `r1-performance.service` active(exited) since boot, re-applies itself; log reports `cpufreq absent … CPU cpufreq policies: 0` | re-deployed this session (`/root/bench/r1-performance.sh`) | `systemctl status r1-performance` · `cat /run/r1-performance.stamp` |
| llama.cpp engine for the CPU lane | ✅ `b13150` / `ea4b00caf`, GCC 12.2.0, `build-cpu/bin/{llama-server,llama-cli,llama-bench}` | re-deployed + built (`/usr/local/sbin/msr1-build-cpu.sh`) | `/home/llama/llama.cpp/build-cpu/bin/llama-bench --version` |
| Models staged sha-verified | ✅ `/srv/models/MiniCPM5-1B/MiniCPM5-1B-Q4_K_M.gguf`, `/srv/models/Qwen4-35B-A3B/` | survived | `ls -la /srv/models/*/` |
| `llama-serve.service` staged | ✅ present, **disabled**, uid 999 `llama`, MODELDIR `/srv/models` | re-staged | `systemctl is-enabled llama-serve` |
| NPU stack (rabbit-hole 7) | ✅ `/dev/aipu` 10:115, `aipu`+`amvx` loaded, `libnoe.so`/`libaipudrv.so` present | survived | `ls -l /dev/aipu · lsmod \| grep -E 'aipu\|amvx'` |
| Both RTL8127 enumerate (nicfix) | ✅ `0002:01:00.0` + `0003:31:00.0`, `enP2p1s0` up at 2500 Mb/s | survived | `lspci \| grep -i 8127 · ip -br link` |
| RAM 62 GiB / no swap / Kingston NVMe | ✅ | survived | `free -b · lsblk` |

## 2. Deliberately NOT re-applied (operator decisions, 2026-12-22)

These are recorded so nobody "restores" them later.

| Item | Decision | What replaced it |
|---|---|---|
| **Host firewall** `msr1-netwall.service` (iptables-legacy INPUT DROP, tcp/22+5201 allow-list) | **Removed, not to be re-applied.** It broke iperf3 in practice (control port 5201 allowed, iperf3 data port 5202 dropped) and was never asked for. | Box is back to factory posture: `-P INPUT ACCEPT`, zero rules, both families. Unit + script removed from the board (`/root/backups/20261222-restore/`), tooling removed from the repo. |
| **`iperf3.service`** | **Restored, enabled + running** (it had been blocked end-to-end by the above). | Verified by measurement: 4-stream test from X1 → `10.255.0.2` = **1.53 Gbit/s**. |
| **Lockdown pass** (`msr1-lockdown.sh`: apt/packagekit timers, ModemManager, cix-audio-switch, avahi, nftables disabled; `nullok` stripped from PAM) | **Reverted.** Out of scope for the task at hand. | All seven units restored to factory enabled-state (`nftables` enabled-but-fails, as shipped); `/etc/pam.d/common-auth` restored from backup (`nullok` present, as shipped); script moved off `/usr/local/sbin`. |
| **OS fan policy** (`cix-fan-policy.service`, `/sys/cix_fan/mode` writes, `/run/msr1-fan-demand`) | **Retired — cannot work here, and must not be re-invented as a poller.** | [cooling.md](cooling.md): the fan curve is PM-firmware data, mode is set by UEFI setup at every boot; on a DT boot the ACPI-only driver never binds. `bench/cix-fan-policy.sh` deleted; the `--fan` branch removed from `bench/mali-thermal-gate.sh`. |
| **Mali thermal monitor** (`msr1-gpu-thermal-monitor.service`, `mali-thermal-gate.sh` deployed) | **Not re-deployed.** Its sensor (`\_SB_.TZGT` / `acpitz`) and its fan kick do not exist on this boot; the surviving control is the firmware's own 85 °C passive trip. | GPU zone on the DT boot is `gpu0-thermal`; if the Mali is ever used for sustained work, re-instate the gate with `--type gpu0-thermal` and no fan action. |
| **`mali_kbase` neutralisation** (blacklist + `install /bin/false` + `dpkg-divert` + out-of-tree `.ko`) | **Not re-applied, and no longer the right shape.** Factory image loads `mali_kbase` at boot with default parameters *and the board is stable* (uptime 3 h+, `enable_sky1_power_model=Y`, `/dev/mali0` present) — because the crash needs the Q3 **ACPI DSDT** `tzgt` binding, and this boot is `acpi=off`. | The safety rule is now **boot-mode-qualified** in [mali-kbase.md](mali-kbase.md) and FACTS §6: default-parameter load is forbidden on an **ACPI** boot, and is the shipped, working configuration on the DT boot. |

## 3. Re-created because the tooling itself was lost

`msr1-esp-rw/-ro/-stage/-check` and `/etc/msr1/boot-policy.md` existed only on the board, so the OS
re-image deleted them while README still advertised them. They are back in the repo under
[`../../bench/esp/`](../../bench/esp) and deployed to `/usr/local/bin/`; the policy file is at
`/etc/msr1/boot-policy.md`. Verify: `ls /usr/local/bin/msr1-esp-* · cat /etc/msr1/boot-policy.md`.

## 4. Documentation corrections made alongside this ledger

- Fleet card `C:\Projects\docs\hardware\R1.md`: firewall section, clocks row, cooling row, mali row,
  services table (3 of 4 rows were wrong), 13 dead `Paths` entries, firmware date, and the Type-C/PD
  paragraphs (PD chips are ACPI-only, absent under DT) — all rewritten to the live state or removed.
- `README.md`: status-line chain "Q3 + mali neutralized → V100 ENUMERATED" is **not** current (see §5);
  rabbit-hole 12 (`/sys/cix_fan` + `acpitz`) replaced with a pointer to [cooling.md](cooling.md);
  four-questions #4 (thermal monitor) marked retired.
- **Strata references, inventoried before touching anything**: 34 files carry the word; **~170 of ~175
  occurrences are the genuine provenance** the operator allows — the `feat/strata-backport` series
  (`patches/strata/series/0001–0008`), its portability record, its bench harness and evidence. Actual
  defects were: **~12 citations to `reference/strata/`, a clone that no longer exists** (fixed in
  `reference/README.md` + README tree/bulk tables), and one gratuitous section comment in
  `tools/md-link-check.py` (rewritten). The 39 hits under `C:\Projects\docs` are the fleet's **Strata
  serve lane** — a different, legitimate subject, untouched. Nothing else was swept: renaming genuine
  provenance would only have broken citations.
- Deleted as superseded: `docs/llama-cpp/corrections-2026-12-19.md` (retraction register whose content
  now lives in the corrected docs), `docs/v100/blockers-mine.md` (absorbed), `bench/cix-fan-policy.sh`.

## 5. Open items (what actually remains)

| # | Item | Why it matters | Next action |
|---|---|---|---|
| 1 | **V100 no longer on the bus.** `lspci` → 8 devices, **zero NVIDIA**, `c1:00.0` empty | README's status line and rabbit-hole 6 read "V100 ENUMERATED". The firmware flash plausibly reset the Q3 setup knob **"PCIe 64-bit Window" = 64 G**, or the OCuLink dock is unpowered/uncabled. Nothing in the driver work is lost — but the enumeration claim must not be read as current. | Physical: confirm dock power/cable; then console → re-apply the 64 G window; then `lspci -d 10de:` + `cat /sys/bus/pci/devices/0000:c1:00.0/{resource,BAR1 size}`. |
| 2 | **ESP flash kit is thinner than README says** | ESP `/EFI/UPD/` now holds `FU.efi FUQ.efi mem6400b.bin memcur.bin`. **`backup.bin` (the 8 MiB full-SPI "ultimate rollback") is gone**, as are `memlive.bin`, `pmlive.bin`, `preflash.bin` and the vendor `cix_flash_all2_…20260429.bin`. | The rollback dump **does** exist in this repo: `firmware/r1-spi-backup.bin` (anchor `md5 8f5ac3871a99bf7a92f637f76f64d8e5`). Restore it to the ESP with the esp tools before any future flash; README kit inventory corrected to the measured list. |
| 3 | **ECC read-back disagrees with the docs** | `dmidecode -t 16` says `Error Correction Type: Single-bit ECC`; FACTS §2 says ECC is OFF (`IEcc/WrLEcc/RdLEcc=0`). DMI ECC fields on this platform are already flagged unreliable — settle it from the memconfig blob bits, not DMI. | Decode `IEcc/WrLEcc/RdLEcc` in the live memconfig entry ([../firmware/FLASH-SPEC.md](../firmware/FLASH-SPEC.md)). |
| 4 | **CPU DVFS still dead** (`scmi-cpufreq … err: -19`, no `operating-points-v2` in the live DT) → cores pinned **1.900 GHz**, ~27 % below the spec ladder | Directly caps machine-level inference throughput; also leaves the CPU with no cooling device (only `devfreq-15000000.gpu` exists). | Same root fix as the fan + EC: the **correct MS-R1 tree** (vendor DTS with OPPs, or a DT-bind patch). [power-posture.md](power-posture.md) §2, [kernel-upgrade-6.18.md](kernel-upgrade-6.18.md). |
| 5 | **Video end-state not re-verified after the flash that was supposed to fix it** | `linlon_dp` probes (`enable fb is 0`, via DT) and no `init hpd high` line appears in this boot's log — so the HPD finding is unchanged so far, but the flash changed the firmware and the display claim was its whole point. | Attach a known-good DP/USB-C cable + monitor, `journalctl -k \| grep 'init hpd high'`, then `grub-reboot 2` for fbcon. |
| 6 | MiniCPM5-1B **thread/arch sweep** beyond this matrix; `bq`-wrapped runs for citable rows; fabric-clock plan (rabbit-hole 15) | Throughput levers still unmeasured on this part. | [../llama-cpp/bench-minicpm5-1b.md](../llama-cpp/bench-minicpm5-1b.md) "what is not measured yet". |

## 6. Standing constraint added from this episode

**Never benchmark Qwen4/35B on this board again.** It is explicitly withdrawn from the bench plan: long
unbounded runs on it produced hours of wall time with no captured output. Machine-level work on MS-R1 is
**MiniCPM5-1B only**, run bounded (`timeout`), detached (`systemd-run`), output to a file, one matrix per
session. Recorded in [../llama-cpp/bench-minicpm5-1b.md](../llama-cpp/bench-minicpm5-1b.md).
