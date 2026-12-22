# Out-of-tree build against the running kernel:
#   make                      # builds against $(uname -r)
#   make KDIR=/usr/src/linux-headers-6.6.10-cix-build-generic
KDIR ?= /lib/modules/$(shell uname -r)/build

obj-m += msr1-scmi-probe.o

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean

