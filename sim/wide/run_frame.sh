#!/bin/sh
# Whole-frame tests of the wide output (gbw_top): 5 shapes/modes against frame_model.py.
# Usage: run_frame.sh [dir-with-gbw-sources]   Prints PASS/FAIL per case.
cd "$(dirname "$0")" && mkdir -p build
SRC=${1:-../../src/wide}
fail=0
for c in "0 2 0 0 1 0" "1 1 0 0 1 0" "0 1 1 1 1 0" "1 2 1 0 1 0" "0 2 1 1 0 0" "0 1 0 0 1 1" "1 1 0 0 1 1"; do
  set -- $c
  python3 -I frame_model.py setup 7 $6 || exit 1
  iverilog -g2012 -s tb_frame -Ptb_frame.DOCKED=$1 -Ptb_frame.VIEW=$2 -Ptb_frame.ISGBC=$3 -Ptb_frame.CGBM=$4 -Ptb_frame.ORIG=$5 -Ptb_frame.GAME=$6 \
    -o build/f.vvp tb_frame.sv $SRC/gbw_top.sv $SRC/gbw_output.sv $SRC/gbw_bg_render.sv $SRC/gbw_line_regs.sv $SRC/gbw_oam_shadow.sv sim_models.v 2>/dev/null || { echo "FAIL compile"; exit 1; }
  out=$(vvp -n build/f.vvp); echo "$out" | grep FAIL && fail=1
  r=$(python3 -I frame_model.py check 7 $1 $2 $3 $4 $5 $6); echo "$r"
  case "$r" in PASS*) ;; *) fail=1;; esac
done
[ $fail = 0 ] && echo "ALL PASS" || { echo "SOME FAILED"; exit 1; }
