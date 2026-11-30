#!/usr/bin/env python3
"""Golden model of the per-game wide view margins (gbw_bg_render with HUD and
sprites), DMG output (2-bit shades). Input: a dump directory with vram.bin
(8 KB), oam.bin (160 B) and regs.txt (scx scy lcdc bgp obp0 obp1, hex).
View: 200x180, centre at (20, 18), HUD = window map row 0 on rows 154..161.
usage: game_model.py DUMPDIR  -> writes DUMPDIR/expect.txt (180 lines of 200
chars: shade 0-3, 'M' masked, '.' centre pixel the PPU draws)."""
import sys, os
W, H, OX, OY, HUDY = 200, 180, 20, 18, 154
d = sys.argv[1]
vram = open(os.path.join(d, 'vram.bin'), 'rb').read()
oam = open(os.path.join(d, 'oam.bin'), 'rb').read()
scx, scy, lcdc, bgp, obp0, obp1 = (int(v, 16) for v in open(os.path.join(d, 'regs.txt')).read().split())
def tpx(t, row, unsigned):
    base = t * 16 if unsigned else 0x1000 + ((t ^ 0x80) - 0x80) * 16
    lo, hi = vram[base + row * 2], vram[base + row * 2 + 1]
    return [((lo >> (7 - i)) & 1) | (((hi >> (7 - i)) & 1) << 1) for i in range(8)]
sh = lambda p, c: (p >> (2 * c)) & 3
out = []
for yw in range(H):
    y = yw - OY
    row = []; bgc = []
    for xw in range(W):
        x = xw - OX
        hud = HUDY <= y < HUDY + 8 and 0 <= x < 160
        if 0 <= y < 144 and 0 <= x < 160:
            row.append('.'); bgc.append(0); continue
        if hud:
            m = 0x1C00 if lcdc & 0x40 else 0x1800
            t = vram[m + (x >> 3)]; c = tpx(t, (y - HUDY) & 7, lcdc & 0x10)[x & 7]
        else:
            py = (y + scy) & 255; px = (x + scx) & 255
            m = 0x1C00 if lcdc & 8 else 0x1800
            t = vram[m + (py >> 3) * 32 + (px >> 3)]; c = tpx(t, py & 7, lcdc & 0x10)[px & 7]
        if not lcdc & 1: c = 0
        row.append(str(sh(bgp, c))); bgc.append(c if not hud else -1)
    if lcdc & 2:
        h = 16 if lcdc & 4 else 8
        for i in range(39, -1, -1):
            Y, X, T, A = oam[i * 4:i * 4 + 4]
            if Y == 0: continue
            sy = Y - 16 - (256 if Y >= 200 else 0); sx = X - 8 - (256 if X >= 200 else 0)
            ln = y - sy
            if not 0 <= ln < h: continue
            r = (h - 1 - ln) if A & 0x40 else ln
            t = (T & 0xFE) | (r >> 3) if h == 16 else T
            px = tpx(t, r & 7, True)
            for c in range(8):
                x = sx + c; xw = x + OX
                if not 0 <= xw < W or row[xw] == '.' or bgc[xw] == -1: continue
                col = px[7 - c] if A & 0x20 else px[c]
                if col == 0 or (A & 0x80 and bgc[xw] != 0): continue
                row[xw] = str(sh(obp1 if A & 0x10 else obp0, col))
    out.append(''.join(row))
open(os.path.join(d, 'expect.txt'), 'w').write('\n'.join(out) + '\n')
