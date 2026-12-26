# MS-R1 device-tree build system. One file, one entry point; run it on the board (dtc,
# efibootmgr) in the repo checkout:  make status
# The board home is /usr/src/msr1 and nothing in this file or the docs may point anywhere else:
# /root/msr1 does not exist on the board (verified 2026-12-26, `ls -d /root/msr1` -> no such file),
# and /usr/src/msr1 is what holds the live build/ tree with the last gated artifacts. The Makefile
# is at the repo ROOT because its paths are relative (dtb/, tools/), so the same invocation works
# from a checkout on any machine: the ones without dtc or the ESP simply cannot run the board stages.
#
# Every stage produces a file, so a stage's existence IS its status and make decides what is
# stale. Nothing here remembers state.
#
#   dtb/factory/sky1-evb.dts --tools/msr1-dt-patch.py--> dtb/sky1-msr1.dts   (master; carried by
#                                                                        hand from here, see
#                                                                        master-regen below)
#   master --dtb/derive.py--> build/V.dts --dtc--> build/V.dtb --dtb/gate.py--> build/V.gate
#   gate --(ESP write, TEST slot only)--> build/V.staged --(manual `set default=5`)--> boot
#   -->(read-back)--> build/V.booted
#   Hand-authored trees (dtb/msr1-c5.dts, dtb/msr1-c7.dts) skip derive.py entirely: the .dts in
#   dtb/ IS the source, its own msr1-dtb-id stamp becomes build/<v>.id, and the gate is run with
#   --base-log (inherited vendor defects) + --cache-model (which truth the tree reproduces).
#
# TARGETS
#   make                        derive, compile and gate every variant          [on the board]
#   make check-<variant>        same, one variant
#   make status                 pipeline + ESP/GRUB/BootNext + running kernel   (read-only)
#   make stage-<variant>        copy the gated artifact to the ESP (needs check-<variant>)
#   make select-note-<variant>  print the MANUAL GRUB edit for one TEST boot (this is the only
#                               "select" the board has; see the note at the boot-operation block)
#   make boot-check-<variant>   read back which blob the running kernel booted
#   make delta-<variant>        SEMANTIC diff of the variant against the bootable production blob,
#                               phandles resolved so renumbering cancels out; fails on any
#                               difference not listed in dtb/delta-allow.txt
#   make factory-blob           decompile the shipped production DTB (the only baseline with proof
#                               that it boots) and verify its /memreserve/ survived the round trip
#   make pstore                 print the previous boot's console/panic text from ramoops
#   make pcie-link              LnkCap vs LnkSta for every root port (what a lane swap changed)
#   make pcie-strap             the DT lane strap per root port (what the tree ASKS the PHY for)
#   make factory-live           decompile the fdt the running board was given (new baseline)
#   make factory-gate-log       rebuild the dtc warning baseline from the factory tree
#   make check-kconfig          assert the kernel build tree still carries the symbols in $(KFRAGMENT);
#                               not a DT stage - a silently dropped symbol costs a device, not a build error
#   make master-regen           refuses unless FORCE=1 (see the warning it prints)
#   make push                   copy this tree to the board (needs ssh+tar on the caller)
#   make clean
#
# Variants (derive.py families): identity (core/domain/capacity/idle/cooling only, no OPP, no cache)
#           cache    (+ cache topology, still no OPP)
#           full     (+ the measured OPP ladders, uncapped - the promotion candidate)
# Hand trees (dtb/msr1-<v>.dts, one explicit block each): c5 (PPTT-faithful, PRODUCTION),
#           c7 (hardware-true, TEST), c8 (c7 + binding fixes), c9 (c5 + corrected memory node),
#           c10 (c5 + fan cooling wiring). Each block's comment states its one delta and the cache
#           model it therefore gates against; that pairing is the whole point of keeping them separate.
#
# The master's cache nodes are gated against the geometry measured from the cores
# (drivers/msr1-clidr, CCSIDR_EL1): 8x(524288 B / 1024 sets) + 1x(12582912 / 16384 sets).
# `make cache`/`make full` still FAIL on master, and deliberately so, on two things the gate is
# right about: the cpu-node shift (little profile on nodes 1-4) and the vendor 4 GiB memory node.
# See docs/platform/cpu-cache.md sec.1 (geometry) and sec.5 (numbering).

# There is no CAP in this pipeline any more. `opp-capped` still exists as a derive/gate variant for
# a deliberate temporary reduction (make build/opp-capped.gate CAP=1800), but it now refuses to run
# without an explicit number, because its old default of 1900 was invented: the per-domain hardware
# tops are lit 1800 / gm1 2200 / gm0 2300 / gb0 2500 / gb1 2600, and the only sourced reduction is
# the vendor's 1800 MHz *sustained* operating point, which is not a ceiling. `identity` and `cache`
# strip OPP tables completely, so `full` is the only variant that can ever produce a cpufreq policy
# - a capped variant used to be the only OPP-bearing tree, which is how a made-up number ended up
# defining the board's CPU speed.
VARIANTS     := identity cache full
CAP          ?= 0
BOARD        ?= r1
BOARD_DIR    ?= /usr/src/msr1
PY           ?= python3
DTC          ?= dtc
BUILD        := build
KDIR         ?= /usr/src/linux-6.18.71
KFRAGMENT    ?= patches/msr1/config-6.18/6.18-required.fragment
MASTER       := dtb/sky1-msr1.dts

# Without this, make treats build/V.dts and build/V.dtb as throwaway intermediates and DELETES
# them when the gate fails - destroying exactly the artifact that would explain the failure.
.SECONDARY:
# The gate compares dtc warning CLASSES against the factory tree, so this baseline is a build
# input. It is committed as .txt (the repo's .gitignore excludes *.log globally) AND has a real
# file rule, so a fresh clone regenerates it from the committed factory tree instead of failing
# every gate on a step nobody remembered. It was generated on the board by `make factory-gate-log`;
# if your dtc version differs, delete it and let the rule rebuild it rather than trust the copy.
FACTORY_DTS  := dtb/factory/sky1-evb.dts
FACTORY_LOG  := dtb/factory/dtc-warnings.txt
DEPLOY       := tools/msr1-dt-deploy.py
# Baseline for the hand trees' inherited-defect check: the vendor blob those trees were decompiled
# from (recorded in each tree's header: md5 411bc0731e1ab3938a907ddba10df7cf). It is round-tripped
# through dtc so the reg_format count is measured in the same units as our tree's own dtc log.
BASE_BLOB    ?= /mnt/esp/SKY1-MSR1.DTB
BASE_LOG     := $(BUILD)/vendor-roundtrip.dtc.log
# The reference tree for comparison work is the BINARY blob the firmware boots from, because that
# is the only tree with evidence it works. Both .dts files in dtb/factory/ were decompiled from a
# live /sys/firmware/fdt and therefore carry a previous boot's UEFI handoff (linux,uefi-mmap-start
# is a physical address valid only in that boot), while the shipped blob has none and does carry a
# /memreserve/ entry - so a .dts baseline silently loses the reserve map and inherits the handoff.
FACTORY_BLOB ?= /mnt/esp/SKY1-EVB-PROBE.DTB
PROBE_DTS    := dtb/factory/sky1-evb-probe.dts
DELTA_ALLOW  := dtb/delta-allow.txt

BOOT_ARGS    ?=

# Only targets that carry their OWN explicit rule may be listed here. Listing a name that a
# pattern rule is supposed to match silently disables that pattern: the .PHONY entry is recorded
# as an explicit target with no prerequisites and no recipe, and GNU make prefers an explicit
# entry over a pattern match. Reproduced on this board's GNU Make 4.3 in twelve lines: with the
# line present `make` reports "Nothing to be done for 'all'" even with no build/ directory at
# all; delete the line and every variant builds. The alias rules below therefore stay unlisted -
# their names are never created as files, so they still run every time they are invoked.
.PHONY: all check status clean push help factory-live factory-gate-log master-regen factory-blob pstore pcie-link pcie-strap

# The top-level goal depends on the real artifacts, never on the aliases, so a naming problem in
# an alias can never make `make` believe the work is finished.
all: $(addprefix $(BUILD)/,$(addsuffix .gate,$(VARIANTS)))
check: all

help:
	@sed -n '/^# MS-R1 device-tree build system/,/^VARIANTS     :=/p' Makefile

# ---------------------------------------------------------------- stages: derive, compile, gate
$(BUILD)/%.dts: $(MASTER) dtb/derive.py
	@mkdir -p $(BUILD)
	$(PY) dtb/derive.py --master $< --variant $* --cap $(CAP) --out $@

