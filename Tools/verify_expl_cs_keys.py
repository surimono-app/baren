#!/usr/bin/env python3
"""Compare command-definition key properties with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-cs-keys'
BOUNDARIES = {
    '18-rejected-invalid-parameter-order.tex': 'Macro parameters must be numbered in order',
    '19-rejected-character-target-at-use.tex': 'Expected a control sequence',
    '20-rejected-undefined-body-parameter.tex': 'Undefined parameter in macro definition',
    '21-boundary-positive-globaldefs.tex': 'Nonzero globaldefs is unsupported',
    '22-boundary-negative-globaldefs.tex': 'Nonzero globaldefs is unsupported',
    '23-boundary-definition-afterassignment.tex': 'Pending afterassignment is unsupported',
    '24-boundary-application-afterassignment.tex': 'Pending afterassignment is unsupported',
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
                    boundary_reasons=BOUNDARIES, trace_prefix='CSKEY:',
                    scope='Eight local/global, protected/expandable and token/named target '
                          'command-definition key properties. Current declaration helpers, '
                          'setters, precompile actions, parameter text, saved aliases and '
                          'grouping retain ordinary TeX execution. Nonzero globaldefs and '
                          'pending assignment callbacks retain the key adapter boundaries; '
                          'these small inputs do not establish complete package support.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
