# Out-of-tree build against the kernel that is actually running.
#
#   make KDIR=/usr/src/linux-cix-6.6          # vendor 6.6
#   make KDIR=/usr/src/linux-6.18.71          # the 6.18 tree
#   sudo insmod msr1_ramoops_peek.ko base=0x83d00000 size=0xa0000
#
# The module prints its report to dmesg and then unloads itself (init returns -EAGAIN), so there is
# no rmmod step to forget and no mapping left behind over memory the next boot re-owns.
# The C file is named with underscores because kbuild derives the object name from it; the
# directory keeps the repo's hyphenated style.
obj-m := msr1_ramoops_peek.o

KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean

.PHONY: all clean
