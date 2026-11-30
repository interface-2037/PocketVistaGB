#!/bin/sh
# Video test build simulation: wide timing + Native video_skip. Prints PASS or FAIL.
cd "$(dirname "$0")" && mkdir -p build
iverilog -g2012 -o build/tb.vvp tb_test_video.sv ../src/wide/pvgb_test_video.sv || { echo FAIL compile; exit 1; }
vvp -n build/tb.vvp | tail -3
python3 -I frames.py
