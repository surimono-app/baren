#!/usr/bin/env python3
"""Build the OT1/T1 Helvetica TFM and VF display catalogs using TeX Gyre Heros."""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory

from build_cm_glyph_assets import RES, ROOT
from build_psnfss_times import FontFamily, build


HELVETICA = FontFamily(
    tuple('phv' + style + enc for enc in ('7t', '8t')
          for style in ('r', 'ro', 'rc', 'b', 'bo', 'bc')),
    'helvetic',
    {'Helvetica': 'regular', 'Helvetica-Oblique': 'italic',
     'Helvetica-Bold': 'bold', 'Helvetica-BoldOblique': 'bolditalic'},
    'texgyreheros', 'BarenHeros', 'BarenPSNFSSHelveticaDisplay.json',
    ('ot1phv.fd', 't1phv.fd'))
MANIFEST = 'MANIFEST-BarenPSNFSSHelvetica.sha256'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--heros', type=Path, required=True,
                        help='Directory containing the four original Heros OpenType faces')
    parser.add_argument('--output', type=Path, default=RES)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        generated = Path(tmp)
        manifest = build(args.texmf_dist, args.heros, generated, HELVETICA)
        recorded = ROOT / 'Notices' / MANIFEST
        if args.check:
            expected = {name + '.tfm' for name in HELVETICA.names} | {HELVETICA.display_file}
            actual = {path.name for pattern in ('phv*[78]t.tfm', 'BarenPSNFSSHelvetica*Display.json')
                      for path in args.output.glob(pattern)}
            if actual != expected or {p.name for p in generated.iterdir()} != expected:
                raise SystemExit('Unexpected Helvetica asset set')
            if recorded.read_text() != manifest:
                raise SystemExit('Original PSNFSS/Heros inputs differ from recorded digests')
            for path in generated.iterdir():
                if path.read_bytes() != (args.output / path.name).read_bytes():
                    raise SystemExit('Rebuilt asset differs: ' + path.name)
            print('Twelve original TFMs and Heros virtual-font outline catalogs match.')
        else:
            for path in generated.iterdir():
                (args.output / path.name).write_bytes(path.read_bytes())
            recorded.write_text(manifest)


if __name__ == '__main__':
    main()