$(BUILD)/%.dtb: $(BUILD)/%.dts
	$(DTC) -I dts -O dtb -o $@ $< 2> $(BUILD)/$*.dtc.log || { cat $(BUILD)/$*.dtc.log; false; }

# Order-only: the baseline must exist before gating, but touching it must not re-gate every tree.
$(BUILD)/%.gate: $(BUILD)/%.dtb dtb/gate.py dtb/derive.py | $(FACTORY_LOG)
	$(PY) dtb/gate.py --dtb $< --variant $* --dtc-log $(BUILD)/$*.dtc.log \
	  --factory-log $(FACTORY_LOG) --id-file $(BUILD)/$*.id --base-dts $(MASTER) --touch $@

check-%: $(BUILD)/%.gate
	@echo "READY   $* -> make stage-$*"

# ---------------------------------------------------------------- hand-authored trees
# dtb/msr1-<v>.dts is the source; derive.py must never touch it. The rules are explicit per tree
# rather than a pattern ON PURPOSE: a pattern like `$(BUILD)/%.dtb: dtb/msr1-%.dts` competes with
# the derive rule above, and GNU make would happily build build/c7.dts from the MASTER and compile
# that instead. One block per tree, added by hand, is the price of not having that failure mode.
define HAND_ID   # $(1) = tree name
$(BUILD)/$(1).id: dtb/msr1-$(1).dts
	@mkdir -p $(BUILD)
	@grep -m1 'msr1-dtb-id = ' $$< | sed 's/.*"\(.*\)".*/\1/' > $$@.tmp
	@test -s $$@.tmp || { echo "FAIL: $$< declares no msr1-dtb-id in its root node"; rm -f $$@.tmp; false; }
	@mv $$@.tmp $$@
	@echo "STAMP   $$(cat $$@)  <- $$<"
endef

define HAND_DTB  # $(1) = tree name
$(BUILD)/$(1).dtb: dtb/msr1-$(1).dts $(BUILD)/$(1).id
	@mkdir -p $(BUILD)
	$$(DTC) -I dts -O dtb -o $$@ $$< 2> $$(BUILD)/$(1).dtc.log || { cat $$(BUILD)/$(1).dtc.log; false; }
endef

# --cache-model states which truth the tree reproduces, because c5 and c7 disagree on purpose
# (PPTT vs CLIDR); see dtb/gate.py and docs/platform/cpu-cache.md.
define HAND_GATE # $(1) = tree name  $(2) = cache model (hw|pptt)
# The .id is a real prerequisite, not decoration: gate.py reads --id-file and refuses a tree whose id
# is absent ("artifact was not derived by derive.py"), and without this the gate would fail that way
# while the .dtb sat there perfectly good - a message that points at the wrong stage.
$(BUILD)/$(1).gate: $(BUILD)/$(1).dtb $(BUILD)/$(1).id dtb/gate.py | $(FACTORY_LOG) $(BASE_LOG)
	$$(PY) dtb/gate.py --dtb $$< --variant cache --cache-model $(2) \
	  --dtc-log $$(BUILD)/$(1).dtc.log --factory-log $$(FACTORY_LOG) \
	  --id-file $$(BUILD)/$(1).id --base-log $$(BASE_LOG) \
	  --base-dts $$(BUILD)/vendor-roundtrip.dts --touch $$@
check-$(1): $(BUILD)/$(1).gate
	@echo "READY   $(1) -> make stage-$(1)"
endef

$(eval $(call HAND_ID,c5))
$(eval $(call HAND_DTB,c5))
$(eval $(call HAND_GATE,c5,pptt))
$(eval $(call HAND_ID,c7))
$(eval $(call HAND_DTB,c7))
$(eval $(call HAND_GATE,c7,hw))
# c8 = c7's cache topology + the binding fixes from docs/platform/dmesg-triage.md; same `hw` claim.
$(eval $(call HAND_ID,c8))
$(eval $(call HAND_DTB,c8))
$(eval $(call HAND_GATE,c8,hw))
# c9 = c5 (the tree this board boots) + the corrected memory node and NOTHING ELSE, so a failure it
# produces is attributable to the memory cells. Its cache topology is therefore c5's PPTT-shaped one,
# and it gates against `pptt`, not `hw` - a cache-model verdict on c9 would be measuring the wrong
# claim. The cache half of c8 comes after this, as its own tree. docs/platform/memory-ddr.md sec.3.
$(eval $(call HAND_ID,c9))
$(eval $(call HAND_DTB,c9))
$(eval $(call HAND_GATE,c9,pptt))
# c10 = c5 + the fan cooling wiring and NOTHING ELSE (drivers/msr1-fan/README.md): #cooling-cells on
# the PM fan node, and one trip+map per CPU zone at the measured live 46 C fanctl threshold. Cache
# topology is c5's, so it gates `pptt`. It is staged-ready and NOT BOOTED - like c9, booting it needs
# the grubenv one-shot or a person at entry 5, and it also needs msr1-fan loaded with the vendor
# cix_sysctl_drv blacklisted, because two writers on one MMIO window is the defect, not the feature.
$(eval $(call HAND_ID,c10))
$(eval $(call HAND_DTB,c10))
$(eval $(call HAND_GATE,c10,pptt))
$(eval $(call HAND_ID,c12))
$(eval $(call HAND_DTB,c12))
$(eval $(call HAND_GATE,c12,hw))

