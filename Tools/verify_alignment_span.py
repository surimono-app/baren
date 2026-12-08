#!/usr/bin/env python3
"""Compare finite primitive column spans and multicolumn with original pdfTeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/alignment-span'
BOUNDARIES = {
    'negative/column-range.tex': 'Alignment column exceeds the TeX dimension range',
    'negative/span-range.tex': 'Alignment span exceeds the TeX dimension range',
    'negative/extra-span.tex': 'Extra alignment tab in halign',
    'negative/unclosed-group.tex': 'Unclosed group at end of alignment entry',
    'negative/assignment-prefix.tex': 'Invalid assignment prefix at end of alignment entry',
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
                    trace_prefix='BAREN-SPAN:', scope='Ordinary spans and original multispan/multicolumn in boxed '
                    'primitive alignments, including width constraints, tabskip, scope, row nodes, and deferred writes. '
                    'Longtable pagination remains a separate acceptance scope.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
