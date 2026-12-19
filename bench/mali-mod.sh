#!/bin/sh
echo MALI-MODULES:
find /lib/modules/$(uname -r) -iname "*mali*" -o -iname "*kbase*" 2>/dev/null
echo CONFIG-STATE:
zcat /proc/config.gz 2>/dev/null | grep -iE 'MALI|KBASE' | head -8 || grep -iE 'MALI|KBASE' /boot/config-$(uname -r) 2>/dev/null | head -8
echo RUNNING:
lsmod | grep -i mali || echo "not loaded as module"
echo INITRD-CHECK:
ls /boot/efi/*.img* /boot/initrd* 2>/dev/null
