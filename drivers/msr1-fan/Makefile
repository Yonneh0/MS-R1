# msr1-fan - build on R1 (native).
#
#   make                                          # against the RUNNING kernel
#   make KDIR=/lib/modules/6.6.10-cix-build-generic/build
#   make KDIR=/usr/src/linux-6.18.71              # against the 6.18 tree
#
# Never build against /usr/src/linux-cix-6.6: that tree is 6.6.89-cix-build+ and has no
# Module.symvers for the running kernel, so the vermagic comes out wrong and the load is
# refused (docs/sources/cix-source-map.md).
obj-m += msr1_fan.o
KDIR ?= /lib/modules/$(shell uname -r)/build

all:
	make -C $(KDIR) M=$(CURDIR) modules

clean:
	make -C $(KDIR) M=$(CURDIR) clean