# ---------------------------------------------------------------- stages: board operations
$(BUILD)/%.staged: $(BUILD)/%.gate
	$(PY) $(DEPLOY) stage --variant $*

stage-%: $(BUILD)/%.staged
	@echo "STAGED  $* -> make select-note-$*"

# SELECTING A BOOT IS NOT A TOOL OPERATION. msr1-dt-deploy.py implements status/stage/boot-check and
# NOTHING that writes GRUB.CFG, and that stays true: `set default` is permanent in this GRUB build,
# `panic=` reboots into the SAME default, so a default pointing at an unproven tree loops the board
# until a person intervenes (measured 2026-12-26; docs/platform/recovery-runbook.md Rung 1). No tool
# or unattended step moves it, ever.
# A ONE-SHOT does exist, and it is a pasted config block rather than a make target: BOOTAA64.EFI
# (720,896 B) carries `load_env`, `save_env`, `list_env` and their command signature, so the 9-line
# block in tools/boot/GRUB.CFG.oneshot + a correct 1024-byte grubenv from tools/grub-env.py gives
# `next_entry` semantics (0-based: 5 = TEST). The block clears the variable while GRUB is still
# parsing its config, i.e. before any kernel loads, so an instant panic lands on NORMAL - which is
# the only property that makes arming a candidate safe. Writing the env block is a tool operation;
# putting those 9 lines into the ESP's GRUB.CFG is not, and until a human pastes them and proves the
# `next_entry=0` dry run, step 1 below is a person-at-the-console action. (docs/platform/boot-chain.md
# sec.5 is the canonical rule; tools/grub-env.py selftest proves the block format.)
# The arm/probe/promote/disarm/revert targets listed here until now called subcommands that were
# never implemented, so every one of them died on argparse. They are deleted rather than stubbed; the
# procedure is printed instead so the correct sequence is never remembered from a chat log.
select-note-%:
	@echo "BOOT THE CANDIDATE ONCE, through GRUB. There is no kexec route for a DTB candidate:"
	@echo "kexec_file_load ignores --dtb=, so every kexec'd kernel runs the ALREADY-LIVE tree and the"
	@echo "test proves nothing about build/$*.dtb (the attempt that came back reported the live tree's"
	@echo "stamp; the others died before ramoops registered, so they proved even less)."
	@echo "  1. one-shot, no permanent edit: python3 tools/grub-env.py create, then set next_entry=<n>,"
	@echo "     where <n> is the 0-based GRUB index (5 = TEST); the pasted block consumes and clears it"
	@echo "     before any kernel loads, so a panic still lands on NORMAL. Prove it with next_entry=0"
	@echo "     and a reboot, and confirm `show` reports it gone, BEFORE arming a candidate."
	@echo "  2. or a person picks entry 5 at the console, with a tap on ttyAMA2 - required for any tree"
	@echo "     that can die before `ramoops-1` registers, because then pstore holds nothing at all."
	@echo "  never: `set default=<n>` for an unproven tree (permanent, and panic= loops on it)."
	@echo "  then, on the board: make boot-check-$*   (proves WHICH blob ran, by the running tree's stamp)"
	@echo "Staged artifact: build/$*.staged ; expected id: $$(cat $(BUILD)/$*.id 2>/dev/null || echo '?')"
boot-check-%:
	$(PY) $(DEPLOY) boot-check --variant $*

