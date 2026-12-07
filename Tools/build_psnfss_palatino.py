#!/usr/bin/env python3
"""Build T1 PSNFSS Palatino metrics and explicit Pagella display derivatives.

The original ppl TFMs and VF instructions determine advances and placement.
The outline source is TeX Gyre Pagella, not an implicit host font fallback.
"""
import argparse
from pathlib import Path
from tempfile import TemporaryDirectory

from build_cm_glyph_assets import RES, ROOT
from build_psnfss_times import FontFamily, build


PALATINO = FontFamily(
    ('pplr8t', 'pplri8t', 'pplro8t', 'pplrc8t',
     'pplb8t', 'pplbi8t', 'pplbo8t', 'pplbc8t'),
    'palatino',
    {'Palatino-Roman': 'regular', 'Palatino-Italic': 'italic',
     'Palatino-Bold': 'bold', 'Palatino-BoldItalic': 'bolditalic'},
    'texgyrepagella', 'BarenPagella', 'BarenPSNFSSPalatinoDisplay.json',
    ('t1ppl.fd',))
MANIFEST = 'MANIFEST-BarenPSNFSSPalatino.sha256'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--pagella', type=Path, required=True,
                        help='Directory containing the four original Pagella OpenType faces')
    parser.add_argument('--output', type=Path, default=RES)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        generated = Path(tmp)
        manifest = build(args.texmf_dist, args.pagella, generated, PALATINO)
        recorded = ROOT / 'Notices' / MANIFEST
        if args.check:
            if recorded.read_text() != manifest:
                raise SystemExit('Original PSNFSS/Pagella inputs differ from recorded digests')
            for path in generated.iterdir():
                if path.read_bytes() != (args.output / path.name).read_bytes():
                    raise SystemExit('Rebuilt asset differs: ' + path.name)
            print('Eight original TFMs and Pagella virtual-font outline catalogs match.')
        else:
            for path in generated.iterdir():
                (args.output / path.name).write_bytes(path.read_bytes())
            recorded.write_text(manifest)


if __name__ == '__main__':
    main()
