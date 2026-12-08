#!/usr/bin/env python3
"""Compare literal macro append execution with fixed original TeX observations."""
import argparse
import json
from pathlib import Path
from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/literal-macro-append'
BOUNDARIES = {'11-rejected-tail-parameter.tex': 'Undefined parameter in macro definition'}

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
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='APPEND:',
                    scope='Ordinary one-level expansion followed by a literal append definition: '
                          'current meanings, group restoration, protected/long attributes, '
                          'unexpanded stored and tail tokens, assignment boundaries and fallback '
                          'for changed primitives, prefixes, callbacks and globaldefs. '
                          'Physical DVI is compared independently from traces. '
                          'Resource accounting is tested separately; no total-memory claim is made.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
