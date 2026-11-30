#!/bin/sh
# gbw_patcher test. Needs the game ROM (not in the repo): run_patcher.sh base.gb patched.gb
# Checks: patch on -> output == patched ROM, game 1; patch off -> output == base ROM, game 0.
cd "$(dirname "$0")" && mkdir -p build
python3 -c "import sys;open('build/rom.hex','w').write('\n'.join('%02x'%b for b in open(sys.argv[1],'rb').read()))" "$1"
iverilog -g2012 -I ../../src/wide -s tb_patcher -o build/tbp.vvp tb_patcher.sv ../../src/wide/gbw_patcher.sv || { echo FAIL compile; exit 1; }
for en in 1 0; do
  vvp -n build/tbp.vvp +en=$en | grep game
  python3 -c "
import sys
o=bytes(int(l,16) for l in open('build/rom_out.hex'))
ref=open(sys.argv[1] if sys.argv[3]=='1' else sys.argv[2],'rb').read()
d=[i for i in range(len(ref)) if o[i]!=ref[i]]
print('en',sys.argv[3],'PASS' if not d else 'FAIL %d bytes differ, first %x'%(len(d),d[0]))" "$2" "$1" $en
done
