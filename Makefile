# MS-R1 device-tree build system. One file, one entry point; run it on the board (dtc,
# efibootmgr):  cd /root/msr1 && make status
#
# Every stage produces a file, so a stage's existence IS its status and make decides what is
# stale. Nothing here remembers state.
#
#   dtb/factory/sky1-evb.dts --tools/msr1-dt-patch.py--> dtb/sky1-msr1.dts   (master; carried by
#                                                                        hand from here, see
#                                                                        master-regen below)
#   master --dtb/derive.py--> build/V.dts --dtc--> build/V.dtb --dtb/gate.py--> build/V.gate
#   gate --(ESP write)--> build/V.staged --(BootNext one-shot)--> boot -->(read-back)-->
#   build/V.booted --(default flip, gated on V running now)--> build/V.promoted
#
# TARGETS
#   make                        derive, compile and gate every variant          [on the board]
#   make check-<variant>        same, one variant
#   make status                 pipeline + ESP/GRUB/BootNext + running kernel   (read-only)
#   make stage-<variant>        copy the gated artifact to the ESP (needs check-<variant>)
#   make probe                  arm the one-shot chain with a PRODUCTION payload: this proves
#                               the chain itself before any experimental tree rides on it
#   make arm-<variant>          arm the one-shot chain with this variant's tree (needs stage)
#   make boot-check-<variant>   read back which blob the running kernel booted
#   make promote-<variant>      make it the standing default; refuses unless it is running now
#   make disarm                 delete startup.nsh / ONESHOT.CFG / BootNext
#   make revert                 default=0, drop test entries, disarm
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
#   make master-regen           refuses unless FORCE=1 (see the warning it prints)
#   make push                   copy this tree to the board (needs ssh+tar on the caller)
#   make clean
#
# Variants: identity (core/domain/capacity/idle/cooling only, no OPP, no cache)
#           cache    (+ cache topology, still no OPP)
#           full     (+ the measured OPP ladders, uncapped - the promotion candidate)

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
BOARD_DIR    ?= /root/msr1
PY           ?= python3
DTC          ?= dtc
BUILD        := build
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
.PHONY: all check status clean push help probe disarm revert factory-live factory-gate-log master-regen factory-blob pstore pcie-link pcie-strap

# The top-level goal depends on the real artifacts, never on the aliases, so a naming problem in
# an alias can never make `make` believe the work is finished.
all: $(addprefix $(BUILD)/,$(addsuffix .gate,$(VARIANTS)))
check: all

help:
	@sed -n '2,33p' Makefile

# ---------------------------------------------------------------- stages: derive, compile, gate
$(BUILD)/%.dts: $(MASTER) dtb/derive.py
	@mkdir -p $(BUILD)
	$(PY) dtb/derive.py --master $< --variant $* --cap $(CAP) --out $@

$(BUILD)/%.dtb: $(BUILD)/%.dts
	$(DTC) -I dts -O dtb -o $@ $< 2> $(BUILD)/$*.dtc.log || { cat $(BUILD)/$*.dtc.log; false; }

# Order-only: the baseline must exist before gating, but touching it must not re-gate every tree.
$(BUILD)/%.gate: $(BUILD)/%.dtb dtb/gate.py dtb/derive.py | $(FACTORY_LOG)
	$(PY) dtb/gate.py --dtb $< --variant $* --dtc-log $(BUILD)/$*.dtc.log \
	  --factory-log $(FACTORY_LOG) --id-file $(BUILD)/$*.id --touch $@

check-%: $(BUILD)/%.gate
	@echo "READY   $* -> make stage-$*"

# ---------------------------------------------------------------- stages: board operations
$(BUILD)/%.staged: $(BUILD)/%.gate
	$(PY) $(DEPLOY) stage --variant $*

stage-%: $(BUILD)/%.staged
	@echo "STAGED  $* -> make arm-$*"

# Deliberately not file-driven: BootNext is consumed when used, so re-arming must always run.
# The script refuses if the artifact is not staged or the staged id is stale.
arm-%:
	$(PY) $(DEPLOY) arm --variant $* $(BOOT_ARGS)

probe:
	$(PY) $(DEPLOY) probe $(BOOT_ARGS)

boot-check-%:
	$(PY) $(DEPLOY) boot-check --variant $*

# Every difference this reports is a candidate for "why does this tree not boot". Run it before
# spending a reboot. Exit 1 means the variant differs from the bootable blob somewhere that is not
# in $(DELTA_ALLOW).
delta-%: $(BUILD)/%.dtb
	$(PY) tools/dtb-delta.py --a $(FACTORY_BLOB) --b $(BUILD)/$*.dtb --dtc $(DTC) --allow $(DELTA_ALLOW)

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
promote-%:
	$(PY) $(DEPLOY) promote --variant $*

disarm:
	$(PY) $(DEPLOY) disarm

revert:
	$(PY) $(DEPLOY) revert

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
