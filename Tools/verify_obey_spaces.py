#!/usr/bin/env python3
"""Compare ordinary active spaces with fresh, frozen original observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/obey-spaces'
BOUNDARIES = {
    'negative/undefined-helper.tex': 'Undefined control sequence',
    'negative/long-prefix.tex': 'Expected a macro definition',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
        args.wasm.resolve() if args.wasm else None, args.keep.resolve() if args.keep else None,
        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='BAREN-OBS:',
        scope='The original obeyspaces definition and initial active-space meaning, '
              'current obeyedspace copies, saved public and hidden robust command meanings, '
              'grouping, globaldefs and assignment callbacks, existing versus newly scanned '
              'tokens, ordinary line/comment/tab behavior, repeated breakable spaces and '
              'space-factor-dependent widths. The tabu space-capture pattern is a focused '
              'input; these observations do not establish complete tabu package or manuscript support.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
