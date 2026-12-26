# Out-of-tree build against the kernel that is actually running.
#
#   make                              # uses /lib/modules/$(uname -r)/build
#   make KDIR=/usr/src/linux-6.18.71  # or the 6.18 tree
#   sudo insmod msr1_paniclog.ko base=0x83d90000 size=0x10000
#
# Keep obj-m matching the .c file name: kbuild derives the object name from the source.
obj-m := msr1_paniclog.o

KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean

.PHONY: all clean
