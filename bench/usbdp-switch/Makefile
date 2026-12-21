# msr1-usbdp-switch — out-of-tree module; build ON the board (vermagic must match).
#
# STATUS: compile-verified only. Not loaded, not tested. See msr1-usbdp-switch.c
# header for the measured ACPI facts this is a response to, and the test plan
# (insmod, then rebind i2c-CIXH200D:01 and watch for the two role-switch errors).
# rts5453.ko / phy-cix-usbdp.ko are built into this kernel and cannot be rmmod'd.

obj-m += msr1-usbdp-switch.o

KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean
