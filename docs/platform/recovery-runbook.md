# 03 — Recovery runbook (MS-R1)

Ladder from least to most invasive. Every rung preserves the one above it. Static facts live in
`C:\Projects\docs\hardware\R1.md`; this file is the procedure.

## Rung 0 — know the shape before you need it
- Boot policy = ONE text file: `/boot/efi/GRUB/GRUB.CFG` (`set default=1`, timeout 5). Entry 2 = `linlon_dp.enable_fb=1` (experimental).
- One-shot experiment: `grub-reboot N` ONLY. Never repoint `set default=` at unproven kernels; never leave `/boot/grub*/grubenv` behind.
- Backup before ANY ESP edit: `cp /boot/efi/GRUB/GRUB.CFG /boot/efi/GRUB/GRUB.CFG.bak-<stamp>` + `grub-script-check <file>`. ESP is normally ro — stage via `msr1-esp-stage` (stock payload-name list; it manages `manifest.sha256`). `file_write` clears exec bits → `chmod 755`.

## Rung 1 — bad boot self-reverts
`default=1` was never changed → a failed `grub-reboot N` boot returns to the known-good entry on the
next reboot. Power-cycle once (remember: after AC loss the EC will NOT auto-start the SoC unless the
power key is pressed or the internal auto-power-on switch is ON).

## Rung 2 — EFI shell manual boot
The firmware has a built-in UEFI Shell in the boot order. From it:
```
FS0:
Image initrd=\initrd.img-6.6.10-cix-build-generic root=PARTUUID=1733039a-9fa3-41c3-944d-85420869d4a8 rootwait rw console=tty0 console=ttyAMA0,115200 earlycon=pl011,0x040d0000 acpi=force cma=640M
```
(The EFI stub takes the shell command line as the Linux cmdline.) Use to verify hardware/paths while GRUB is broken.

## Rung 3 — off-line ESP fix
Root is NVMe (never remove it from a kernel's feature set). To fix a corrupted ESP without booting
Linux: UEFI Shell (Rung 2) mount + copy from a prepared USB FAT32, or run a live USB. Watch for
rootfs-vs-ESP drift: `/boot/initrd.img-*` on the rootfs is NOT what boots — the ESP carries its own copy.

## Rung 4 — serial console
UART1 pads (back side, beside the BIOS-flash header) / `ttyAMA0` 115200 8N1 carry firmware post-codes
and kernel earlycon. A "dead" box is often just video-path-blind (vendor `linlon_dp` ships
`enable_fb=N`; a black console is the vendor default, not a death).

## Rung 5 — SPI (LAST RESORT)
8 MiB QSPI NOR is **1.8 V** — a 3.3 V CH341A programmer KILLS the part. Recovery flashing is a
bench operation: SOIC-8 clip, 1.8 V adapter, verified image (see `firmware/` for the vendor update
path + mem profile — ANY flash must be followed by re-applying the 6400 MT/s `mem6400.bin` profile
per `firmware/MEM-6400.md`).

## Never-do list (each has burned or would burn this box)
- `rmmod linlon_dp` (or reload trilin/dptx live) → remove-path double `clk_put` oops → CIX DST force-reboot (pstore-proven; see `evidence/pstore/`).
- Booting without NVMe driver / wrong root PARTUUID → silent hang (`rootwait` spins forever).
- Leaving an unproven kernel as GRUB default → indistinguishable from a dead board over SSH.
- Unplugging USB mass-storage while diagnosing a "hang" → stock driver retries a silent device for 8–9 min and mimics a hang.
