#!/usr/bin/env python3
"""Compare shared macro argument and constant-body replacements with original TeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/macro-forwarding'
BOUNDARIES = {
    '12-rejected-nonlong-paragraph.tex': 'Paragraph ended',
    '13-rejected-outer-even-if-unused.tex': 'Forbidden outer control sequence',
    '14-rejected-prefix-mismatch.tex': 'Macro prefix does not match',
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
                    boundary_reasons=BOUNDARIES, trace_prefix='FORWARD:',
                    scope='Ordinary macros returning one scanned argument or a constant body, '
                          'with unchanged prefix/delimiter scanning, optional defaults, long '
                          'and protected meanings, source token categories, saved aliases, '
                          'literal parameter decoding, assignment callbacks and redefinition. '
                          'Resource limits and actual array sharing are checked separately '
                          'in Swift; these fixtures establish semantic and physical output equality.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
