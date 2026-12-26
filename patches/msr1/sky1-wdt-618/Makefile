# Out-of-tree build for the ported SKY1 watchdog driver (sky1_wdt.c).
#
# Repo convention (per lead): our drivers' Makefiles use
#   KDIR ?= /lib/modules/$(uname -r)/build
# so a plain "make" on a running kernel builds against that kernel's
# build tree (e.g. the live 6.6.10-cix-build-generic on the MS-R1).
#
# Against the 6.18 tree on R1 (once it is back up):
#   make KDIR=/usr/src/linux-6.18.71 modules
# The tree must be configured and prepared first if it is not a full
# build tree:
#   make -C /usr/src/linux-6.18.71 olddefconfig
#   make -C /usr/src/linux-6.18.71 modules_prepare
#
# In-tree form instead: copy sky1_wdt.c to drivers/watchdog/, add
#   obj-$(CONFIG_SKY1_WATCHDOG) += sky1_wdt.o
# to drivers/watchdog/Makefile and the stanza in Kconfig.snippet to
# drivers/watchdog/Kconfig, then build with CONFIG_SKY1_WATCHDOG=y.
#
# UNBUILT: this Makefile has not been executed (R1 down).

KDIR ?= /lib/modules/$(uname -r)/build

obj-m += sky1_wdt.o

all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules

modules: all

clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean

install:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules_install

.PHONY: all modules clean install