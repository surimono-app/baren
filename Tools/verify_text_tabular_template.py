#!/usr/bin/env python3
"""Compare class-based text tables and their paragraph boxes with the frozen LaTeX format."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/text-tabular-template'
BOUNDARIES = {
    'negative/extra.tex': 'Extra alignment tab in halign',
    'negative/span.tex': 'Extra alignment tab in halign',
    'negative/cline.tex': 'Extra alignment tab in halign',
    'negative/cell.tex': r'Unsupported control sequence \noalign',
    'negative/rule.tex': r'Unsupported control sequence \noalign',
    'negative/preamble.tex': r'Unsupported material in a packed vbox: \@latex@error',
    'negative/math-material.tex': 'Extra math material around a text tabular is unsupported',
    'negative/page-callback.tex': 'Box callbacks or nonstandard font protection during standard page output',
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='TB=', require_reference_format=True, latex_engine='pdflatex',
                    scope='Text tabular and tabular* for Computer Modern class documents. '
                          'The alignment, paragraph columns, span widths, rules, nested boxes, scope and '
                          'deferred writes are compared with the original DVI and selected traces.')
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    return 0 if report['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
