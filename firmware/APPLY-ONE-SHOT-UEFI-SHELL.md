# Applying a UEFI-shell one-shot on a headless MS-R1 (no serial, no `efibootmgr`)

`[MEASURED 2026-12-22]` — this is the procedure that restored 6400 MT/s, and the reason four
earlier attempts did nothing. Read it before arming anything: every step here was forced by a
failure that is also recorded below. Related: [MEM-6400.md](MEM-6400.md) (what to flash),
[FLASH-SPEC.md](FLASH-SPEC.md) (container/tool spec), [FLASH-HISTORY.md](FLASH-HISTORY.md) (E16/E17).

## 0. Ground rules

* **A tool's own success text is not evidence.** Only a read-back of the written region, or an
  independent hardware counter, proves a flash landed (E16: `update success` four times, flash unchanged).
* **`/sys/firmware/efi/efivars` cannot mount under the default `efi=noruntime` cmdline** — it fails with
  `mount(2) ... Operation not supported`, and `efibootmgr` then reports `EFI variables are not supported
  on this system`. That is a boot-mode consequence, not a permissions problem and not an empty NVRAM.
  Check the mode before any EFI-variable step: `grep -o 'efi=[a-z]*' /proc/cmdline`.
* **`efibootmgr` is not preinstalled but installs fine** (`apt-get install -y -qq efibootmgr`, measured
  2026-12-22 — E18). Older notes here said it "does not exist on the running image", which made people
  hand-encode `BootNext` instead. Prefer the tool.
* The ESP is `/dev/nvme0n1p1` (FAT, ~500 MB). `GRUB` config lives there as `GRUB/GRUB.CFG` — a plain
  text file, editable from Linux, which is how we get an `efi=runtime` boot without touching NVRAM.

## 1. The tool build decides whether anything works

Two open FlashUpdate builds are in `tools/open-flashupdate/`. They are **not** interchangeable:

| build | sha256 | `-r 3` / `-dump` on this firmware | verdict |
|---|---|---|---|
| `FlashUpdate-0312.efi` | `a6d3ffe8bb10d482…5ef6af` | fails: `read firmware header fail`, `status unsupported`; writes the region anyway and prints `status 1 raw entry type 9 update success` | **do not use** — its success text is meaningless |
| `FlashUpdate-Q3.efi` | `504b0082d7d7fe69d6aa846c34b5e50784be51219ea1c28be961df7f02339cf0` | **works** — read back the live type-3 entry (976 B) | use this one |

Verified by running each on the board and comparing the produced file (E17). Stage the good one as
`FUQ.efi` in `EFI/UPD/` beside the blob.

## 2. Cycle: normal boot → runtime boot → shell → normal boot

The shell needs a `BootNext` one-shot; `BootNext` needs efivars; efivars needs a runtime boot;
making a runtime boot needs GRUB. So it is a three-reboot cycle, fully remote:

**Phase A — from normal Linux, stage files and select the permanent runtime entry:**

The menu now carries a **permanent** `EFI-RUNTIME` entry (`boot/GRUB.CFG` entry 4 = entry 0 with
`efi=noruntime` → `efi=runtime` and nothing else), so the config is no longer edited to obtain a runtime
boot — the change is one number, and leaving it there is harmless because that entry is a normal boot of
the same kernel. *(This step used to append a temporary entry and assert `menuentry` counts of 3 then 2;
those constants were wrong for every menu except the one written that day, and the count guard then
answered `NOT_REBOOTING`. Counts are never hard-asserted — read them from the file, per
`docs/platform/boot-chain.md` §5.)*

```sh
mount -o rw /dev/nvme0n1p1 /mnt/esp
cp blob.bin /mnt/esp/EFI/UPD/; cp FlashUpdate-Q3.efi /mnt/esp/EFI/UPD/FUQ.efi
# write startup.nsh (§3)
grep -a "^menuentry '4  EFI-RUNTIME" /mnt/esp/GRUB/GRUB.CFG   # must print the entry line
sed -i "s/^set default=.*/set default=4/" /mnt/esp/GRUB/GRUB.CFG
grep -a '^set default' /mnt/esp/GRUB/GRUB.CFG      # must read: set default=4
grep -ac '^menuentry'  /mnt/esp/GRUB/GRUB.CFG      # BASELINE for the Phase B restore check (write it down)
sync; cd /; umount /mnt/esp && systemctl reboot
```