# Every difference this reports is a candidate for "why does this tree not boot". Run it before
# spending a reboot. Exit 1 means the variant differs from the bootable blob somewhere that is not
# in $(DELTA_ALLOW).
delta-%: $(BUILD)/%.dtb
	$(PY) tools/dtb-delta.py --a $(FACTORY_BLOB) --b $(BUILD)/$*.dtb --dtc $(DTC) --allow $(DELTA_ALLOW)

# Not a DT stage, and it changes nothing. The symbols in $(KFRAGMENT) are hand-applied to the kernel
# tree's .config, and `make olddefconfig` drops the ones with no prompt without printing a word: the
# result is a kernel that builds fine and a device that never appears. Why the tree and not /boot:
# measured 2026-12-26, this check passes on $(KDIR) (9/9) and FAILS on /boot/config-6.18.71-msr1+
# (4/9, dated 2026-12-25 23:27, before the symbols were applied) - /boot/config-<ver> records the last
# `make install`, not the last configure, so it is evidence about the wrong thing.
# docs/platform/kernel-upgrade.md sec.10.7, patches/msr1/config-6.18/README.md.
check-kconfig:
	@$(PY) tools/kconfig-check.py --fragment $(KFRAGMENT) --tree $(KDIR)

# Every GRUB entry loads its kernel, initrd and DTB off the ESP FAT, so a payload nobody has hashed
# is a boot nobody verified - and entry 0 is what `panic=` and `fallback 0` reboot into. Record the
# set from a boot you have proved healthy, then run this before arming anything. Read-only on the
# ESP; the manifest is tools/boot/PAYLOAD.sha256, tracked here.
esp-verify:
	@$(PY) tools/esp-verify.py check

esp-record:
	@$(PY) tools/esp-verify.py record

