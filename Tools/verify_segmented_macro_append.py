#!/usr/bin/env python3
"""Check the original traces and DVI for segmented macro appends."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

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
                    fixtures=ROOT / 'Tests/Fixtures/segmented-macro-append',
                    boundary_reasons={}, trace_prefix='SHARE:',
                    scope='Unexpanded appends across groups, aliases, active frames, '
                          'different parameter characters, empty tails and redefinitions. '
                          'Check allocation and cancellation separately in the engine tests.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
