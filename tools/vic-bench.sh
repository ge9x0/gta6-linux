#!/bin/bash
# vic-bench.sh <name> [VAR=val ...]: runs run-7900.sh with the settings, waits for the world
# (>= 3000 draws/frame six times), measures BENCH_S (600) s, stops the game, prints a summary line.
P=$(cd "$(dirname "$0")/.." && pwd); N=$1; shift; . $P/config.sh
cd $P
ps -eo args | grep -q '[v]ictory\.exe run' && { echo "a game is running"; exit 1; }
(env "$@" ./run.sh $N 86400 > /dev/null 2>&1 &)
L=$P/out/$N.log; t0=$(date +%s)
while :; do
  sleep 10
  n=$(grep -a -E '[0-9.]+ fps, [0-9.]+ ms/frame' $L 2>/dev/null | grep -oE '[0-9]+ draws/frame' | awk '$1>3000' | wc -l)
  [ "$n" -ge 6 ] && break
  ps -eo args | grep -q '[v]ictory\.exe run' || { echo "$N: ended before the world"; exit 1; }
  [ $(( $(date +%s) - t0 )) -gt 900 ] && { echo "$N: no world after 15 min"; WINEPREFIX=$WINEPREFIX $PROTON/files/bin/wineserver -k; exit 1; }
done
from=$(grep -a -c '' $L)
sleep ${BENCH_S:-600}
WINEPREFIX=$WINEPREFIX $PROTON/files/bin/wineserver -k; sleep 4
tail -n +$from $L | grep -a -E '[0-9.]+ fps, [0-9.]+ ms/frame' | sed -E 's/\x1b\[[0-9;]*m//g' | python3 -c '
import sys,re,statistics as st
rows=[]
for l in sys.stdin:
    m=re.search(r"([0-9.]+) fps, ([0-9.]+) ms/frame \(([0-9.]+) preparing: copies ([0-9.]+) ms ([0-9.]+) MB.*?; ([0-9.]+) on the GPU; ([0-9.]+) copying back ([0-9.]+) MB\), ([0-9]+) draws",l)
    if m: rows.append([float(x) for x in m.groups()])
if not rows: print("'$N': no samples"); sys.exit()
c=list(zip(*rows)); med=lambda i: st.median(c[i])
print(f"'$N': {len(rows)} samples  fps {med(0):.1f}  ms/frame {med(1):.0f}  preparing {med(2):.0f}  copies {med(3):.0f}ms/{med(4):.0f}MB  GPU {med(5):.0f}  back {med(6):.0f}ms/{med(7):.0f}MB  draws {med(8):.0f}")'
grep -a -m1 'unhandled exception' $L | cut -c1-140
