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

Build only from `dtb/` sources through `tools/msr1-dt-build.sh`, whose `check` gate compares the semantic
diff, requires `reg_format=0`, and compares `reserved-memory` content against a live capture. `[MEASURED]`
the current lineage has no `/memreserve/` directives at all and its `reserved-memory` children (42 lines,
incl. `audio_alsa@d0000000` `no-map`) are identical to the running tree — so that failure mode cannot
recur through this pipeline. Capture a reference with
`dtc -I dtb -O dts /sys/firmware/fdt -o dtb/live-entry6.dts`.
