#!/bin/sh
echo WHICH:
which clinfo clpeak 2>&1
echo DPKG:
dpkg -l 2>/dev/null | grep -iE 'clinfo|clpeak|opencl' || echo "no opencl/clinfo/clpeak packages"
echo APT-HISTORY:
grep -aiE 'install.*(clinfo|clpeak|opencl)' /var/log/apt/history.log 2>/dev/null | head -10 || echo "no matching apt history"
echo HOME-SEARCH:
ls /root/clpeak* /root/clinfo* /usr/local/bin/cl* /root/*/clpeak /opt/cl* 2>/dev/null || echo "nothing in common local spots"
echo FIND-LIMITED:
find /root /usr/local /opt -maxdepth 3 -iname '*clpeak*' -o -maxdepth 3 -iname 'clinfo*' 2>/dev/null | head -6
