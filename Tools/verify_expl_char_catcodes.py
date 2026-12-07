#!/usr/bin/env python3
"""Compare expl3 character categories with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-char-catcodes'
BOUNDARIES = {
    '05-undefined-control-word.tex': 'Expected a single-character constant',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES,
                    boundary_reasons=BOUNDARIES, trace_prefix='CAT:',
                    scope='The protected long letter-category wrapper, the current general '
                          'category setter, local and global assignment scope, assignment '
                          'callbacks, saved aliases, and undefined single-character versus '
                          'multi-character control-sequence names. These observations do not '
                          'establish complete package or manuscript support.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
