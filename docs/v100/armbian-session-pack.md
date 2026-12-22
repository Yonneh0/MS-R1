> Provenance (2026-12-22): the `/root/b60/` paths in this record are historical. `/root/b60` was the board bench root when these runs happened; it has since been superseded by `/root/msr1/`. The `b60` name came from the R9 host's Intel Arc Pro B60 cards, not from this MS-R1 machine. Left as written; run provenance is not rewritten.
# ARMBIAN-SESSION-PACK - MS-R1 next physical session (board-time order)

Date: 2026-12-19. Author: usb-ops (delegated by lead). Planning doc - nothing here executed on hardware yet.
Builds ON `Q3-KERNEL-PATHS.md` sec.7 (recommendation) + sec.8 (checklist) - do not re-derive them here.
READ FIRST (local): `Q3-KERNEL-PATHS.md` sec.7/sec.8 | `firmware/FLASH-HISTORY.md` | `V100-Q3-PLAYBOOK.md` sec.2.6+sec.4.3 (abort tables) | `docs\platform\recovery-runbook.md` | `firmware\MEM-6400.md` + `firmware\FLASH-SPEC.md`.
Board state (as of writing): **factory BIOS 1.0 restored post-flash-event**. **UPDATE (last contact 2026-12-19 ~14:1x EST): the board is now on Q3 + `mali_kbase` blacklist with the V100 enumerated — re-verify actual state at session start; see [../../firmware/FLASH-HISTORY.md](../../firmware/FLASH-HISTORY.md) E14–E15** (FLASH-EVENT RESOLUTION; re-confirmed the same evening after the failed 0429 update attempt — FLASH-EVENT "Second event"); re-flash to Q3 is a deliberate pre-session step, not the standing state. The 6.6.10 hard-reset-at-splash loop was the **Q3-firmware-era** symptom (CRASH-FORENSICS-2026-12-19.md) — on factory the board boots and serves. Memconfig is **5500 stock** (the `-f` restore wiped the 6400 profile; re-apply not run yet). Installed Debian 12 rootfs (kernel 6.6.10-cix); vendor "shell" is fake-locked only (root login normally allowed); board at 10.255.0.2, fixed ethernet to X1 at 10.255.0.3; ssh key `C:\Users\Yonneh\.ssh\id_ai`.

## 0. Constants (verified; re-verify only the two marked LIVE)

| Fact | Value / source |
|---|---|
| ISO | `Armbian_26.11.9_Cix-acpi_trixie_current_6.18.68_minimal.iso` (1,406,130,176 B, built 2026-12-16) |
| URLs | `https://dl.armbian.com/cix-acpi/archive/<file>` (302 -> `https://armbian.chi.auroradev.org/dl/cix-acpi/archive/<file>`) |
| sha256 (sidecar fetched 2026-12-19, identical from both endpoints) | `d3ae1e5a06b09182f8d3ca1234725bc2aeca9ec09ee81cf94b1eaee797943720` |
| Edge contingency ISO | `Armbian_26.11.9_Cix-acpi_forky_edge_7.3.9_hyprland-crypt_desktop.iso` (2,877,782,016 B) |
| Root PARTUUID (historical — superseded by the 2026-12-22 re-flash; live root is now `9b09cd6c-f03a-44f3-8b56-a9ef965e825f`, confirm with lsblk) | `1733039a-9fa3-41c3-944d-85420869d4a8` (Q3-KERNEL-PATHS sec.1/sec.8; docs\03 Rung 2) |
| Disk | NVMe `2646:502d`: p1 = 500M vfat ESP (GRUB.CFG + own Image/initrd copies + backup.bin), p2 = 953.4G ext4 root |
| Vendor boot chain | ESP text `/GRUB/GRUB.CFG` (`set default=1`, timeout 5, 3 entries); kernel Image + initrd boot FROM THE ESP, rootfs /boot does not boot (Q3-KPATHS sec.1) |
| shellaa64.efi sha256 (verified 2026-12-19, matches CE2290...AA9E) | `CE22900F22BCE4E31EDC26ADC7BDB7608ECE852D24370A9CF4095E4A2BE5AA9E` (1,105,920 B, at `docs/v100/`) |
| memconfig | 6400 profile lives in SPI CDCB. History: the Q3 flash was `FU.efi -s ms-r1_2026Q3.bin 7` = type-7-only, which keeps vars/BL/memconfig (FLASH-SPEC:16) — but the same-day **rollback ran `-f backup.bin`, which wipes memconfig** (FLASH-SPEC:19) -> live config is **5500 stock** (MEM-6400.md:58; FLASH-EVENT RESOLUTION; NEEDLE-MTP-CHECKPOINT:67). Re-apply on a board window: `FU.efi -mem mem6400.bin` (~90 s) |

