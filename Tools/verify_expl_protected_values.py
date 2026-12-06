#!/usr/bin/env python3
"""Compare protected variable-value expansion with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

BOUNDARIES = {
    'current-values.tex': 'Hook initialization with a redefined \\exp_not:V is unsupported',
    'negative/backend-hook-redefinition.tex': 'Hook initialization with a redefined \\exp_not:V is unsupported',
    'negative/undefined-variable.tex': 'Undefined expl3 variable',
    'negative/undefined-name.tex': 'Expected an internal integer, dimension, glue or token register',
    'negative/relax-variable.tex': 'Expected an internal integer, dimension, glue or token register',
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
                    fixtures=ROOT / 'Tests/Fixtures/expl-protected-values',
                    boundary_reasons=BOUNDARIES, trace_prefix='BAREN-KEEPVALUE:',
                    scope='Protected extraction of macro and register values, literal or expanded variable names, grouping, saved primitive identity, protected macro bodies, and rejected undefined or relax variables. Nested tokens are retained without full expansion. Scoped or explicitly restored exp_not:V redefinitions preserve named-variant independence; a replacement retained into document hook compilation or later first-page callback registration is explicitly unsupported.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
