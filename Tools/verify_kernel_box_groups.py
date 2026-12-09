#!/usr/bin/env python3
"""Compare kernel color groups and counter assignments in packed vertical boxes."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/kernel-box-groups'
BOUNDARIES = {'negative/undefined-counter.tex': 'Undefined LaTeX counter: missing'}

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
        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='BAREN-KBOX:',
        require_reference_format=True,
        scope='Kernel color@setgroup and color@endgroup with current begin/endgraf helpers, '
              'saved wrappers, local state, aftergroup, copied and discarded writes. '
              'Setcounter/addtocounter execute their ordinary global assignments inside packed '
              'vertical boxes, preserving current register aliases, assignment hooks, '
              'globaldefs and everyvbox. This does not certify arbitrary AMS or caption output.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
