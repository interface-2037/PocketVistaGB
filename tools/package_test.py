#!/usr/bin/env python3
"""Package the PocketVistaGB video test build.

Run from the repo root after a Quartus build:
    python tools/package_test.py
Reads src/output_files/ap_core.rbf, writes the bit-reversed pvgbtest.rbf_r into
the core folder and zips pkg/pvgb-test into dist/PVGBTest_<date>.zip.
Unzip that onto the root of the SD card.
"""
import datetime, os, sys, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RBF = os.path.join(ROOT, 'src', 'output_files', 'ap_core.rbf')
PKG = os.path.join(ROOT, 'pkg', 'pvgb-test')
CORE = os.path.join(PKG, 'Cores', 'interface2037.PVGBTest')

REV = bytes(int(f'{b:08b}'[::-1], 2) for b in range(256))

def main():
    if not os.path.exists(RBF):
        sys.exit(f'missing {RBF}: build first (quartus_sh --flow compile ap_core in src/)')
    data = open(RBF, 'rb').read()
    open(os.path.join(CORE, 'pvgbtest.rbf_r'), 'wb').write(data.translate(REV))
    os.makedirs(os.path.join(ROOT, 'dist'), exist_ok=True)
    out = os.path.join(ROOT, 'dist', f'PVGBTest_{datetime.date.today():%Y%m%d}.zip')
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
        for d, _, files in os.walk(PKG):
            for f in files:
                p = os.path.join(d, f)
                z.write(p, os.path.relpath(p, PKG))
    print(out)

if __name__ == '__main__':
    main()
