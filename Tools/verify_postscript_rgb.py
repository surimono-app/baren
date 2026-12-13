#!/usr/bin/env python3
"""Verify exact 0/1 raw RGB against original DVI and direct-PDF behavior."""
import argparse
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, PhysicalDVI
from dvi_import import Importer
from verify_postscript_black import verify as verify_raw_color
from verify_pgf_text_box import page_paint, svg_paint

FIXTURES = ROOT / 'Tests/Fixtures/postscript-rgb'
PAPER = (40258437, 52099153)


class RGBDVI(PhysicalDVI):
    """Read the finite raw state separately from dvips' logical color stack."""
    def __init__(self, path, dist):
        super().__init__(path.read_bytes(), PAPER,
                         lambda name, ext: next(dist.glob('fonts/' + ext + '/**/' + name + '.' + ext), None))
        self.raw_rgb = None

    def begin(self):
        self.raw_rgb = None
        super().begin()

    def special(self, payload):
        words = payload.split()
        if len(words) == 5 and words[0] == b'ps:' and words[-1] == b'setrgbcolor':
            if any(channel not in (b'0', b'1') for channel in words[1:4]):
                self.reject('Raw RGB requires exact 0/1 channels')
            self.raw_rgb = int.from_bytes(bytes(255 if value == b'1' else 0 for value in words[1:4]), 'big')
            return
        if words[:1] == [b'color']:
            self.raw_rgb = None
        super().special(payload)

    def mark(self, kind, mark):
        ink = self.ink if self.raw_rgb is None else self.raw_rgb
        if ink is not None:
            mark['fillRGB'] = ink
        Importer.mark(self, kind, mark)


def verify(cli, dist, driver_dist, wasm=None, keep=None):
    with TemporaryDirectory(prefix='baren-raw-rgb-') as temporary:
        work = keep or Path(temporary)
        result = verify_raw_color(cli, dist, driver_dist, wasm, work, fixtures=FIXTURES, dvi_type=RGBDVI,
                                  scope='Exact binary RGB channels; logical stack, saved boxes, page reset, original DVI geometry and PDF ink, direct-PDF no-effect, normalized DVI, exact SVG/IR paint and optional Native/Wasm. This binary palette does not cover fractional RGB. Arbitrary PostScript remains unsupported. PGF text has a separate original comparison.')
        for row in result['cases']:
            if row['nativeExit']:
                continue
            directory = work / Path(row['case']).stem
            native = directory / 'native'
            document = json.loads((native / 'pages.json').read_bytes())
            for page in document['pages']:
                if 'paintOrder' not in page:
                    if page.get('paths'):
                        raise ValueError('Vector page has no explicit paint order')
                    # Ordinary pages without a color event use the renderer's
                    # defined glyph-then-rule order (for example page reset).
                    page['paintOrder'] = ([{'kind': 'run', 'index': i} for i in range(len(page['runs']))]
                                          + [{'kind': 'rule', 'index': i} for i in range(len(page['rules']))])
            rendered = directory / 'static.html'
            subprocess.run(['node', str(ROOT / 'Tools/prerender.mjs'), str(native / 'index.html'), '-o', str(rendered)],
                           capture_output=True, timeout=90, check=True)
            row['svgPaintEqual'] = svg_paint(rendered.read_text()) == page_paint(document)
            row['allChecksPass'] = row['allChecksPass'] and row['svgPaintEqual']
        result['allChecksPass'] = bool(result['cases']) and all(row['allChecksPass'] for row in result['cases'])
        return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--driver-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    result = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.driver_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, args.keep.resolve() if args.keep else None)
    print(json.dumps(result, indent=2))
    raise SystemExit(0 if result['allChecksPass'] else 1)
