#!/bin/bash
# Run under the same resource limits as the real fuzzer.
set -euo pipefail
ulimit -c 0
ulimit -f 16384
out=Properties/.build/fuzz
log="$out/control.log"
status=0
"$out/control" -seed=29 -max_len=8 -runs=10000 -artifact_prefix="$out/" > "$log" 2>&1 || status=$?
cat "$log"
test "$status" -ne 0
grep -q 'planted four-byte crash' "$log"
awk '/cov:/ { for(i=1;i<NF;i++) if($i=="cov:") {
    if(!initial) initial=$(i+1)
    if($(i+1)>initial) grew=1
} } END { exit !grew }' "$log"
