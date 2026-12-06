#!/usr/bin/env python3
"""Compare clist mutation and simple-item removal with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-clist-mutations'
BOUNDARIES = {'negative/invalid-target.tex': 'Expected a control sequence or active character', 'negative/undefined-name.tex': 'Invalid csname token', 'negative/remove-parameter.tex': 'parameter', 'unsupported/remove-comma-item.tex': 'Complex comma-list removal is unsupported', 'unsupported/remove-empty-item.tex': 'Complex comma-list removal is unsupported', 'unsupported/remove-space-item.tex': 'Complex comma-list removal is unsupported'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='BAREN-CLIST-MUT:', scope='Original clist normalization, setting, concatenation, left/right insertion, empty predicates, simple-item removal, scope, actual assignment hooks, token identity, and current function lookup. Removal of a comma-containing, empty, fully grouped, or space-edged item remains explicitly unsupported.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
