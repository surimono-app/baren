#!/usr/bin/env python3
"""Compare category-code queries and tokenization with frozen original TeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-char-catcode-values'
BOUNDARIES = {'10-rejected-negative-code.tex': 'Invalid character code'}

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
                    boundary_reasons=BOUNDARIES, trace_prefix='CATVALUE:',
                    scope='Expandable category-code queries using the current integer evaluator '
                          'and category primitive alias, the saved the primitive, saved public '
                          'aliases, package-style save/restore, and pending assignment callbacks. '
                          'Additional physical inputs verify space, superscript and control-name '
                          'tokenization without changing already scanned tokens. '
                          'This does not establish complete chemformula support.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