**Phase B — from the runtime boot, arm the one-shot and restore GRUB** (`[MEASURED]`: works, ~16 s to
come back; 43 efivars present):

```sh
python3 - <<'PY'
import struct
p='/sys/firmware/efi/efivars/BootNext-8be4df61-93ca-11d2-aa0d-00e098032b8c'
open(p,'wb').write(struct.pack('<I',7)+struct.pack('<H',3))   # attrs + u16 boot number 0003
print(open(p,'rb').read()[4:].hex())                          # must print 0300
PY
```

Then restore `set default=0` and verify **while still mounted**, `sync`, `cd /`, `umount`, and only then
`systemctl reboot`. Do the verify-then-reboot in one guarded command so a bad GRUB can never be
rebooted into. The guard checks that both safety entries are still present and that the entry count has
not **decreased** against the Phase A baseline: no cycle may be able to lose a menu entry, least of all
the recovery one.

```sh
BASE=<number printed in Phase A>
D=$(grep -a '^set default' /mnt/esp/GRUB/GRUB.CFG)
N=$(grep -ac '^menuentry' /mnt/esp/GRUB/GRUB.CFG)
grep -aq "^menuentry '0  NORMAL" /mnt/esp/GRUB/GRUB.CFG && grep -aq "^menuentry '1  SAFE" /mnt/esp/GRUB/GRUB.CFG && R=yes || R=no
sync; cd /; umount /mnt/esp
[ "$D" = "set default=0" ] && [ "$R" = yes ] && [ "$N" -ge "$BASE" ] \
  && { echo ARMED_REBOOT; systemctl reboot; } || echo NOT_REBOOTING
```

`Boot0003` is the firmware's own **UEFI Shell** — `FvFile(7c04a583-9e3e-4f1c-ad65-e05268d0b4d1)` — and
`BootNext` is one-shot and self-consuming, so a hang at the prompt cannot loop.

**Do not hard-code the boot numbers, and do not assume the shell is enabled** (both cost a cycle, E18).
After a `-f` recovery flash the firmware regenerates its boot variables, so a BootOrder recorded from an
earlier state is simply wrong; and the shell entry can come back with `LOAD_OPTION_ACTIVE` **cleared**
(no `*` in `efibootmgr -v`), in which case `BootNext` pointing at it is ignored and the cycle silently
reboots Linux and writes nothing. Read them, then enable:

```sh
efibootmgr -v                                  # find the shell's number and note the '*'
efibootmgr -b 0003 -a                          # required if the '*' is missing
efibootmgr -n 0003
od -An -tx1 /sys/firmware/efi/efivars/BootNext-*   # must print 07 00 00 00 03 00
```

Restore the flag afterwards (`efibootmgr -b 0003 -A`) — but note that step needs another runtime boot,
so if the machine has already come back on `efi=noruntime` it cannot be undone then; record it instead.

**Phase C — verify from Linux** (§5) and **clean up** (§6). Expect ~30 s to ~2 min for the shell pass
plus one cold boot.

## 3. `startup.nsh` rules (each cost a wasted cycle)

The firmware auto-runs `startup.nsh` from the ESP root, and EDK2's shell is not POSIX:

* **`if` requires `then` and `endif`.** A one-line `if exist X goto up` is a *parse error for the whole
  file*; the script aborts and the board parks at the prompt.
* **`FS1:`–`FS4:` do not exist** on this firmware: `fs1: is not a valid mapping` **aborts the script**.
  Use `FS0:` only — the ESP is always `FS0:`.
* **Do not rely on `echo … > file` redirection**; it failed with `Unable to redirect file` / `Invalid
  Parameter`. Have the tool itself write files (`-r 3 name.bin`); let the booting Linux read them.
* **`cd` into the kit dir** and use relative names: `FS0:` → `cd EFI\UPD` → `FUQ.efi -mem blob.bin`.
  Absolute paths as tool arguments were not honoured.
* **`reset -cold`** at the end, with a bare `reset` after it in case `-cold` is unsupported.
* Line endings must be **CRLF**. Write the file with a generator (`python3` here-doc), never `printf`
  through PowerShell (E11: an escape ate a `c` and produced `cd FI\UPD`).

Working file (the pass that succeeded):

```
@echo off
FS0:
cd EFI\UPD
FUQ.efi -mem mem6400b.bin
reset -cold
reset
```

## 4. Waiting for the board from Windows

