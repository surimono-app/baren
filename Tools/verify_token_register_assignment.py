#!/usr/bin/env python3
"""Compare leading token-register assignment with frozen original TeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/token-register-assignment'
BOUNDARIES = {
    'negative/invalid-prefix.tex': 'Expected a macro definition after prefix',
    'negative/nonlong-paragraph.tex': 'Paragraph ended before a non-long macro argument was complete',
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    physical_cases = {'04-output-and-box-scope.tex', '05-display-opening-wrapper.tex'}
    zero_page_cases = [name for name, value in expected['cases'].items()
                       if value['exit'] == 0 and name not in physical_cases]
    result = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='R39SET:', zero_page_cases=zero_page_cases,
                    require_reference_format=True, latex_engine='pdflatex',
                    scope='Literal argument storage and continuation, empty values, delimiters, '
                          'local/global assignment scope, live target rebinding, expansion-only '
                          'calls, pending assignment callbacks, and text/box boundaries. Original '
                          'DVI positions are required for both one-page cases, including a redefined '
                          'display-opening delimiter; three cases require '
                          'explicit empty output and two retain their original rejection. These '
                          'fixtures do not certify PGFPlots completion or runtime speed.')
    enforce_boundary_diagnostic_parity(result)
    print(json.dumps(result, indent=2))
    return 0 if result['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
