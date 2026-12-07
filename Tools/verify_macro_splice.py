#!/usr/bin/env python3
"""Compare bounded shared macro splices with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path
from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/macro-splice'
BOUNDARIES = {
    '13-rejected-nonlong-paragraph.tex': 'Paragraph ended',
    '14-rejected-unused-outer-argument.tex': 'Forbidden outer control sequence',
    '15-rejected-prefix-mismatch.tex': 'Macro prefix does not match',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='SPLICE:',
                    scope='A single parameter occurrence with literal prefix and suffix retains '
                          'three existing token slices in one execution frame. Traces and physical '
                          'output compare grouped/delimited/long/protected arguments, saved meanings, '
                          'current token categories, assignment callbacks, scanner boundaries and '
                          'unchanged repeated/escaped-parameter fallback paths with original TeX.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
