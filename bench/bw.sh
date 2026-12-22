#!/bin/bash
cd /root/msr1 || exit 1
echo "== numpy triad (3x512MiB f32, a=b*c, best-of-5 inner, best-of-3 runs) =="
echo "-- single core cpu0 --"
for i in 1 2 3; do taskset -c 0 python3 triad.py; done
echo "-- big8 0,1,6-11 --"
for i in 1 2 3; do taskset -c 0,1,6-11 python3 triad.py; done
echo "-- all 12 --"
for i in 1 2 3; do taskset -c 0-11 python3 triad.py; done
echo "== C OpenMP triad (3x256MiB f32, a=b+0.5c, best-of-20 inner) =="
echo "-- omp1 cpu0 --"
OMP_NUM_THREADS=1 taskset -c 0 ./triad
echo "-- omp8 big8 --"
OMP_NUM_THREADS=8 taskset -c 0,1,6-11 ./triad
echo "-- omp12 all --"
OMP_NUM_THREADS=12 taskset -c 0-11 ./triad
echo "PEAK_TEMP_mdeg=$(awk '{if($1>m)m=$1}END{print m}' templog.txt)"
echo BW_DONE