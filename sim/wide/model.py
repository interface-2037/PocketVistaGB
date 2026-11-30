"""Golden model for gbw_bg_render: generates random cases, and checks RTL output."""
import random, sys

SENT = 0xFFFF
CELLS = [1] * 2048   # all cells fresh unless gen() sets a pattern

def gen(seed, n, path):
    r = random.Random(seed)
    vram0 = [r.randrange(256) for _ in range(8192)]
    vram1 = [r.randrange(256) for _ in range(8192)]
    bgpd = [r.randrange(256) for _ in range(64)]
    global CELLS
    CELLS = [int(r.random() > 0.2) for _ in range(2048)]   # 20 % stale cells
    open(path + 'cells.hex', 'w').write('\n'.join(str(c) for c in CELLS))
    cases = []
    for i in range(n):
        mode = r.choice(['dmg', 'cgb', 'compat', 'duck'])
        isGBC = mode in ('cgb', 'compat'); cgbm = mode == 'cgb'; duck = mode == 'duck'
        width, ox = r.choice([(320, 80), (384, 112), (240, 40), (256, 48)])
        y = r.choice([r.randrange(-72, 0), r.randrange(0, 144), r.randrange(144, 216), -1, 0, 143, 144])
        ws = r.choice([0xFF, 0xFF, 0xFF, 0, r.randrange(1, 160)])
        valid = r.random() > 0.05
        c = dict(isGBC=int(isGBC), cgbm=int(cgbm), duck=int(duck), width=width, ox=ox, y=y,
                 scx=r.randrange(256), scy=r.randrange(256), lcdc=r.randrange(256), bgp=r.randrange(256),
                 ws=ws, valid=int(valid))
        cases.append(c)
    with open(path + 'vram0.hex', 'w') as f: f.write('\n'.join('%02x' % v for v in vram0))
    with open(path + 'vram1.hex', 'w') as f: f.write('\n'.join('%02x' % v for v in vram1))
    with open(path + 'bgpd.hex', 'w') as f: f.write('\n'.join('%02x' % v for v in bgpd))
    with open(path + 'cases.hex', 'w') as f:
        for c in cases:
            f.write('%x %x %x %03x %02x %03x %02x %02x %02x %02x %02x %x\n' % (
                c['isGBC'], c['cgbm'], c['duck'], c['width'], c['ox'], c['y'] & 0x3FF,
                c['scx'], c['scy'], c['lcdc'], c['bgp'], c['ws'], c['valid']))
    return vram0, vram1, bgpd, cases

def expect(c, vram0, vram1, bgpd):
    out = []
    lcdc = c['lcdc']; duck = c['duck']; cgb = c['isGBC'] and c['cgbm']
    map_sel = (lcdc >> 2) & 1 if duck else (lcdc >> 3) & 1
    data_sel = (lcdc >> 4) & 1
    bg_ena = ((lcdc >> 6) & 1 if duck else lcdc & 1) or cgb
    y = c['y']; in_rows = 0 <= y < 144
    row = (y + c['scy']) & 255
    for xw in range(384):
        if xw >= c['width']: out.append(SENT); continue
        x = xw - c['ox']
        if in_rows and 0 <= x < 160: out.append(SENT); continue
        ws = c['ws']
        if (not c['valid']) or (ws != 0xFF and (ws == 0 or x >= ws)):
            out.append(0x8000); continue
        col = (x + c['scx']) & 255
        maddr = 0x1800 | (map_sel << 10) | ((row >> 3) << 5) | (col >> 3)
        if not CELLS[maddr & 0x7FF]:
            out.append(0x8000); continue
        tile = vram0[maddr]; attr = vram1[maddr] if cgb else 0
        bank = vram1 if (attr >> 3) & 1 else vram0
        tl = row & 7
        if attr & 0x40: tl = 7 - tl
        a12 = 0 if data_sel else (0 if tile & 0x80 else 1)
        base = (a12 << 12) | (tile << 4) | (tl << 1)
        lo, hi = bank[base], bank[base | 1]
        px = col & 7
        b = px if attr & 0x20 else 7 - px
        ci = (((hi >> b) & 1) << 1) | ((lo >> b) & 1)
        bgp = c['bgp']
        shade = bgp & 3 if (not bg_ena or ci == 0) else (bgp >> (2 * ci)) & 3
        if c['isGBC']:
            pi = ((attr & 7) << 3 | ci << 1) if c['cgbm'] else (shade << 1)
            pix = ((bgpd[pi | 1] & 0x7F) << 8) | bgpd[pi]
        else:
            pix = shade
        out.append(pix)
    return out

if __name__ == '__main__':
    cmd, seed, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    v0, v1, p, cases = gen(seed, n, 'build/')
    if cmd == 'check':
        got = [int(l, 16) for l in open('build/out.hex').read().split()]
        bad = 0
        for i, c in enumerate(cases):
            exp = expect(c, v0, v1, p)
            g = got[i * 384:(i + 1) * 384]
            if g != exp:
                bad += 1
                if bad <= 3:
                    k = next(j for j in range(384) if g[j] != exp[j])
                    print('case %d %s: first diff at xw %d got %04x exp %04x' % (i, c, k, g[k], exp[k]))
        print('PASS' if bad == 0 else 'FAIL (%d of %d cases)' % (bad, len(cases)))
