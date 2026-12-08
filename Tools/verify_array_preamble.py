#!/usr/bin/env python3
"""Compare the standard alignment preamble parser with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/array-preamble'
BOUNDARIES = {
    'negative/outer-physical-text.tex': 'Unsupported control sequence \\halign',
    'negative/outer-physical-rules.tex': 'Unsupported control sequence \\halign',
    'negative/unknown-column.tex': 'Illegal character in array arg',
    'negative/missing-at-expression.tex': 'Missing @-exp in array arg',
    'negative/missing-paragraph-width.tex': 'Missing p-arg in array arg',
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
                    trace_prefix='BAREN-PREAM:', scope='Original standard l/c/r, p, @ and repetition column '
                    'preamble generation, current helper meanings, saved parser aliases, local state, '
                    'assignment callbacks, error callbacks, and generated text/rule alignments. '
                    'Longtable pagination and extended array package syntax are separate boundaries.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