pstore:
	@mount -t pstore pstore /sys/fs/pstore 2>/dev/null || true
	@if ls /sys/fs/pstore/* >/dev/null 2>&1; then for f in /sys/fs/pstore/*; do echo "--- $$f ($$(wc -c < $$f) B)"; cat "$$f"; done; else echo "EMPTY: no record. A COLD reset or a failure before ramoops registers both leave nothing; only a warm reboot (panic=N, or reboot) preserves it."; fi

# The two halves of a width question side by side: what the tree asks the PHY for, and what the
# link actually negotiated. A physical lane move changes the second and must not change the first;
# if both move, something other than the card position is being latched.
pcie-strap:
	@for n in /proc/device-tree/soc@0/pcie@*; do \
	  printf '  %-22s num-lanes=%-4s status=%s\n' "$$(basename $$n)" \
	    "$$(od -An -tu1 $$n/num-lanes 2>/dev/null | tr -d ' \n')" \
	    "$$(tr -d '\0' < $$n/status 2>/dev/null)"; done

pcie-link:
	@for f in /sys/bus/pci/devices/*:00.0; do \
	  d=$$(basename $$f); \
	  out=$$(lspci -vvv -s $$d 2>/dev/null | grep -E 'LnkCap:|LnkSta:'); \
	  [ -n "$$out" ] || continue; \
	  echo "--- $$d  vendor=$$(cat $$f/vendor) device=$$(cat $$f/device)"; \
	  echo "$$out" | sed 's/^/       /'; \
	done

# Sample link status and AER while load is on the link; a single idle read proves nothing.
# Override per run: make pcie-watch WATCH_SECS=600 WATCH_EVERY=10
WATCH_DEVS ?= c0:00.0 c1:00.0
WATCH_EVERY ?= 5
WATCH_SECS ?= 120
pcie-watch:
	@bash tools/pcie-watch.sh "$(WATCH_DEVS)" "$(WATCH_EVERY)" "$(WATCH_SECS)"
# NO promote target, and do not add one. msr1-dt-deploy.py implements exactly three verbs -
# status / stage / boot-check (see its subparser block) - and a `promote-%` target calling a fourth
# survived here after the rest of the v1 one-shot chain was deleted, so `make promote-c7` failed
# inside argparse while looking like a supported workflow. TEST -> PROD is a manual operator act:
# read `make status`, then flip `set default` in the frozen GRUB.CFG by hand (docs/platform/
# boot-chain.md). Note tools/boot/GRUB.CFG still carries a comment claiming this verb exists; that
# file is frozen, so the comment stays until the operator strikes it.

status:
	$(PY) $(DEPLOY) status

# ---------------------------------------------------------------- baselines
# The reference tree is the shipped binary blob, because that is the only tree with evidence it
# boots. The recipe insists the /memreserve/ entry survive the decompile: silently losing it is
# what handed firmware-owned RAM to the kernel as free memory (96 MiB at the base of memory@80000000),
# and a baseline missing it would make every downstream tree look correct.
factory-blob:
	@mkdir -p dtb/factory
	@test -e $(FACTORY_BLOB) || { echo "FAIL: $(FACTORY_BLOB) missing - mount the ESP first"; false; }
	$(DTC) -I dtb -O dts $(FACTORY_BLOB) -o $(PROBE_DTS)
	@grep -q '^/memreserve/' $(PROBE_DTS) || { echo "FAIL: $(PROBE_DTS) carries no /memreserve/ - blob changed or dtc dropped it"; false; }
	@echo "BASELINE $(PROBE_DTS)  <- $(FACTORY_BLOB) ($$(wc -c < $(FACTORY_BLOB)) B, $$(grep -c '^/memreserve/' $(PROBE_DTS)) reserve entry, $$(grep -c 'linux,uefi-' $(PROBE_DTS)) uefi-handoff props)"

factory-live:            # decompile the tree the running board was actually given
	@mkdir -p dtb/factory
	dtc -I dtb -O dts /sys/firmware/fdt -o dtb/factory/live.dts
	@echo "CAPTURED dtb/factory/live.dts from the running board"

# The baseline is a build input, so it gets a file rule and `factory-gate-log` is its name. An
# empty baseline would make every warning class look NEW, so the recipe refuses it instead of
# leaving a plausible-looking empty file for the gate to read.
$(FACTORY_LOG): $(FACTORY_DTS)
	@mkdir -p dtb/factory
	-$(DTC) -I dts -O dtb $(FACTORY_DTS) -o /dev/null 2> $(FACTORY_LOG)
	@test -s $(FACTORY_LOG) || { echo "FAIL: $(FACTORY_LOG) is empty - dtc wrote no diagnostics"; false; }
	@echo "BASELINE $(FACTORY_LOG)"

factory-gate-log: $(FACTORY_LOG)

# Same reasoning as the factory baseline: a hand tree inherits the vendor blob's dp-port
# reg_format defects, so the gate compares against the vendor count instead of demanding zero.
# Round-tripped through dtc so both sides count warnings from compiling a DTS, not from parsing a
# DTB (the two paths emit different sets, and an apples-to-oranges count passes silently).
$(BUILD)/vendor-roundtrip.dts:
	@mkdir -p $(BUILD)
	@test -e $(BASE_BLOB) || { echo "FAIL: $(BASE_BLOB) missing - mount the ESP in a maintenance window"; false; }
	$(DTC) -I dtb -O dts $(BASE_BLOB) -o $@
	@echo "BASETREE $@ <- $(BASE_BLOB) ($$(wc -c < $(BASE_BLOB)) B)"

$(BASE_LOG): $(BUILD)/vendor-roundtrip.dts
	-$(DTC) -I dts -O dtb $< -o /dev/null 2> $@
	@test -s $@ || { echo "FAIL: $@ is empty - dtc wrote no diagnostics"; false; }
	@echo "BASELOG  $@ ($$(grep -c 'reg_format' $@ || true) reg_format warnings)"

# The master tree now carries hand-authored nodes (five operating-point tables, eight private
# L2 nodes, the L3 node, the per-CPU cache properties) that msr1-dt-patch.py does not emit.
# Regenerating over them would silently delete that work, so this writes .new and stops.
master-regen:
	@if [ -z "$(FORCE)" ]; then \
	  echo "BLOCKED  $(MASTER) has hand-authored nodes the generator does not emit."; \
	  echo "         Fix the generator first, then: make master-regen FORCE=1"; false; \
	else \
	  $(PY) tools/msr1-dt-patch.py -i $(FACTORY_DTS) -o $(MASTER).new && \
	  echo "WROTE $(MASTER).new - diff against $(MASTER), then move it into place yourself."; fi

push:
	tar -C . -cf - dtb tools Makefile | ssh $(BOARD) 'mkdir -p $(BOARD_DIR) && tar -C $(BOARD_DIR) -xf - && cd $(BOARD_DIR) && sed -i "s/\r$$//" dtb/*.py tools/*.py Makefile'
	@echo "PUSHED to $(BOARD):$(BOARD_DIR)"

clean:
	rm -rf $(BUILD)
	@echo "CLEAN"
