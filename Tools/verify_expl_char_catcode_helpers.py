#!/usr/bin/env python3
"""Compare expl3 category helpers and saved primitive aliases with original TeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-char-catcode-helpers'
BOUNDARIES = {
    '08-invalid-superscript-word.tex': 'Expected a single-character constant',
    '09-invalid-other-word.tex': 'Expected a single-character constant',
    '10-invalid-space-word.tex': 'Expected a single-character constant',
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
                    boundary_reasons=BOUNDARIES, trace_prefix='CATHELP:',
                    scope='The original protected-long superscript, other-character, and '
                          'space category wrappers; saved globaldefs and afterassignment '
                          'primitive aliases; current general setter lookup; saved wrapper '
                          'meanings; grouping, globaldefs and assignment callbacks; protected '
                          'expansion and long arguments; and unexpanded control-symbol names. '
                          'These observations do not establish complete package support.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