## 1. USB burn on X1 (before board time)

1. Download + verify (PowerShell):
```
Invoke-WebRequest https://dl.armbian.com/cix-acpi/archive/Armbian_26.11.9_Cix-acpi_trixie_current_6.18.68_minimal.iso -OutFile Armbian.iso
Invoke-WebRequest https://dl.armbian.com/cix-acpi/archive/Armbian_26.11.9_Cix-acpi_trixie_current_6.18.68_minimal.iso.sha -OutFile Armbian.iso.sha
Get-FileHash -Algorithm SHA256 Armbian.iso   # must equal d3ae1e5a...43720 (sec.0)
```
2. Write RAW: **Rufus -> select ISO -> choose "Write in DD image mode"** when offered. DECISION + rationale: Armbian docs recommend Armbian Imager for `.img`/`.img.xz` and explicitly do NOT recommend balenaEtcher (decompression-corruption reports); the cix-acpi dl dir has ISOs only (listing fetched 2026-12-19), so Rufus DD mode is the raw-write path. Imager only if it accepts the ISO as custom image AND verifies.
3. Gotcha: after writing, Explorer shows a TINY partition and offers to format - **IGNORE / CANCEL, never format** (Windows cannot see the ext4 root; the stick is fine). Verify in `diskmgmt.msc`: expect a small FAT + a large data partition. Formatting here destroys the write.
4. Second stick (artifacts + rollback, FAT32): copy `shellaa64.efi` (re-verify sha vs sec.0), this pack, `firmware/FLASH-HISTORY.md`, `V100-Q3-PLAYBOOK.md` (readable offline on the bench).

## 2. First-boot automation preset (before board time)

Mechanism VERIFIED 2026-12-19 at docs.armbian.com/user-guide/autoconfig/ (current 26.11): file **`/root/.not_logged_in_yet`** on the boot media's ROOTFS partition (ext4), `key="value"` lines. The old "armbian-firstlogin / armbianconfig on the BOOT partition" convention is NOT current - do not use those names. Unattended needs at least ROOT_PASSWORD + USER_NAME + USER_PASSWORD + DEFAULT_REALNAME; the static-IP block is all-or-nothing ("leaving any value unset will result in a broken config"). Hostname goes in **`/root/provisioning.sh`** (runs once as root after first successful login).

File 1 - `/root/.not_logged_in_yet` (fill the two passwords):
```
PRESET_NET_CHANGE_DEFAULTS="1"
PRESET_NET_ETHERNET_ENABLED="1"
PRESET_NET_WIFI_ENABLED="0"
PRESET_NET_USE_STATIC="1"
PRESET_NET_STATIC_IP="10.255.0.2"
PRESET_NET_STATIC_MASK="255.255.255.0"
PRESET_NET_STATIC_GATEWAY="10.255.0.1"
PRESET_NET_STATIC_DNS="1.1.1.1 1.0.0.1"
PRESET_ROOT_PASSWORD="<root-pw>"
PRESET_USER_NAME="msr1"
PRESET_USER_PASSWORD="<user-pw>"
PRESET_DEFAULT_REALNAME="MS-R1"
PRESET_USER_SHELL="bash"
PRESET_DISABLE_ROOT_SSH_PASSWORD="no"
PRESET_CONNECT_WIRELESS="n"
SET_LANG_BASED_ON_LOCATION="n"
PRESET_LOCALE="en_US.UTF-8"
PRESET_TIMEZONE="America/New_York"
PRESET_KEYBOARD_LAYOUT="us"
```
(10.255.0.1 gateway may not exist on a direct X1<->board link; harmless - same-subnet SSH never needs it. It is set because the docs forbid leaving any static value unset.)

