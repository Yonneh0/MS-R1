#!/bin/sh
set -e
rm -rf /root/ksrc
cp -a /usr/src/linux-headers-6.6.10-cix-build-generic /root/ksrc
cd /root/ksrc
echo === PURGE NON-NATIVE HOST BINS AND X86 OBJECTS ===
rm -f scripts/basic/.basic_fixdep.cmd scripts/basic/.fixdep.cmd
N=0
for f in $(find scripts -type f \( -executable -o -name '*.o' \) ! -name '*.sh' ! -name '*.py' ! -name '*.pl'); do
  if file "$f" | grep -q 'x86-64'; then rm -f "$f"; N=$((N+1)); fi
done
echo "purged: $N"
echo === OLDDEFCONFIG BUILDS CONF FIXDEP NATIVELY ===
yes "" | make olddefconfig 2>&1 | tail -3
file scripts/kconfig/conf | head -1
ls -la include/generated/autoconf.h
echo === MODULES_PREPARE ===
make modules_prepare 2>&1 | tail -3
file scripts/genksyms/genksyms scripts/mod/modpost | head -2
echo === NVDRIVER MODULES ===
cd /root/nvdriver
ARCH=arm64 make modules KERNEL_SOURCES=/root/ksrc 2>&1 | grep -avE '^  (CC|LD|GEN|AR|OBJCOPY|AS|CC [M])' | tail -12
echo === GATE ===
ls -la kernel-open/*.ko 2>/dev/null || echo NO-KO
echo BUILD5-END
