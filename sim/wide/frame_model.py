"""Builds inputs for tb_frame and checks the dumped wide frame against a model."""
import random, sys
sys.path.insert(0, '.')
import model as M

def setup(seed, game=0):
    r = random.Random(seed)
    v0 = [r.randrange(256) for _ in range(8192)]; v1 = [r.randrange(256) for _ in range(8192)]
    bgpd = [r.randrange(256) for _ in range(64)]
    centre = [r.randrange(1 << 15) for _ in range(23040)]
    scx = [(i * 3 + 17) & 255 for i in range(144)]
    scy = [(200 + (i // 40) * 9) & 255 for i in range(144)]
    win = [0] * 144; wx = [0] * 144
    for i in (10, 11, 12): win[i], wx[i] = 1, 87          # window from x 80
    for i in range(130, 144): win[i], wx[i] = 1, 7         # bottom HUD, full width
    lcdc, bgp = 0x91 | (r.randrange(2) << 3) | (r.randrange(2) << 4), r.randrange(256)
    oam = []
    if game:   # per-game view: no window (the HUD is drawn by the core), sprites on
        win = [0] * 144
        lcdc |= 0x02 | (r.randrange(2) << 2) | (r.randrange(2) << 6)
        for i in range(40):   # sprites around and across the 200x180 view
            oam += [r.choice([0, r.randrange(256), r.randrange(0, 40), r.randrange(150, 190), r.randrange(235, 256)]),
                    r.choice([r.randrange(256), r.randrange(0, 30), r.randrange(160, 190), r.randrange(235, 256)]),
                    r.randrange(256), r.randrange(256) & 0xF0]
    open('build/oam.hex', 'w').write('\n'.join('%02x' % x for x in (oam or [0] * 160)))
    open('build/obp.hex', 'w').write('\n'.join('%02x' % x for x in (0xE4 ^ (seed & 0xFF), 0x1B)))
    w = lambda n, d, f='%02x': open('build/' + n, 'w').write('\n'.join(f % x for x in d))
    w('vram0.hex', v0); w('vram1.hex', v1); w('bgpd.hex', bgpd); w('centre.hex', centre, '%04x')
    w('lscx.hex', scx); w('lscy.hex', scy); w('lwx.hex', wx); w('lwin.hex', win, '%x'); w('lcdc_bgp.hex', [lcdc, bgp])
    return v0, v1, bgpd, centre, scx, scy, win, wx, lcdc, bgp, oam

LUT = []
def load_lut():
    for l in open('../../src/gb/lcd_color_lut.mif'):
        if ':' in l and l[:4].strip().isalnum():
            LUT.extend(int(x, 16) for x in l.split(':')[1].replace(';', '').split())
    open('build/lut.hex', 'w').write('\n'.join('%02x' % v for v in LUT))

def colour(d15, isgbc, orig=1):
    if isgbc and not orig:
        r5, g5, b5 = d15 & 31, (d15 >> 5) & 31, (d15 >> 10) & 31
        return (LUT[r5 * 32 + r5] << 16) | (LUT[b5 * 32 + g5] << 8) | LUT[b5 * 32 + b5]
    if isgbc:
        r5, g5, b5 = d15 & 31, (d15 >> 5) & 31, (d15 >> 10) & 31
        e = lambda c: (c << 3) | (c >> 2)
        return (e(r5) << 16) | (e(g5) << 8) | e(b5)
    g = [255, 173, 82, 0][d15 & 3]
    return (g << 16) | (g << 8) | g

def game_line(line, y, W, OX, v0, scx, scy, lcdc, bgp, oam, obp):
    """HUD strip (window map row 0 on rows 154..161, x 0..159) and margin sprites
    (OAM 39..0, Y 0 hidden, X/Y >= 200 negative), as gbw_bg_render draws them
    in the per-game view. DMG only (pixel = 2-bit shade)."""
    def tpx(t, row, unsigned):
        base = t * 16 if unsigned else 0x1000 + ((t ^ 0x80) - 0x80) * 16
        lo, hi = v0[base + row * 2], v0[base + row * 2 + 1]
        return [((lo >> (7 - i)) & 1) | (((hi >> (7 - i)) & 1) << 1) for i in range(8)]
    sh = lambda p, c: (p >> (2 * c)) & 3
    line = list(line); bgc = [0] * W; ok = [True] * W
    for xw in range(W):
        x = xw - OX
        if 0 <= y < 144 and 0 <= x < 160: ok[xw] = False; continue
        if line[xw] & 0x8000: ok[xw] = False; continue
        if 154 <= y < 162 and 0 <= x < 160:
            m = 0x1C00 if lcdc & 0x40 else 0x1800
            c = tpx(v0[m + (x >> 3)], y - 154, lcdc & 0x10)[x & 7]
            line[xw] = sh(bgp, c if lcdc & 1 else 0); ok[xw] = False
        else:
            py, px = (y + scy) & 255, (x + scx) & 255
            m = 0x1C00 if lcdc & 8 else 0x1800
            bgc[xw] = tpx(v0[m + (py >> 3) * 32 + (px >> 3)], py & 7, lcdc & 0x10)[px & 7] if lcdc & 1 else 0
    h = 16 if lcdc & 4 else 8
    for i in range(39, -1, -1):
        Y, X, T, A = oam[i * 4:i * 4 + 4]
        if Y == 0: continue
        sy = Y - 16 - (256 if Y >= 200 else 0); sx = X - 8 - (256 if X >= 200 else 0)
        ln = y - sy
        if not 0 <= ln < h: continue
        r = (h - 1 - ln) if A & 0x40 else ln
        px = tpx((T & 0xFE) | (r >> 3) if h == 16 else T, r & 7, True)
        for c in range(8):
            xw = sx + c + OX
            if not 0 <= xw < W or not ok[xw]: continue
            col = px[7 - c] if A & 0x20 else px[c]
            if col == 0 or (A & 0x80 and bgc[xw] != 0): continue
            line[xw] = sh(obp[1] if A & 0x10 else obp[0], col)
    return line

def check(seed, docked, view, isgbc, cgbm, orig, game=0):
    v0, v1, bgpd, centre, scx, scy, win, wx, lcdc, bgp, oam = setup(seed, game)
    W, H, Mr, OX = (384, 216, 36, 112) if docked else (320, 288, 72, 80)
    if game: W, H, Mr, OX = 200, 180, 18, 20
    obp = (0xE4 ^ (seed & 0xFF), 0x1B)
    got = [int(l, 16) for l in open('build/frame.hex').read().split()]
    exp = []
    for row in range(H):
        y = row - Mr; s = min(max(y, 0), 143)
        ws = 0xFF if not win[s] else max(wx[s] - 7, 0)
        c = dict(isGBC=isgbc, cgbm=cgbm, duck=0, width=W, ox=OX, y=y, scx=scx[s], scy=scy[s],
                 lcdc=lcdc, bgp=bgp, ws=ws, valid=1)
        line = M.expect(c, v0, v1, bgpd)
        if game: line = game_line(line, y, W, OX, v0, scx[s], scy[s], lcdc, bgp, oam, obp)
        for xw in range(W):
            x = xw - OX
            if not game and view == 1 and ((not docked and (row < 36 or row >= 252 or xw < 40 or xw >= 280)) or
                              (docked and (xw < 64 or xw >= 320))):
                exp.append(0); continue
            if 0 <= y < 144 and 0 <= x < 160:
                exp.append(colour(centre[y * 160 + x], isgbc, orig)); continue
            p = line[xw]
            exp.append(0 if p & 0x8000 else colour(p, isgbc, orig))
    if len(got) != len(exp):
        print('FAIL: %d pixels, expected %d' % (len(got), len(exp))); return
    bad = [i for i in range(len(exp)) if got[i] != exp[i]]
    if bad:
        i = bad[0]; print('FAIL: %d pixels differ, first at row %d col %d got %06x exp %06x' % (len(bad), i // W, i % W, got[i], exp[i]))
    else:
        print('PASS (%dx%d, view %d, %s%s%s)' % (W, H, view, 'GBC' if isgbc else 'DMG', '' if orig else ' colour LUT', ', game view' if game else ''))

if __name__ == '__main__':
    a = sys.argv[1:]
    load_lut()
    if a[0] == 'setup': setup(int(a[1]), int(a[2]) if len(a) > 2 else 0)
    else: check(*map(int, a[1:8]))
