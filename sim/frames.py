# Turns build/frames.hex from tb_test_video into PNGs of the wide test pattern.
import sys, zlib, struct
rows = {}
for line in open('build/frames.hex'):
    f, v = line.split(); rows.setdefault(int(f), []).append(int(v, 16))
def png(path, w, h, px):
    raw = b''.join(b'\x00' + b''.join(struct.pack('>I', p)[1:] for p in px[y*w:(y+1)*w]) for y in range(h))
    def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))
for f, (w, h, name) in {2: (320, 288, 'handheld_320x288'), 5: (384, 216, 'docked_384x216')}.items():
    px = rows[f]; assert len(px) == w * h, (f, len(px)); png(f'build/{name}.png', w, h, px); print('wrote', name)
