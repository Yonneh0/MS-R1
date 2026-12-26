# MS-R1 audio — what is on the board, and the DTB rule that keeps boots alive

Kernel 6.6.10-cix-build-generic, DT boot. `[MEASURED 2026-12-22]`

## Topology — the jack is HDA, not I2S

- The 3.5 mm jack sits behind the **HDA controller**: DT `ipb-hda@070c0000` (`reg 0x70c0000+0x10000`,
  ACPI `_HID CIXH6020`), driver `sound/pci/hda/hda_cix_ipbloq.c` → `snd-hda-cix-ipbloq.ko` (installed),
  codec Realtek ALC256-class via `snd-hda-codec-realtek.ko`. The P1WSB block diagram says
  "HDA Codec → Audio Jack"; it draws no I2S codec.
- **The driver's only OF match is `cix,sky1-ipbloq-hda`** (`hda_cix_ipbloq.c:878-882`). The running tree's
  compatible is just `"ipbloq,hda"`, so the controller has *never* bound here. The fix is that compatible
  plus `status = "okay"`; `tools/msr1-dt-patch.py` carries both behind the `ipb-hda-off` guard so it is
  flipped as its own measured step, not smuggled in with the phantom cleanup.
- The EVB I2S stack is absent on this board: rt5682s `codec@1a`, its `codec_alc5682` link, `i2c-hid-dev@68`,
  `keyboard@3a`, the cros-ec `ec@76` and `wlan-poweren` all live on buses that ACK nothing. Check:
  `i2cdetect -y -r <adapter>` — only adapter 3 (RTC 0x32) and 7 (PD pair 0x30/0x31) answer; `ls /dev/snd`
  shows only `timer`; `/proc/asoc/cards` is empty. So **analog audio over I2S is impossible here**, and
  DP/HDMI audio via the `dptx*_audio` links is the only sound path.
- `cix-audio-switch.service` is vendor-shipped, has no live `ExecStart`, and is disabled.

## Doctrine — never rebuild a DTB from the running tree

`dtc -I fs /proc/device-tree` cannot represent top-level `/memreserve/` directives, so any rebuild routed
through it silently returns reserved memory — including the `audio_alsa@d0000000` pool the audio path uses —
to the kernel, which corrupts early boot. That is what made the earlier audio DTB panic-loop; the intended
status flips were never the cause.

Build only from `dtb/` sources through the root `Makefile` (derive → `dtc` → `dtb/gate.py` →
`msr1-dt-deploy.py stage`). The `tools/msr1-dt-build.sh check|try` pipeline credited here in an
earlier revision **never existed**, and with it the claim that a `check` step compared reserved
memory — so treat that sentence as a withdrawn guarantee, not a description.

**Corrected measurement (2026-12-25, read from the three committed trees):** the lineage does
carry a reserve directive — `dtb/sky1-msr1.dts:11`, `dtb/msr1-c5.dts:10`, `dtb/msr1-c7.dts:12` all
say `/memreserve/ 0x0000000080000000 0x0000000006000000` (96 MiB at the base of `memory@80000000`,
i.e. exactly the region whose loss caused the panic-loop). The older "[MEASURED] no `/memreserve/`
directives at all" line was simply wrong — it conflated the `reserved-memory` **node** (42 lines,
including `audio_alsa@d0000000` `no-map`, which is the audio pool) with the top-level **directive**.

What guards it now: `dtb/gate.py` `memreserve-parity`, which reads the compiled artifact and fails
the gate if any `/memreserve/` entry present in `--base-dts` (the master for derived variants, the
round-tripped vendor blob for hand trees) is missing. Added 2026-12-25 and exercised with fixtures,
including the negative case where the directive is dropped — it fails. `make factory-blob` keeps a
second guard on the *baseline* side: it refuses a decompile with no `/memreserve/`.

Capture a live reference with `make factory-live` (= `dtc -I dtb -O dts /sys/firmware/fdt -o
dtb/factory/live.dts`) — never with `dtc -I fs`, which cannot represent the directive.
