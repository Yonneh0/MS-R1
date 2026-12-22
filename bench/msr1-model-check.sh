#!/bin/sh
# msr1-model-check.sh -- verify the Qwen4-35B-A3B IQ4_XS set on MS-R1 against golden hashes.
#
# Deploy: scp bench/msr1-model-check.sh root@10.255.0.2:/tmp/mc.sh
#         scp bench/qwen4-iq4_xs.SHA256SUMS  root@10.255.0.2:/srv/models/Qwen4-35B-A3B/SHA256SUMS.txt
#         ssh root@10.255.0.2 sh /tmp/mc.sh
# (bench/README.md deploy pattern: scp then run; sha256sum -c resolves names relative
#  to cwd, which is why this script cds before checking.)
#
# Provenance of the golden values, stated honestly: there is NO vendor SHA256SUMS.txt
# for this model set on X1. Searched D:\models to depth 2 on 2026-12-22 for
# name matching (sha256|sha1|md5|checksum|.sha$|.hash$): zero hits. So these hashes
# were GENERATED, not supplied -- computed on X1 with PowerShell Get-FileHash SHA256
# over D:\models\Qwen4-35B-A3B\ at 2026-12-22 05:15 UTC (19 GiB shard in 18 s).
# They therefore certify the X1->R1 transfer and the X1 tree at that instant; they are
# not an upstream integrity anchor and must not be cited as one.
# Byte sizes are checked implicitly by sha256 and explicitly by the ls below; the pair
# is 32,036,540,704 B total (19.107 + 10.729 GiB), which is the set that fits this
# box's 62 GiB with no swap.
MD=${MD:-/srv/models/Qwen4-35B-A3B}
cd "$MD" || { printf 'no %s\n' "$MD"; exit 1; }
sha256sum -c SHA256SUMS.txt
rc=$?
printf 'check rc=%s\n' "$rc"
ls -l "$MD"
exit $rc
