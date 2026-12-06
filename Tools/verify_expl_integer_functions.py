#!/usr/bin/env python3
"""Compare expandable integer selection and iteration with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-integer-functions'
BOUNDARIES = {'negative/comparison-overflow.tex': 'Integer expression arithmetic overflow', 'negative/comparison-relation.tex': 'Invalid ifnum comparison', 'negative/min-max-overflow.tex': 'Integer expression arithmetic overflow', 'negative/step-overflow.tex': 'Integer expression arithmetic overflow', 'negative/undefined-operand.tex': 'Undefined control sequence', 'negative/zero-step.tex': 'Integer step cannot be zero', 'unsupported/large-iteration.tex': 'TeX execution limit exceeded'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='BAREN-INT-FN:', scope='Original expandable integer comparisons, minimum and maximum; ascending, descending, and empty stepping; evaluated numeric bounds; current callbacks; nested iteration and breaks; protected callbacks; token aliases; saved numeric primitives; numeric leading or trailing space aliases. Invalid comparison relations, zero steps, and arithmetic overflow are rejected. Original-valid loops exceeding the shared execution budget remain explicitly unsupported.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