`exec timeoutMs` caps below the reboot, so poll from the client as a background job and break on
first success. Quote care needed: PowerShell→ssh drops embedded quotes, so prefer unquoted patterns
(`grep -c 6400`, not `grep -c "6400 MT/s"`). Never put `exit 1` guards in the polled script — a
transient `mount` failure then masquerades as "board down" (measured: 20 wasted attempts).

## 5. Verification — two independent readings, plus read-back

```sh
dmidecode -t 17 | grep -a Configured | sort | uniq -c      # 4 × "6400 MT/s"
mount -t debugfs none /sys/kernel/debug
grep -a dficlk /sys/kernel/debug/clk/clk_summary | head -4  # 4 × 799999999 Hz (= 6400 MT/s)
```

DMI and the DDRC clock are separate sources; require both. Then re-run the cycle with
`FUQ.efi -r 3 \post.bin` and compare sha256 against the blob you wrote — a byte-exact read-back is
the only proof the region really changed. `[MEASURED 2026-12-22]` post-apply read-back sha256
`01b58add547837f7…de9a935a` == blob written.

## 6. Cleanup — mandatory, every time

`startup.nsh` runs on **any** future shell boot, so a leftover script means a future unplanned write:

```sh
mount -o rw /dev/nvme0n1p1 /mnt/esp
ls /mnt/esp; ls /mnt/esp/EFI/UPD              # confirm exact targets first
rm -f /mnt/esp/startup.nsh                     # + any probe .nsh you added
rm -f /mnt/esp/EFI/UPD/<stale blobs>           # note: kit blobs are in EFI/UPD, NOT ESP root
grep -a '^set default' /mnt/esp/GRUB/GRUB.CFG  # set default=0, entries=2
cd /; umount /mnt/esp
```

Keep in `EFI/UPD/`: `FUQ.efi`, the verified blob, and an untouched copy of the live image as
rollback. Delete blobs of a superseded layout — they are the trap, not the salvage.

## 7. Why the flash is not reachable from Linux

`[MEASURED 2026-12-22]`, checked because "there is usually a `/dev/` for this":

* No `/dev/mtd*`, no `/dev/mtdblock*`, `/sys/class/mtd` empty. No `/dev/efi_capsule_loader`, no
  `fwupd`/`fwupdate` installed. **[CORRECTED 2026-12-22]** the emptiness is a device-tree flag, not a
  hardware/tool/driver wall: the SPI-NOR controller `xspi@04180000` (`cdns,xspi-nor`, child `flash@0`
  `jedec,spi-nor`) is `status = "disabled"`, while the running kernel already has
  `CONFIG_SPI_CADENCE_XSPI=y` + `CONFIG_MTD_SPI_NOR=y` and the driver is registered. Enabling the node
  (plus the `SE_QSPI_*` pinctrl group the vendor uses) yields `/dev/mtd0`. Analysis and the vendor
  node text: [boot-chain.md](../docs/platform/boot-chain.md) §4. Note separately that we already hold
  complete 8 MiB dumps taken through `FlashUpdate.efi -dump`, so no capability was ever missing here.
* ~~Three~~ **Four** Cadence masters in DT: `cdns,spi-r1p6` @ `0x4090000`, `0x40a0000`, `0x8070000`
  (the first two bound to `cdns-spi` with `rohm,dh2228fv` children, the third `status="disabled"`) and
  `cdns,xspi-nor` @ `0x4180000`. The three
  enumerated children are all bound to **`spidev`** with the vendor placeholder compatible
  `rohm,dh2228fv` — raw userspace SPI, not flash. `spi@08070000` has `spi@2_0`/`spi@2_1` child nodes
  that do not enumerate. `spi-nor` is **builtin** (`m25p80` module absent) but nothing describes the
  NOR (`jedec,spi-nor` is nowhere in DT), so there is nothing for it to bind to.
* ESRT exposes one entry (`fw_type=1`, `fw_version=5`, `lowest_supported_fw_version=3`,
  `fw_class 351c9808-4b53-4363-9314-d339386e5685`): the firmware *declares* itself capsule-updatable,
  but the kernel capsule loader is not built and no vendor `.cap` exists.

So writing goes through the SE via `CIX_FW_UPDATE_PROTOCOL`, which the UEFI Shell reaches and Linux
does not. **Not attempted, and not recommended:** unbinding `spidev` and forcing `spi-nor` onto those
chip-selects, or a DT overlay claiming a NOR there. Which master actually holds the boot flash is not
established from Linux, so that is an unguarded path to an unbootable board.
