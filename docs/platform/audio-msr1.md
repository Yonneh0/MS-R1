# MS-R1 audio — topology, panic post-mortem, fix state

`[MEASURED 2026-12-22]` board MS-R1 (P1WSB), kernel 6.6.10-cix-build-generic, DT boot.

## 1. Topology: the jack is HDA, not I2S

- Minisforum block diagram (`minisforum-docs/MS-R1-Docs/Datasheet/MS-R1-P1WSB-Block.png`):
  "HDA Codec" -> "Audio Jack", attached to P1's HDA interface. No I2S codec on the board.
- DSDT `Device (HDA)`, `_HID CIXH6020`, `_CRS` mem 0x070C0000 len 0x10000, irq 0x10A,
  `pinctrl_hda`, `pdb-gpios` -> matches DT node `ipb-hda@070c0000` (`reg = <0 0x70c0000 0 0x10000>`).
- Kernel driver: `sound/pci/hda/hda_cix_ipbloq.c` (azx-based HDA controller), of-match
  `cix,sky1-ipbloq-hda`; codec on the HDA bus is Realtek (ALC256-class), handled by
  `snd-hda-codec-realtek`. The DT's `alc256_codec` node and the sound-node `hda` dai-link
  are vestigial ASoC descriptions that never matched the driver.
- The vendor DTB's I2S audio (RT5682/ALC5682 at i2c-2 addr 0x1a, `codec_alc5682` link,
  `i2s_lp`) is **EVB hardware, absent on the MS-R1**: i2cdetect on bus 2 ACKs nothing
  (neither 0x1a nor the EVB's 0x68 HID), and the block diagram shows no I2S codec.
  Likewise `ec@76` (cros-ec) on i2c-6 is EVB-only: no EC in the MS-R1 ACPI namespace or
  block diagram (power = PMIC1/2 on CSU_PM_I2C), and bus 6 ACKs nothing.

## 2. The 2026-12-22 panic: a pipeline bug, not the DT edits

The audio5 DTB (HDA enabled + phantom nodes disabled) panic-looped three times, early
kernel: no journal boot IDs, no pstore records. The DTB binary diff against the
known-good audio4 tree showed **8582 changed lines**, of which the fatal one:

```
< /memreserve/  0x0000000080000000 0x0000000006000000;   # present in audio4
                                                          # absent in audio5
```

Cause: the DTB was rebuilt from `dtc -I fs /proc/device-tree`. The fs decompile cannot
represent top-level `/memreserve/` reservations, so every rebuild through that path
silently freed reserved memory to the kernel -> early corruption/panic. The intended
edits (status flips, one compatible string, one property removal) are all inert to the
early kernel and were never the cause.

ramoops context: the running kernel DOES have ramoops (`/sys/module/ramoops/parameters/`
exposes mem_address/mem_size/console_size/...; `kernel/fs/pstore/ramoops.ko` in
modules.builtin), but no boot cmdline or DT node ever fed it, so panics recorded
nothing. Entry 5 now carries `ramoops.mem_address=0x83d00000 ramoops.mem_size=0xa0000
ramoops.console_size=0x20000 ramoops.dmesg_size=0x20000 ramoops.pmsg_size=0x8000`
(region = reserved-memory `cix_ramoops@83d00000`), plus `initcall_debug ignore_loglevel`.

## 3. Fix state

- Corrected rebuild: `NICFIX-r2.dtb` (md5 `411bc0731e1ab3938a907ddba10df7cf`), built by
  applying `tools/msr1-dt-audio-fix.py` to the decompile of the known-good audio4 DTB.
  Diff vs known-good = exactly the intended 8 edits; memreserve preserved.
- Staged as `/SKY1-EVB-PROBE.DTB` on the ESP = GRUB entry 5. Default entry 2 remains the
  known-good audio4 DTB until entry 5 is verified booted with audio.
- Promotion path once verified: copy `NICFIX-r2.dtb` over `SKY1-EVB-NICFIX.DTB` (entry 2
  then boots the fixed tree on its next reboot); keep the audio4 backup on the ESP.
- Doctrine added to `tools/msr1-dt-audio-fix.py`: rebuild only from a known-good DTB
  decompile, never from `dtc -I fs /proc/device-tree`.