File 2 - `/root/provisioning.sh`:
```
#!/bin/sh
hostnamectl set-hostname ms-r1
```

Placing both files from Windows (WSL2; stick already written per sec.1):
```
wsl --mount \\.\PHYSICALDRIVE2 --bare    # admin PowerShell; disk no. from Get-Disk, VERIFY by size!
wsl lsblk -f                             # note vfat part (e.g. sdc1) and ext4 part (e.g. sdc2)
# create not_logged_in_yet.txt + provisioning.sh in Explorer on the stick's FAT volume, then:
wsl -u root bash -c "mkdir -p /mnt/b /mnt/r && mount /dev/sdc1 /mnt/b && mount /dev/sdc2 /mnt/r && cp /mnt/b/not_logged_in_yet.txt /mnt/r/root/.not_logged_in_yet && cp /mnt/b/provisioning.sh /mnt/r/root/provisioning.sh && chmod 755 /mnt/r/root/provisioning.sh && sync && umount /mnt/b /mnt/r"
wsl --unmount \\.\PHYSICALDRIVE2
```
Fallback if no WSL2: skip the file; at the board the first-run text wizard runs interactively; default root password is `1234` (autoconfig docs table). After login set the static IP manually (sec.4b netplan snippet) + `hostnamectl set-hostname ms-r1`.

## 3. Boot attempt at the board

Pre-power: serial attached + capturing from power-on (UART1 pads back side beside BIOS-flash header, 115200 8N1 - Q3-KPATHS sec.8 step 5; FLASH-EVENT:20 makes this mandatory). V100 card OUT (playbook precondition). Keyboard+HDMI for setup moments. After any AC loss press the power button (EC will not auto-start).

Boot menu ("unknown menu, two candidates" handling): at POST try **F7, then F11, then F12** (EDK2 convention; key not documented locally). If the menu lists two USB-like entries, try the UEFI-named one first; if it resets/hangs, power-cycle (power button) and try the other. If no menu key works: Del/F2 -> Setup -> Boot / **Boot From File** -> `\EFI\BOOT\BOOTAA64.EFI` on the USB. One-shot menu boot, never repoint persistent boot order.

SUCCESS looks like: Armbian MOTD banner on console/serial -> login -> `uname -a` says **6.18.68** (cix) -> from X1 `ssh -i C:\Users\Yonneh\.ssh\id_ai root@10.255.0.2` answers -> success bar (Q3-KPATHS sec.8 step 8): NIC bound (`lspci -k`), dmesg free of SMMU C_BAD_STREAMID / AER storms, 30-min idle+load soak.

