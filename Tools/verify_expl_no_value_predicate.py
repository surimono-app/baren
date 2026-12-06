#!/usr/bin/env python3
"""Compare the missing-argument predicate with frozen original pdfTeX observations."""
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
                    fixtures=ROOT / 'Tests/Fixtures/expl-no-value-predicate',
                    boundary_reasons={}, trace_prefix='BAREN-NOVALUE:',
                    scope='The expandable predicate compares the exact missing optional-argument token sequence without macro expansion. Missing, empty, present, grouped, prefixed and space-edged arguments, saved predicates, and public helper redefinitions are compared with the pinned original.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
