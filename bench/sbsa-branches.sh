#!/bin/sh
echo === ALL BRANCH MAJORS WITH SBSA BUILDS ===
curl -s --connect-timeout 15 https://download.nvidia.com/XFree86/Linux-aarch64_sbsa/ \
  | grep -oE '>[0-9]+\.[0-9.]+' | tr -d '>' | sort -uV > /tmp/sbsa-vers.txt
cut -d. -f1 /tmp/sbsa-vers.txt | sort -un
echo === OLDEST ===
head -3 /tmp/sbsa-vers.txt
echo === NEWEST ===
tail -3 /tmp/sbsa-vers.txt
echo === COUNT ===
wc -l < /tmp/sbsa-vers.txt
