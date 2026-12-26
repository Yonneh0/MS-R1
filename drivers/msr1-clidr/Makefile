# Build on R1 (native):  make
# The module self-unloads (init returns -EAGAIN); no rmmod needed.
obj-m += msr1_clidr.o
KDIR ?= /lib/modules/$(shell uname -r)/build

all:
	make -C $(KDIR) M=$(PWD) modules

clean:
	make -C $(KDIR) M=$(PWD) clean
