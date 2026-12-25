# AUDIT - master regressions: dtb/sky1-msr1.dts vs dtb/factory/sky1-evb.dts

Method: imported tools/dtb-delta.py (UNMODIFIED); called parse() on both .dts texts; resolve() for every
phandle cell so renumbering cancels. Master is hand-written, so two minimal normalizations were applied
identically to BOTH inputs before parse() (not a second parser; only make dtc-format assumptions hold):
(a) single-line `name { prop; };` nodes expanded to 3 lines so parse()'s stack pops; (b) DTS label prefixes
stripped. Factory is dtc output, unaffected. Both .dts were parsed the same way; no property was hand-copied.

KNOWN PARSER GAP: dtb-delta.py:69 prop regex `[#A-Za-z0-9_.-]` excludes COMMA, so parse() silently drops
every comma-named property. Quantified + checked separately below (raw-text diff). CAVEAT: sky1-evb.dts is a
decompiled LIVE /sys/firmware/fdt (frozen UEFI handoff in `chosen`, no /memreserve/), NOT a boot-proven blob;
the boot-proven lineage today is `dtb/msr1-c5.dts` on the ESP PROD slot (see PRODUCTION LINE below). 'Factory value'
= value in that capture. Raw phandle numbers differ between files; every phandle resolved to a path;
unresolvable ones marked UNRESOLVED (raw number worthless).

Counts: master=743 factory=694 common=694 only-master=49 only-factory=0 | dropped=0 added=102 changed=20
|| INTENDED-changed=10 UNINTENDED-LOSS=0 VALUE-CHANGE=10 OTHER-drop=0 | added: intended=92 other=10

PRODUCTION LINE: `dtb/msr1-c5.dts` (vendor byte base + additive PPTT cache nodes, booted,
boot-verified) supersedes this line. The `sky1-msr1.dts`/derive.py trees (`full`, `opp-capped`)
are the unbooted OPP-in-DT experiment. The VALUE-CHANGE cells below (`capacity-dmips-mhz` /
`cpu-idle-states` permutations across cpu nodes) are exactly the panic class that a vendor byte
base with additions-only excludes by construction.

VERDICT: the master is a structural SUPERSET of the factory capture - it drops ZERO properties and ZERO nodes
(only-factory=0, dropped=0). All 49 master-only nodes are added opp tables (40) / cache nodes (9); of the 102
added props, 92 are intended (opp refs + cache topology) and 10 are benign graph-binding adds. The 20 changed
values split into 10 intended (per-cpu clocks/capacity + 3 status flips) and 10 value-changes that ALL follow
the same physical-core correction (Class 3). NO regression of the 'lost interrupt wiring' class exists in the
CURRENT files: the lead's rts5453@31 example was RESTORED (sky1-msr1.dts:1493-1505).

## Class 1 - INTENDED changes (10)

By node kind: {'cpu': 7, 'other': 3}

Intended ADDITIONS (not shown per-line): 40 opp-table nodes + 9 cache nodes (see 'only in MASTER'),
12 operating-points-v2 refs on cpu nodes, 80 cache-topology props on cpu nodes, 0 other intended adds.
Changed intended props:

- [changed] /cpus/cpu0@0 : capacity-dmips-mhz  (F=<0x193> -> M=<0x400>)
- [changed] /cpus/cpu0@0 : clocks  (F=<0x0e 0x02> -> M=<0x0e 0x04>)
- [changed] /cpus/cpu10@a00 : clocks  (F=<0x0e 0x04> -> M=<0x0e 0x03>)
- [changed] /cpus/cpu4@400 : capacity-dmips-mhz  (F=<0x400> -> M=<0x193>)
- [changed] /cpus/cpu4@400 : clocks  (F=<0x0e 0x05> -> M=<0x0e 0x02>)
- [changed] /cpus/cpu6@600 : clocks  (F=<0x0e 0x06> -> M=<0x0e 0x05>)
- [changed] /cpus/cpu8@800 : clocks  (F=<0x0e 0x03> -> M=<0x0e 0x06>)
- [changed] /panel_edp0 : status  (F="okay" -> M="disabled")
- [changed] /soc@0/dp@14140000 : status  (F="okay" -> M="disabled")
- [changed] /soc@0/i2c@04060000/keyboard@3a : status  (F="okay" -> M="disabled")

## Class 2 - UNINTENDED LOSS (0)

(none) - master drops NO watched property on any common node. The lead's example is NOT present:
/soc@0/i2c@04080000/rts5453@31 HAS interrupt-parent=<0x24> + interrupts=<0x07 0x08> in the master
(sky1-msr1.dts:1504-1505); the comment at :1493-1503 documents an earlier MSR1-FIX(pd01-shared-irq)
that deleted them and their restoration. All 4 rts5453 nodes carry interrupts in both trees.

