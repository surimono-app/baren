#!/usr/bin/env python3
"""Compare finite floating-point literals with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-fp-literals'
FINITE_BOUNDARY = 'Floating-point expressions beyond a finite scalar literal are unsupported'
BOUNDARIES = {
    'negative/duplicate.tex': 'Control sequence already defined',
    'negative/token-constant-duplicate.tex': 'Control sequence already defined',
    'negative/exponent-overflow-positive.tex': 'Number too big',
    'negative/exponent-overflow-negative.tex': 'Number too big',
    'negative/invalid.tex': FINITE_BOUNDARY,
    'negative/undefined.tex': 'Undefined control sequence',
    'negative/overflow.tex': FINITE_BOUNDARY,
    'unsupported/arithmetic.tex': FINITE_BOUNDARY,
    'unsupported/function.tex': FINITE_BOUNDARY,
    'unsupported/infinite.tex': FINITE_BOUNDARY,
    'unsupported/nan.tex': FINITE_BOUNDARY,
    'unsupported/tuple.tex': FINITE_BOUNDARY,
    'unsupported/underflow.tex': FINITE_BOUNDARY,
    'unsupported/nonfinite-decimal.tex': 'Nonfinite and tuple floating-point conversion is unsupported',
    'unsupported/nan-decimal.tex': 'Nonfinite and tuple floating-point conversion is unsupported',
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
                    trace_prefix='BAREN-FPL:', scope='Finite scalar literal assignment and decimal conversion with sixteen significant decimal digits, round-to-nearest ties-to-even, signed zero, scientific notation, value copies, constants, named/value variants, grouping, globaldefs, current parser and setter definitions, saved aliases and assignment callbacks. General arithmetic, functions, nonfinite values, tuples and configurable overflow/underflow handling remain unsupported.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
