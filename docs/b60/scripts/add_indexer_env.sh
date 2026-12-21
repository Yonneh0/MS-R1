#!/bin/bash
source /opt/intel/oneapi/setvars.sh --force >/dev/null 2>&1
D=/home/yonneh/b60eff
M=/home/yonneh/models/Qwen4-35B-A3B/UD-IQ4_XS/UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
rm -f $D/f16_greedy_summary.txt
for P in code math rep; do
  head -c 700 /home/yonneh/p_$P.txt > $D/gp_$P
  for B in build /home/yonneh/build-f16; do
    BL=$B
    [ "$B" = "build" ] && BL=/home/yonneh/llama.cpp/build
    TAG=$([ "$B" = "build" ] && echo build || echo f16)
    $BL/bin/llama-cli -m $M --device SYCL0 -ngl 99 -fa 1 --temp 0 --seed 42 -n 96 --no-display-prompt -f $D/gp_$P > $D/gr_${TAG}_$P.txt 2>$D/gr_${TAG}_$P.err
  done
  d=$(diff $D/gr_build_$P.txt $D/gr_f16_$P.txt | grep -c '^[<>]')
  s=$(wc -c < $D/gr_build_$P.txt)
  f=$(wc -c < $D/gr_f16_$P.txt)
  echo "$P diff_lines=$d stock_chars=$s f16_chars=$f" >> $D/f16_greedy_summary.txt
done
echo GREEDY_DONE >> $D/f16_greedy_summary.txt