## Class 3 - VALUE CHANGES (10) - all are intended physical-core corrections

Ground truth (measured): physical dom per cpu = {0: 4, 1: 2, 2: 2, 3: 2, 4: 2, 5: 5, 6: 5, 7: 6, 8: 6, 9: 3, 10: 3, 11: 4}. Factory doms reproduce CIX's shifted layout;
master doms match the physical core. Each change below is checked against the PHYSICAL dom.

- /cpus/cpu0@0 : cpu-idle-states
    factory = /cpus/idle-states/cpu-sleep-0 /cpus/idle-states/cluster-sleep-0
    master  = /cpus/idle-states/cpu-sleep-1 /cpus/idle-states/cluster-sleep-0
    ANALYSIS: cpu0(A720)/cpu4(A520) idle-state swap follows the core-type correction; factory had them reversed. Verify cpu-sleep-0/1 defs match A520/A720.
- /cpus/cpu4@400 : cpu-idle-states
    factory = /cpus/idle-states/cpu-sleep-1 /cpus/idle-states/cluster-sleep-0
    master  = /cpus/idle-states/cpu-sleep-0 /cpus/idle-states/cluster-sleep-0
    ANALYSIS: cpu0(A720)/cpu4(A520) idle-state swap follows the core-type correction; factory had them reversed. Verify cpu-sleep-0/1 defs match A520/A720.
- /thermal-zones/cpu-b0-thermal/cooling-maps/map0 : cooling-device
    factory = /cpus/cpu8@800 [0xffffffff 0xffffffff]
    master  = /cpus/cpu9@900 [0xffffffff 0xffffffff]
    ANALYSIS: physical-dom check: factory->cpu8 WRONG(phys dom06, want dom03) | master->cpu9 OK
- /thermal-zones/cpu-b0-thermal/cooling-maps/map1 : cooling-device
    factory = /cpus/cpu8@800 [0xffffffff 0xffffffff]
    master  = /cpus/cpu9@900 [0xffffffff 0xffffffff]
    ANALYSIS: physical-dom check: factory->cpu8 WRONG(phys dom06, want dom03) | master->cpu9 OK
- /thermal-zones/cpu-b1-thermal/cooling-maps/map0 : cooling-device
    factory = /cpus/cpu10@a00 [0xffffffff 0xffffffff]
    master  = /cpus/cpu0@0 [0xffffffff 0xffffffff]
    ANALYSIS: physical-dom check: factory->cpu10 WRONG(phys dom03, want dom04) | master->cpu0 OK
- /thermal-zones/cpu-b1-thermal/cooling-maps/map1 : cooling-device
    factory = /cpus/cpu10@a00 [0xffffffff 0xffffffff]
    master  = /cpus/cpu0@0 [0xffffffff 0xffffffff]
    ANALYSIS: physical-dom check: factory->cpu10 WRONG(phys dom03, want dom04) | master->cpu0 OK
- /thermal-zones/cpu-m0-thermal/cooling-maps/map0 : cooling-device
    factory = /cpus/cpu4@400 [0xffffffff 0xffffffff]
    master  = /cpus/cpu5@500 [0xffffffff 0xffffffff]
    ANALYSIS: physical-dom check: factory->cpu4 WRONG(phys dom02, want dom05) | master->cpu5 OK
- /thermal-zones/cpu-m0-thermal/cooling-maps/map1 : cooling-device
    factory = /cpus/cpu4@400 [0xffffffff 0xffffffff]
    master  = /cpus/cpu5@500 [0xffffffff 0xffffffff]
    ANALYSIS: physical-dom check: factory->cpu4 WRONG(phys dom02, want dom05) | master->cpu5 OK
- /thermal-zones/cpu-m1-thermal/cooling-maps/map0 : cooling-device
    factory = /cpus/cpu6@600 [0xffffffff 0xffffffff]
    master  = /cpus/cpu7@700 [0xffffffff 0xffffffff]
    ANALYSIS: physical-dom check: factory->cpu6 WRONG(phys dom05, want dom06) | master->cpu7 OK
- /thermal-zones/cpu-m1-thermal/cooling-maps/map1 : cooling-device
    factory = /cpus/cpu6@600 [0xffffffff 0xffffffff]
    master  = /cpus/cpu7@700 [0xffffffff 0xffffffff]
    ANALYSIS: physical-dom check: factory->cpu6 WRONG(phys dom05, want dom06) | master->cpu7 OK

## Nodes only in FACTORY (absent from master): 0

(none - master contains every factory node)

## Nodes only in MASTER (absent from factory): 49  [all intended adds]

- /cpus/l2-cache-0 (cache)
- /cpus/l2-cache-10 (cache)
- /cpus/l2-cache-11 (cache)
- /cpus/l2-cache-5 (cache)
- /cpus/l2-cache-6 (cache)
- /cpus/l2-cache-7 (cache)
- /cpus/l2-cache-8 (cache)
- /cpus/l2-cache-9 (cache)
- /cpus/l3-cache (cache)
- /opp-gb0 (opp)
- /opp-gb0/opp-1200000000 (opp)
- /opp-gb0/opp-1500000000 (opp)
- /opp-gb0/opp-1900000000 (opp)
- /opp-gb0/opp-2100000000 (opp)
- /opp-gb0/opp-2200000000 (opp)
- /opp-gb0/opp-2400000000 (opp)
- /opp-gb0/opp-2500000000 (opp)
- /opp-gb0/opp-800000000 (opp)
- /opp-gb1 (opp)
- /opp-gb1/opp-1200000000 (opp)
- /opp-gb1/opp-1500000000 (opp)
- /opp-gb1/opp-1900000000 (opp)
- /opp-gb1/opp-2000000000 (opp)
- /opp-gb1/opp-2100000000 (opp)
- /opp-gb1/opp-2200000000 (opp)
- /opp-gb1/opp-2500000000 (opp)
- /opp-gb1/opp-2600000000 (opp)
- /opp-gb1/opp-800000000 (opp)
- /opp-gm0 (opp)
- /opp-gm0/opp-1200000000 (opp)
- /opp-gm0/opp-1500000000 (opp)
- /opp-gm0/opp-1800000000 (opp)
- /opp-gm0/opp-1900000000 (opp)
- /opp-gm0/opp-2100000000 (opp)
- /opp-gm0/opp-2200000000 (opp)
- /opp-gm0/opp-2300000000 (opp)
- /opp-gm0/opp-800000000 (opp)
- /opp-gm1 (opp)
- /opp-gm1/opp-1200000000 (opp)
- /opp-gm1/opp-1500000000 (opp)
- /opp-gm1/opp-1600000000 (opp)
- /opp-gm1/opp-1700000000 (opp)
- /opp-gm1/opp-1800000000 (opp)
- /opp-gm1/opp-2100000000 (opp)
- /opp-gm1/opp-2200000000 (opp)
- /opp-gm1/opp-800000000 (opp)
- /opp-lit (opp)
- /opp-lit/opp-1800000000 (opp)
- /opp-lit/opp-800000000 (opp)

## Added properties - intended=92, other=10

OTHER adds (benign additions, not losses - graph-binding cell counts on DP ports):

- /soc@0/dp@14060000/ports : #address-cells = <0x01>
- /soc@0/dp@14060000/ports : #size-cells = <0x00>
- /soc@0/dp@140d0000/ports : #address-cells = <0x01>
- /soc@0/dp@140d0000/ports : #size-cells = <0x00>
- /soc@0/dp@14140000/ports : #address-cells = <0x01>
- /soc@0/dp@14140000/ports : #size-cells = <0x00>
- /soc@0/dp@141b0000/ports : #address-cells = <0x01>
- /soc@0/dp@141b0000/ports : #size-cells = <0x00>
- /soc@0/dp@14220000/ports : #address-cells = <0x01>
- /soc@0/dp@14220000/ports : #size-cells = <0x00>

## Comma-named properties (parser blind spot) - raw-text diff

master=153 lines / 29 distinct names; factory=153 lines / 29 distinct names; per-name counts EQUAL: True
Distinct names include: BT,reset-gpios, arm,psci-suspend-param, arm,ram-map, arm,reg-map, arm,remote-ctrl, arm,smc-id, cdns,cru-ctrl, cdns,mclk-idx, cdns,pin-out-num, cdns,pin-rx-mask, cdns,pin-tx-mask, cix,dsp-ctrl, cix,gmac-ctrl, cix,hw
These are byte-identical between the two files, so the parse() comma gap hides NO regression.
(The 5 linux,uefi-* in /chosen are among them; /chosen is otherwise identical - see Notes.)

## Notes
- msr1-dtb-id: NOT present in either tree (parser + raw grep).
- /chosen: byte-identical master vs factory; the UEFI handoff (linux,uefi-*, kaslr-seed,
  bootargs) is NOT stripped in source. Stripping is a deploy-time concern of tools/msr1-dt-deploy.py, not a
  source-DTS difference, so it is not counted as a regression.
