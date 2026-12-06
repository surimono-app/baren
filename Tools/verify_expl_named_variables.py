#!/usr/bin/env python3
"""Compare named expl3 variable constructors with frozen pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-named-variables'
BOUNDARIES = {
    'negative/duplicate-token-list.tex': 'Control sequence already defined',
    'negative/occupied-register.tex': 'Control sequence already defined',
    'negative/undefined-name.tex': 'Invalid csname token',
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
                    trace_prefix='BAREN-NAMED:',
                    scope='Named c constructors for token lists, strings, comma lists, sequences, properties, booleans, integers, dimensions, skips, and boxes. Uses existing N constructors and preserves the original comma-list alias.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
