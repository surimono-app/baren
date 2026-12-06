#!/usr/bin/env python3
"""Compare unbraced expansion and global token-list assignment with pdfTeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-expanded-setters'
BOUNDARIES = {
    'negative/global-single-parameter.tex': 'Undefined parameter in macro definition',
    'negative/global-undefined.tex': 'Undefined control sequence',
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
                    trace_prefix='BAREN-EXP-SET:',
                    scope='Original exp_last_unbraced:No and generated tl_gset:Nx, including one-step expansion, protected and parameter tokens, actual x-expansion assignment order, current base lookup, saved primitive aliases, and globaldefs scope.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
