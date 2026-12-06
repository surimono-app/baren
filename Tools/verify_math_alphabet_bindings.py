#!/usr/bin/env python3
"""Compare math-alphabet rebinding with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/math-alphabet-bindings'
BOUNDARIES = {
    'negative/ordinary-math-alphabet.tex': 'Math alphabet already defined',
    'negative/private-implementation.tex': 'Math alphabet already defined',
    'negative/private-alphabet-replaced.tex': 'Math alphabet already defined',
    'negative/unboxed-preamble.tex': 'Math before begin of document',
    'negative/unknown-symbol.tex': 'Unknown symbol font',
    'unsupported/set-symbol-alphabet.tex': 'SetMathAlphabet on a symbol-font alphabet is unsupported',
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
                    trace_prefix='BAREN-MA:', scope='Math-alphabet rebinding to symbol fonts, ordinary and robust wrapper replacement, repeated bindings, transitions between independent alphabets and shared symbol fonts, and font changes after a preamble box used an alphabet. The unchanged euscript plus mathrsfs package-loading input is included; it does not establish RSFS glyph rendering. SetMathAlphabet applied directly to a symbol-font alphabet remains unsupported.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
