# tzgt_shim — out-of-tree module; build ON the board (vermagic must match).
# See README.md for the load/run procedure and docs/platform/mali-kbase.md §8.

obj-m += tzgt_shim.o tzgt_probe.o

KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean