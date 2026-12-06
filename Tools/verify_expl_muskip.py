#!/usr/bin/env python3
"""Compare expl3 math glue helpers with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-muskip'
BOUNDARIES = {
    'negative/allocation-limit.tex': 'No room for a new',
    'negative/duplicate-register.tex': 'Control sequence already defined',
    'negative/existing-macro.tex': 'Control sequence already defined',
    'negative/named-duplicate.tex': 'Control sequence already defined',
    'negative/undefined-name.tex': 'Invalid csname token',
    'negative/operations-division-zero.tex': 'Integer expression division by zero',
    'negative/operations-duplicate-constant.tex': 'Control sequence already defined',
    'negative/operations-overflow.tex': 'Expected a math unit (mu)',
    'negative/operations-undefined-source.tex': 'Expected a dimension coefficient',
    'negative/operations-unit-mismatch.tex': 'Expected a math unit (mu)',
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
                    trace_prefix='BAREN-MUSKIP', scope='Original math-glue allocation, constants, scratch identities, '
                    'local and global assignment, independent value copies, arithmetic, zero-or-create, '
                    'existence predicates, named and value variants, current helpers, saved primitives, '
                    'globaldefs, allocation bounds and assignment-hook order. Debug show/log helpers are not included.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
