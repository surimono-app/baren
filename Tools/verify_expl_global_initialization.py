#!/usr/bin/env python3
"""Compare global integer and named token-list initialization with pdfTeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-global-initialization'
BOUNDARIES = {
    'negative/invalid-integer-target.tex': 'Invalid assignment after global prefix',
    'negative/undefined-name.tex': 'Invalid csname token',
    'negative/integer-overflow.tex': 'Integer arithmetic overflow',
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
                    trace_prefix='BAREN-INIT:',
                    scope='Original int_gzero:N and int_gincr:N, named tl_gclear_new:c and tl_gset:cn, actual assignment hooks, current base lookup, and saved primitive behavior for integer operations and clearing existing variables. The existing engine integer range check explicitly rejects an original-valid overflowing advance.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
