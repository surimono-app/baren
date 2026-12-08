#!/usr/bin/env python3
"""Compare standard array and tabular row terminators with frozen original pdfTeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/array-row-break'
BOUNDARIES = {
    'negative/invalid-dimension.tex': 'Expected a dimension coefficient',
    'negative/tabular-invalid-dimension.tex': 'Expected a dimension coefficient',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='BAREN-ROW:', scope='Original protected standard array and tabular row terminators, stars, '
                    'positive/zero/negative optional dimensions, saved meanings, and current helpers in boxed '
                    'primitive alignments. Longtable pagination remains a separate scope.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
