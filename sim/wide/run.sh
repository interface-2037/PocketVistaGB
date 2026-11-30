#!/bin/sh
# Runs the wide-mode renderer test against the Python golden model. Prints PASS or FAIL.
cd "$(dirname "$0")" && mkdir -p build
for seed in 1 2 3 4; do
  python3 -I model.py gen $seed 400 >/dev/null || exit 1
  iverilog -g2012 -s tb_bg_render -o build/tb.vvp tb_bg_render.sv ../../src/wide/gbw_bg_render.sv 2>/dev/null || { echo FAIL compile; exit 1; }
  vvp -n build/tb.vvp | grep FAIL && { echo FAIL tb; exit 1; }
  r=$(python3 -I model.py check $seed 400 | tail -1); echo "seed $seed: $r"; [ "$r" = PASS ] || exit 1
done
iverilog -g2012 -s tb_cell_age -o build/ca.vvp tb_cell_age.sv ../../src/wide/gbw_cell_age.sv 2>/dev/null || { echo FAIL compile cell_age; exit 1; }
r=$(vvp -n build/ca.vvp | grep -E 'PASS|FAIL'); echo "cell filter: $r"; [ "$r" = PASS ] || exit 1
