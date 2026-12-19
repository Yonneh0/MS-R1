#!/bin/bash
# fu-usage.sh — extract FU.efi argument grammar strings
strings /boot/efi/EFI/UPD/FU.efi > /tmp/fu.strings
wc -l /tmp/fu.strings
grep -i usage /tmp/fu.strings | head -5
echo ==arg-lines==
grep -E '^ *- *[a-z]' /tmp/fu.strings | head -25
echo ==dash-forms==
grep -oE '\-[a-zA-Z]+ ?[a-z]*' /tmp/fu.strings | sort | uniq -c | sort -rn | head -30
