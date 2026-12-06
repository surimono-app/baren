#!/usr/bin/env python3
"""Compare bounded expl3 error-message interpolation with pinned original TeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-message-errors'
EXPECTED = json.loads((FIXTURES / 'expected.json').read_bytes())
BOUNDARIES = {name: row['errors'][0].removeprefix('! ')
              for name, row in EXPECTED['cases'].items() if row['exit']}
BOUNDARIES['redirection.tex'] = r'Unsupported control sequence \msg_redirect_name:nnn'


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='BAREN-MESSAGE:',
                    scope='Protected error calls, current base wrappers, unexpanded n arguments, expanded e arguments, four message substitutions, current templates and unknown-message diagnostics. Error redirection remains explicitly unsupported; terminal wrapping and other message classes are not inferred from these cases.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
