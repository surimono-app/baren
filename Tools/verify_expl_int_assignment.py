#!/usr/bin/env python3
"""Compare integer value-copy assignments with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-int-assignment'
BOUNDARIES = {'negative/undefined-name.tex': 'Invalid csname token', 'negative/undefined-source.tex': 'Undefined control sequence', 'negative/undefined-target.tex': 'Unsupported control sequence'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='BAREN-INT-EQ:', scope='Original local and global integer value-copy assignments, named variants, source number scanning, protected expansion, scope, globaldefs, current base lookup, saved global prefix, and assignment-hook order.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
