# CIX FlashUpdate — container + tool spec (from HeyMeco/edk2-cix-sky1, 2026-12-19)
Repo: github.com/HeyMeco/edk2-cix-sky1 (full open Sky1 EDK2; open FlashUpdate.efi replaces closed v1.05/1.04;
writes via SAME in-firmware driver: CIX_FW_UPDATE_PROTOCOL / FwUpdateProtocolDxe — present in every CIX board firmware)

## Container
- Full-flash image: header at offset 0x100000 (= why vendor bin diffs start there); entries with {type, flash address, length}
- OTA package: header at 0, ControlFlag bit31
- Type table: 1=BootLoader1, 2=BootLoader2(FIP), 3=MemConfig(DDR settings the SE reads), 4=CsuPm(pm_config),
  5=SecureDebug, 7=BootLoader3(UEFI), 100=NVRAM, + SeConfig, SfhFw, TzConfig
- Vendor all2 bin (6,288,062 B): 0-0x100000 = bootloader1 region (identical 1115/0312/0429), header @0x100000

## Tool primitives (one action per call; read-back verify after every write; refuse-on-fail)

**Build matters more than flags — measured 2026-12-22.** `FlashUpdate-0312.efi` cannot read this
board's flash (`read firmware header fail`, `status unsupported` for `-dump`/`-r 3`) yet still writes
the memconfig sector and prints `update success`; `FlashUpdate-Q3.efi` reads it correctly and is the
build to use. **Never treat the tool's success line as proof — always read the region back.**
Arm/run procedure: [APPLY-ONE-SHOT-UEFI-SHELL.md](APPLY-ONE-SHOT-UEFI-SHELL.md).
- `-dump f.bin`  whole 8MiB SPI backup (via NOR flash driver — WORKS IN RELEASE FW; closed tool cannot read)
- `-i`           flash entries table + versions + signing chain (read-only)
- `-r <type> [f]` read ONE entry (default names MemConfig.bin etc.) — **Q3 build only**; also the only
  way to learn the live entry's true size before patching (976 B today, 896 B in December)
- `-s <pkg> 7`   write ONLY type 7 (UEFI) — surgical BIOS update, keeps vars/BL/memconfig. Driver refuses older BL1/BL2.
- `-mem <f>`     write 4KiB DDR-config sector (type 3; must start 'CDCB' at 0x20). The image must match
  the layout the SE expects — a valid-but-wrong-size image is written, reported as success, and then
  ignored. Reset: the verified apply used `reset -cold`; whether a warm reset suffices with a correct
  image is `[UNVERIFIED]`.
- `-pm <f>`      same for CSU_PM (type 4; 'PMCF' at 0xC)
- `-f <pkg> [-n]` full image — NOTE: rewrites Nvram = UEFI settings to defaults (boot entries lost; fallback \EFI\BOOT\BOOTAA64.EFI survives?)
- `-force` overrides start-pattern/downgrade checks (avoid)

## Update flow the closed tool does: FirmwarePackageProgram, progress, RESET after; closed tool: no pre-checks, no read-back.

## OUR PATH (MS-R1, BIOS 1.0 factory)
1. HeyMeco FlashUpdate.efi on ESP -> one-shot shell: `-dump backup.bin`, `-i info.txt`, `-r 3`, `-r 4` = FULL READ-ONLY BACKUP + live MemConfig. (If NOR driver absent in vendor FW -> fall back vendor-efi -f flow; bins already hash-verified vs community sha256 b17ae105..aec6a.)
2. Analyze MemConfig CDCB blob -> find DDR rate field (compare 1115 vs 0429 entries; community datum: 6400 = other unit trained ~6400)
3. BIOS update surgical: vendor 0429 bin via `-s ... 7` (UEFI only, no var wipe) — or full `-f` only if required.
4. Memory ladder: patch MemConfig -> `-mem` -> boot -> verify dmi/memtester/screen -> next notch. Rollback = `-mem` original.
5. PCIe/V100: `-i` + live lspci comparison post-BIOS-update; AER storm fix exists upstream (cix-linux-main #103); 1001-sky1-pcie-x2-fix.patch = strap addr typo — candidates for kernel-side follow-up.
Source docs also in repo: differences.md, man page in repo; build.sh --flash-tool; releases carry prebuilt dist/FlashUpdate.efi.

## Official sources + measured layout (added 2026-12-22)
The whole chain is now mapped against the vendor packaging config and our own 8 MiB dumps, with the
official `cixtech` repos (bios / edk2 trio / `cix_proprietary__cix_firmware` / `cix_package-tool`)
replacing the HeyMeco-only view: [docs/platform/boot-chain.md](../docs/platform/boot-chain.md).
Magics confirmed in our flash: header `AA55AA55`@0x100000 (image_count=8), `CIXBTFF!`@0x188000,
`PMCF`@0x3FC000+0xC, `CIXSECONFIG`@0x3FD000; **no FDT anywhere in the 8 MiB**.
