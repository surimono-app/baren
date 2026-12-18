#!/usr/bin/env python3
"""Build the OT1/T1 Courier TFM and VF display catalogs using TeX Gyre Cursor."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory

from build_cm_glyph_assets import RES, ROOT
from build_psnfss_times import FontFamily, build


COURIER = FontFamily(
    tuple('pcr' + style + enc for enc in ('7t', '8t')
          for style in ('r', 'ro', 'rc', 'b', 'bo', 'bc')),
    'courier',
    {'Courier': 'regular', 'Courier-Oblique': 'italic',
     'Courier-Bold': 'bold', 'Courier-BoldOblique': 'bolditalic'},
    'texgyrecursor', 'BarenCursor', 'BarenPSNFSSCourierDisplay.json',
    ('ot1pcr.fd', 't1pcr.fd'))
MANIFEST = 'MANIFEST-BarenPSNFSSCourier.sha256'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--cursor', type=Path, required=True,
                        help='Directory containing the four original Cursor OpenType faces')
    parser.add_argument('--output', type=Path, default=RES)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        generated = Path(tmp)
        manifest = build(args.texmf_dist, args.cursor, generated, COURIER)
        recorded = ROOT / 'Notices' / MANIFEST
        if args.check:
            expected = {name + '.tfm' for name in COURIER.names} | {COURIER.display_file}
            actual = {path.name for pattern in ('pcr*[78]t.tfm', 'BarenPSNFSSCourier*Display.json')
                      for path in args.output.glob(pattern)}
            if actual != expected or {p.name for p in generated.iterdir()} != expected:
                raise SystemExit('Unexpected Courier asset set')
            if recorded.read_text() != manifest:
                raise SystemExit('Original PSNFSS/Cursor inputs differ from recorded digests')
            for path in generated.iterdir():
                if path.read_bytes() != (args.output / path.name).read_bytes():
                    raise SystemExit('Rebuilt asset differs: ' + path.name)
            print('Twelve original TFMs and Cursor virtual-font outline catalogs match.')
        else:
            for path in generated.iterdir():
                (args.output / path.name).write_bytes(path.read_bytes())
            recorded.write_text(manifest)


if __name__ == '__main__':
    main()
