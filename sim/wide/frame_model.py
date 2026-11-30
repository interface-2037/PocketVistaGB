"""Builds inputs for tb_frame and checks the dumped wide frame against a model."""
import random, sys
sys.path.insert(0, '.')
import model as M

def setup(seed):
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
    w = lambda n, d, f='%02x': open('build/' + n, 'w').write('\n'.join(f % x for x in d))
    w('vram0.hex', v0); w('vram1.hex', v1); w('bgpd.hex', bgpd); w('centre.hex', centre, '%04x')
    w('lscx.hex', scx); w('lscy.hex', scy); w('lwx.hex', wx); w('lwin.hex', win, '%x'); w('lcdc_bgp.hex', [lcdc, bgp])
    return v0, v1, bgpd, centre, scx, scy, win, wx, lcdc, bgp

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

def check(seed, docked, view, isgbc, cgbm, orig):
    v0, v1, bgpd, centre, scx, scy, win, wx, lcdc, bgp = setup(seed)
    W, H, Mr, OX = (384, 216, 36, 112) if docked else (320, 288, 72, 80)
    got = [int(l, 16) for l in open('build/frame.hex').read().split()]
    exp = []
    for row in range(H):
        y = row - Mr; s = min(max(y, 0), 143)
        ws = 0xFF if not win[s] else max(wx[s] - 7, 0)
        c = dict(isGBC=isgbc, cgbm=cgbm, duck=0, width=W, ox=OX, y=y, scx=scx[s], scy=scy[s],
                 lcdc=lcdc, bgp=bgp, ws=ws, valid=1)
        line = M.expect(c, v0, v1, bgpd)
        for xw in range(W):
            x = xw - OX
            if view == 1 and ((not docked and (row < 36 or row >= 252 or xw < 40 or xw >= 280)) or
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
        print('PASS (%dx%d, view %d, %s%s)' % (W, H, view, 'GBC' if isgbc else 'DMG', '' if orig else ' colour LUT'))

if __name__ == '__main__':
    a = sys.argv[1:]
    load_lut()
    if a[0] == 'setup': setup(int(a[1]))
    else: check(*map(int, a[1:7]))
