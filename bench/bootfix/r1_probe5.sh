#!/bin/bash
echo "=== spec/dflash.err (361B) ==="
cat /root/b60/spec/dflash.err
echo "=== spec/dflash-n3.err ==="
cat /root/b60/spec/dflash-n3.err
echo "=== spec/dflash.out head+tail ==="
head -6 /root/b60/spec/dflash.out; echo "..."; tail -8 /root/b60/spec/dflash.out
echo "=== lad/m1-dflash.err (failed 1B run) ==="
cat /root/b60/lad/m1-dflash.err
echo "=== lad/m1-dflash.out ==="
cat /root/b60/lad/m1-dflash.out
echo "=== lad/m1-plain.out tail (timing line context) ==="
tail -6 /root/b60/lad/m1-plain.out
