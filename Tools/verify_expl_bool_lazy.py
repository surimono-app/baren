#!/usr/bin/env python3
"""Compare lazy Boolean conjunction and disjunction with pinned original TeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-bool-lazy'
BOUNDARIES = {
    'selected-invalid-and.tex': 'Undefined control sequence',
    'selected-invalid-or.tex': 'Undefined control sequence',
    'invalid-expression.tex': 'Expected && in Boolean expression',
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
                    trace_prefix='BAREN-LAZY:',
                    scope='Lazy conjunction and disjunction in predicate, T, F and TF forms; short-circuited undefined and recursive operands, selected Boolean expressions, nested predicates, aliases and current helpers. Selected invalid operands and malformed Boolean operators remain errors. Other Boolean operations are not inferred from these cases.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
