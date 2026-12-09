#!/usr/bin/env python3
"""Compare protected integer iteration with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-integer-inline'
BOUNDARIES = {
    'negative/zero-step.tex': 'Integer step cannot be zero',
    'negative/overflow.tex': 'Integer expression arithmetic overflow',
    'negative/undefined-bound.tex': 'Undefined control sequence',
    'negative/invalid-callback-parameter.tex': 'Undefined parameter in macro definition',
}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(
        args.cli.resolve(), args.texmf_dist.resolve(),
        args.wasm.resolve() if args.wasm else None, args.keep.resolve() if args.keep else None,
        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='BAREN-STEP:',
        require_reference_format=True,
        scope='Protected inline integer iteration with the nn, nnn, and nnnn forms. '
              'Shared mapping counter, current global callback setter, current iteration and cleanup '
              'helpers, globally retained callbacks, negative and positive globaldefs, assignment '
              'hooks, evaluated bounds, nested loops, ordinary and mapping breaks, protected edef, '
              'saved wrappers, and callback boxes and rules. Zero steps, arithmetic overflow, '
              'undefined bounds, and invalid callback parameters remain explicit errors. '
              'This does not certify arbitrary inline mappings of other expl3 data types.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
