#!/usr/bin/env python3
"""Compare optional braced arguments supplied by xparse with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/xparse-groups'
BOUNDARIES = {
    'defaults.tex': 'Circular document command argument defaults',
    'expandable.tex': 'Optional groups are not allowed in an expandable document command',
    'legacy-only.tex': 'Unsupported document command argument specification: G',
    'missing-package.tex': 'Unsupported document command argument specification: g',
    'short.tex': 'Paragraph ended before a non-long macro argument was complete',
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
                    trace_prefix='BAREN-OPT:', boundary_probe_cases=BOUNDARIES,
                    scope='The pinned xparse package extends non-expandable document commands with g, G and their long forms. The cases check adjacent defaults, unexpanded lookahead, spaces and grouped values. Other legacy argument types and user-defined grabbers remain outside this scope.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
