# Raw CSSELR/CCSIDR cache-geometry sweep. Build out-of-tree against the running kernel:
#
#   make -C /lib/modules/$(uname -r)/build M=$PWD modules
#
# Load with `insmod msr1_clidr.ko`: init runs the sweep on every online CPU and
# returns -EAGAIN, so insmod reports "Resource temporarily unavailable" and the
# module does not stay loaded. That is the intended behaviour - read the result
# with `dmesg | grep msr1_clidr`.
obj-m := msr1_clidr.o