ABORT ladder (same reset-at-splash as the 6.6.10 loop, or no boot at all): capture serial first, then:
- **E1**: Setup (Del/F2) -> System Manager -> Soc Configuration -> **SMMU Enable = Disabled** -> save/reboot -> retry USB boot once. Rationale: Q3 enables PCIe SMMU in IORT (patch 0014); this removes the newest variable without touching the kernel (playbook sec.2.6/sec.3.4).
- **E2**: still failing -> **edge 7.3.9** ISO (sec.0 contingency; re-burn stick, re-apply sec.2 preset). Rationale: definitively carries the AER-storm fix 4016 (Q3-KPATHS sec.7); the Dec-17 7.3.9 failure was packaging, not kernel.
- **E3**: both fail -> declare **firmware-agnostic failure** -> rollback: boot the shellaa64 USB (place as `\EFI\BOOT\BOOTAA64.EFI` on FAT32, or Boot From File -> `\shellaa64.efi`). EDK2 shell rules: **single-line commands only, no if/else blocks** (FLASH-EVENT:6 trap). Then: `map -b` -> switch to the board ESP (e.g. `fs1:`) -> locate `FU.efi` (normally `\EFI\UPD\`) and `backup.bin` (on the ESP; md5 anchor FLASH-EVENT:4) -> `FU.efi -f backup.bin` (documented restore path: firmware/FLASH-SPEC.md:19 — `-f` rewrites NVRAM to defaults — + firmware/MEM-6400.md:58; FLASH-EVENT:20). **Status: already executed 2026-12-19** (FLASH-EVENT RESOLUTION) and effectively re-executed by the evening's failed 0429 attempt — E3 is history, kept as the documented procedure. Consequences observed: NVRAM/settings back to defaults, boot entries lost — BootOrder reverted to factory-ish `0000,0002,0001`, USB entry gone (FLASH-EVENT second event; FLASH-SPEC:19); memconfig reset to template = **5500** (MEM-6400:58) -> re-apply `FU.efi -mem mem6400.bin` (~90 s; MEM-6400.md:46) **only on a board window**. Then boot: vendor Debian must POST again (known-good baseline); verify mem speed via sec.5 (reads 5500 until re-apply).

## 4. INSIDE Armbian (success path) - decision tree

### 4.0 Unconditional first (~5 min, before anything else): rescue mount + SMMU question
```
lsblk -o NAME,PARTUUID,SIZE,FSTYPE /dev/nvme0n1     # confirm PARTUUID + p1=vfat/p2=ext4 before trusting
mkdir -p /mnt/r1 /mnt/esp /mnt/art                  # /mnt/art = artifacts stick (note its real mountpoint)
mount -o ro PARTUUID=1733039a-9fa3-41c3-944d-85420869d4a8 /mnt/r1
ls /mnt/r1/boot/ | head
grep -E 'ARM_SMMU|IOMMU' /mnt/r1/boot/config-6.6.10-cix-build-generic
cp /mnt/r1/boot/config-6.6.10-cix-build-generic /mnt/art/    # COPY OUT for the field report
mount /dev/nvme0n1p1 /mnt/esp                       # p1 confirmed vfat 500M first
mkdir -p /mnt/art/r1-esp-backup
cp -a /mnt/esp/GRUB /mnt/art/r1-esp-backup/
cp /mnt/esp/backup.bin /mnt/art/r1-esp-backup/ 2>/dev/null || ls /mnt/art/r1-esp-backup/
```
Read the grep (closes the hypothesis definitively): `CONFIG_ARM_SMMU_V3=y/m` present -> 6.6.10 binds the IORT SMMU -> H1 (SMMU event storm) stays open; absent -> the kernel ignores SMMU nodes -> H1 closed for translation, reset cause is elsewhere (ASPM/boot-perf defaults or panic class). Note: local `reference/q3-research/cix.config` has NO ARM_SMMU_V3 line (only ARM_SMMU_PMU=y) but is an overlay, not proof (V100-Q3-PLAYBOOK sec.3.2) - this grep on the real config is the verdict. If the config file is absent from /boot, record as open item (no other source exists; the vendor system never boots far enough for /proc/config.gz).

### 4a. Sky1-Linux 6.18 .deb INTO the rescued Debian-12 rootfs (OPTIONAL)
DECISION: run only if you choose to keep the vendor rootfs; it and 4b compete for the same disk, and 4b is the primary path (Q3-KPATHS sec.7). If 4b runs, skip 4a entirely (its install would be erased).
```
mount -o remount,rw /mnt/r1
wget -qO /mnt/r1/usr/share/keyrings/sky1-linux.asc https://sky1-linux.github.io/apt/key.gpg
echo "deb [signed-by=/usr/share/keyrings/sky1-linux.asc] https://sky1-linux.github.io/apt sid main non-free-firmware" > /mnt/r1/etc/apt/sources.list.d/sky1-linux.list
mount --bind /dev /mnt/r1/dev && mount -t proc proc /mnt/r1/proc && mount --bind /sys /mnt/r1/sys
chroot /mnt/r1 /bin/bash -c "apt-get update && apt-get install -y linux-image-sky1 linux-headers-sky1"
chroot /mnt/r1 /usr/sbin/update-grub
```
Repo line VERIFIED 2026-12-19 against sky1-linux.github.io/apt: LTS track = `linux-image-sky1` (meta 6.18.9-1; concrete `linux-image-6.18.9-sky1.r1`); key fingerprint 7D7E E7FC 3675 9E50 D5C2 3CB3 48A0 ABF1 0033 6ADB. Caveats: (1) repo targets sid, rootfs is bookworm - kernel debs are usually distro-agnostic but unverified (Q3-KPATHS sec.5.2); if apt chokes, download the .debs and `chroot /mnt/r1 dpkg -i`. (2) If apt DNS fails in chroot: `cp /etc/resolv.conf /mnt/r1/etc/resolv.conf`. (3) BOOT caveat: this board boots Image/initrd FROM THE ESP via text GRUB.CFG (Q3-KPATHS sec.1), so `update-grub` inside the rootfs does NOT rewire booting; to actually boot the new kernel you must stage its Image+initrd onto the ESP (msr1-esp-stage stock payload names, or manual copy) + add a GRUB.CFG menuentry with the proven cmdline: `console=tty0 console=ttyAMA0,115200 earlycon=pl011,0x040d0000 arm-smmu-v3.disable_bypass=0 cma=640M acpi=force pcie_aspm=off root=PARTUUID=1733039a-9fa3-41c3-944d-85420869d4a8 rootwait rw` (template: Q3-KPATHS sec.8 step 6b). DECISION: this session = install + config extraction only; the ESP boot-switch is deferred unless 4b is impossible (too much surgery for one session).

### 4b. Fresh Armbian to NVMe (PRIMARY)
DECISION + rationale: this is Q3-KPATHS sec.7's recommendation (official board family, EvilOlaf MS-R1 evidence behind HeyMeco UEFI, all incident fixes in-tree); the installer handles ESP/GRUB itself; the vendor world stays recoverable (ref image + backups below).
Verified constraint (docs 2026-12-19): `armbian-install` **erases the target disk** - there is NO shrink-and-keep side-by-side for a Linux-only disk (the wizard only offers "Replace the Linux on..."; "next to Windows" is Windows-only). So: back up first, then full install.
Back up BEFORE wiping (from the booted USB):
```
tar -C /mnt/r1 -cf /mnt/art/r1-etc.tar etc
find /mnt/r1/root/b60 -type f -exec sha256sum {} + > /mnt/art/r1-b60-sha256.txt
mkdir -p /mnt/art/r1-b60 && cp -a /mnt/r1/root/b60 /mnt/art/r1-b60/    # only if the stick has room; list+hash above is the documented minimum (models re-stageable, README line 11)
```
Then (ESP backup of 4.0 already done):
```
sudo armbian-install --target /dev/nvme0n1 --boot uefi --fs ext4 --yes
```
(wizard equivalent: the first-run text wizard offers "install to internal drive", type `yes`.) GRUB-overwrite risk: the installer repartitions and writes its own GRUB on the NVMe ESP; the vendor GRUB.CFG/Image/initrd/backup.bin leave the disk - they are safe in `/mnt/art/r1-esp-backup/` + `ref\MS-R1-2025101202-0003301.7z` (re-image path, Q3-KPATHS sec.2.6). Partitions NOT to touch: none survive a full install - that is exactly why the 4.0 + backup steps are mandatory. Power off, remove USB, boot -> Armbian on NVMe.
Post-install checks: `hostname` (should be ms-r1 from provisioning.sh; if not, `hostnamectl set-hostname ms-r1`); network answers at 10.255.0.2 (the preset file may not survive the clone - if DHCP/absent, apply the netplan fallback below). Then add the X1 key:
```
mkdir -p /root/.ssh && chmod 700 /root/.ssh
echo "<paste contents of C:\Users\Yonneh\.ssh\id_ai.pub>" >> /root/.ssh/authorized_keys && chmod 600 /root/.ssh/authorized_keys
```
netplan fallback (if static IP missing; interface = the one with carrier per `ip -br link`, MS-R1 has enp1s0 + enp49s0):
```
cat > /etc/netplan/01-static.yaml <<'EOF'
network:
  version: 2
  ethernets:
    enp1s0:
      addresses: [10.255.0.2/24]
      routes:
        - to: default
          via: 10.255.0.1
      nameservers:
        addresses: [1.1.1.1, 1.0.0.1]
EOF
chmod 600 /etc/netplan/01-static.yaml && netplan apply
```

## 5. memconfig 6400 still live? (verify from inside Linux)
```
dmidecode -t 17 | grep -i speed        # install first if missing: apt-get install -y dmidecode
```
**Re-verified 2026-12-21 — SUPERSEDES THIS LINE *as of that date*: the board then read `Speed: 6400 MT/s` + `Configured Memory Speed: 6400 MT/s`, with `ddrc*_dficlk = 800 MHz` confirming the controller (`FACTS.md` §4; nothing records what re-applied the profile).** The 2026-12-22 whole-SPI recovery re-flash briefly dropped the machine to the **stock 5500 profile** (Speed/Configured `5500 MT/s` ×4, `ddrc*_dficlk` 687 MHz, `ddrc*_aclk` 916 MHz), but type 3 was **re-applied to 6400 the same day** (`FLASH-HISTORY.md` E18, 11:13 UTC, byte-exact read-back). Historical expectation written before that check: `Speed: 5500 MT/s` — the 2026-12-19 `-f` rollback wiped memconfig (FLASH-SPEC:19; MEM-6400:58; NEEDLE-MTP-CHECKPOINT:67 "mem 5500-reverted (expected)"). After a re-apply (`FU.efi -mem mem6400.bin`, ~90 s, MEM-6400.md:46): `Speed: 6400 MT/s` + `Configured Memory Speed: 6400 MT/s` (anchor: firmware\post-oc\postoc-dmi.txt lines 29/35; BENCH1.txt:15). The DMI speed field was verified accurate post-OC even though other DMI fields on this soldered LPDDR5 are unreliable (MEM-6400 fact 2).

## 6. Artifacts to copy OUT on success (field-report appendix -> /mnt/art/)
1. `config-6.6.10-cix-build-generic` full file + the ARM_SMMU grep result (sec.4.0 - already copied).
2. `dmesg | grep -iE 'smmu|pcie|nvme|aer' > /mnt/art/dmesg-armbian.txt` (from the running Armbian).
3. Reboot reason: NO sky1 reboot-reason path is documented in the repo (only the kernel-internal `set_reboot_reason` in the Dec-18 trace, staging\dp\VIDEO-STACK-AUDIT.md:32) -> best-effort: `journalctl -b -1 -p warning > /mnt/art/journal-prev-boot.txt 2>/dev/null` (skip if empty).
4. `ls -la /sys/fs/pstore/ > /mnt/art/pstore-listing.txt`; if `console-ramoops-*`/`dmesg-ramoops-*` exist, copy them (precedent: staging\dp\pstore-oops-dec18.txt).
5. Cheap extras while at it: `uname -a`, `lspci -nnk`, `lsblk -o NAME,PARTUUID,SIZE,FSTYPE` -> one text file each.
Then: stick back into X1 -> copy `/mnt/art/*` into `docs/v100/field-report\<date>\`.

## 7. Web-verification log (2026-12-19, this session)
- (a) `.sha` sidecar: fetched 200 from both dl.armbian.com and the auroradev mirror; hash inline in sec.0.
- (b) First-boot mechanism: docs.armbian.com/user-guide/autoconfig/ - `/root/.not_logged_in_yet` + `provisioning.sh`, directive table as in sec.2.
- (c) Sky1 apt: sky1-linux.github.io/apt live - add-line with `signed-by` + `sid main non-free-firmware` (Q3-KPATHS sec.5.2's shorter line was incomplete); key fingerprint 7D7E...6ADB.
- Writer guidance: docs.armbian.com/getting-started/writing-the-image/ (Imager recommended, Etcher NOT recommended); install path: .../install-to-internal-storage/ (`armbian-install`, erases target disk, `--boot uefi`).
