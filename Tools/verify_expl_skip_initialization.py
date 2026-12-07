#!/usr/bin/env python3
"""Compare glue initialization and named value assignment with original TeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-skip-initialization'
BOUNDARIES = {
    '15-invalid-named-target.tex': 'Invalid csname token',
    '16-rejected-forced-duplicate.tex': 'Control sequence already defined',
    '17-rejected-undefined-value.tex': 'Undefined expl3 variable',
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
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES,
                    boundary_reasons=BOUNDARIES, trace_prefix='SKIP:',
                    scope='Original create-or-clear glue helpers and their current existence, '
                          'constructor and zeroing dependencies; reserved zero and scratch '
                          'register identities; saved dimension-helper meanings; local/global '
                          'scope and assignment callbacks; and name/value assignment variants '
                          'using the saved glue-expression primitive. These observations do '
                          'not establish complete package or manuscript support.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
