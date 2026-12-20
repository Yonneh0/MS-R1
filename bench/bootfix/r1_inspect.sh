#!/bin/bash
cd /root/b60/llama.cpp || exit 1
echo "=== conflict marker counts ==="
grep -c '^<<<<<<<' src/llama-ext.h
grep -c '^=======$' src/llama-ext.h
grep -c '^>>>>>>>' src/llama-ext.h
echo "=== conflict hunks ==="
awk '/^<<<<<<</,/^>>>>>>>/' src/llama-ext.h
echo "=== file context around hunks ==="
grep -n '<<<<<<<\|=======\|>>>>>>>' src/llama-ext.h