# Out-of-tree build against the running kernel:
#   make
#   sudo insmod msr1-scmi-cpufreq.ko
# pmcf-opps.h is generated - do not edit:
#   python3 ../../tools/pm-config-patch.py emitc --sector <flashed-pmcf.bin> --out pmcf-opps.h
KDIR ?= /lib/modules/$(shell uname -r)/build

obj-m += msr1-scmi-cpufreq.o

all: pmcf-opps.h
	$(MAKE) -C $(KDIR) M=$(PWD) modules

pmcf-opps.h:
	@echo "pmcf-opps.h missing - generate it from the flashed PMCF sector:"
	@echo "  python3 ../../tools/pm-config-patch.py emitc --sector <pmcf.bin> --out pmcf-opps.h"
	@false

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean

