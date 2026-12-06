#!/usr/bin/env python3
"""Compare expl3 argument discard and ordering helpers with frozen pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-argument-use'
BOUNDARIES = {
    'negative/outer.tex': 'Forbidden outer control sequence',
    'negative/invalid-prefix.tex': 'Invalid assignment after global prefix',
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
                    trace_prefix='BAREN-USE:',
                    scope='Ordinary long use_none helpers through nine arguments, use:nn, and use_ii_i:nn. Preserves unexpanded argument tokens, paragraphs, assignment prefixes, and pending assignment hooks.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
