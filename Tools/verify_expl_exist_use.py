#!/usr/bin/env python3
"""Compare named existence-and-use helpers with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-exist-use'
BOUNDARIES = {
    'negative/undefined-name.tex': 'Invalid csname token',
    'negative/noexpand-name.tex': 'Invalid csname token',
    'negative/outer-target.tex': 'Forbidden outer control sequence while scanning',
}
ZERO_PAGE_CASES = (
    'defined-expanded-name.tex', 'following-argument.tex', 'absent-and-relax.tex',
    'live-redefinition.tex', 'protected-target.tex',
)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='BAREN-EXIST:', zero_page_cases=ZERO_PAGE_CASES,
                    scope='Bounded named existence-and-use c/cT/cF/cTF helpers; live macro meanings, '
                    'following arguments, protected targets, protected Nn/cn token-list equality, missing and relax names, saved wrappers, '
                    'current helper definitions, and the pinned portable name-query expansion path.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
