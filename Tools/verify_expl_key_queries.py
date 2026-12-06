#!/usr/bin/env python3
"""Compare key existence, deletion and independent choice children with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-key-queries'
BOUNDARIES = {
    'negative/deletion-value.tex': 'undefine: does not take a value',
    'negative/afterassignment.tex': 'Pending afterassignment is unsupported for key deletion',
    'negative/globaldefs.tex': 'Nonzero globaldefs is unsupported',
    'negative/boolean-declaration-hook.tex': 'Pending afterassignment is unsupported for boolean key declaration',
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
                    trace_prefix='BAREN-KEY-QUERY:',
                    scope='Expandable key existence predicates with unexpanded n arguments, second-argument expansion variants, exact-key deletion, group restoration, independent choice and boolean children, and alias behavior. Pending parser assignment hooks and nonzero globaldefs remain explicit original-valid unsupported inputs.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
