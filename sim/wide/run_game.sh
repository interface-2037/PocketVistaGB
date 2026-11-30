#!/bin/sh
# Per-game wide frame test: renders dumps with gbw_bg_render and compares them
# with game_model.py. Dumps come from a game run (ROM not in the repo), e.g.
# sml2w/dump.py; each is a directory with vram.bin, oam.bin, regs.txt.
cd "$(dirname "$0")" && mkdir -p build
iverilog -g2012 -s tb_game_frame -o build/tbg.vvp tb_game_frame.sv ../../src/wide/gbw_bg_render.sv || { echo FAIL compile; exit 1; }
fail=0
for d in "$@"; do
  python3 -I game_model.py "$d"
  python3 -I -c "
import sys
d=sys.argv[1]
open('build/g_vram.hex','w').write('\n'.join('%02x'%b for b in open(d+'/vram.bin','rb').read()))
open('build/g_oam.hex','w').write('\n'.join('%02x'%b for b in open(d+'/oam.bin','rb').read()))
open('build/g_regs.hex','w').write('\n'.join(open(d+'/regs.txt').read().split()))" "$d"
  cyc=$(vvp -n build/tbg.vvp | grep cycles)
  if cmp -s build/g_out.txt "$d/expect.txt"; then echo "$d: PASS ($cyc)"; else echo "$d: FAIL"; fail=1; fi
done
exit $fail
