#!/usr/bin/env python3
"""Compare ordinary token-register append with frozen original TeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/token-register-append'
BOUNDARIES = {
    'negative/invalid-prefix.tex': 'Expected a macro definition after prefix',
    'negative/outer-in-stored-prefix.tex': 'Forbidden outer control sequence while scanning',
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    zero_page_cases = [name for name, value in expected['cases'].items()
                       if value['exit'] == 0 and name != '08-output-and-box-scope.tex']
    result = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='R39TOK:', zero_page_cases=zero_page_cases,
                    require_reference_format=True, latex_engine='pdflatex',
                    scope='Literal token-register prefix and tail preservation, live register aliases, '
                          'local/global assignment scope, pending assignment callbacks, primitive '
                          'redefinition, expansion-only execution, paragraph/hash tokens, and '
                          'assignment boundaries inside text and saved boxes. Original DVI positions '
                          'are required for the one-page case; seven cases require explicit empty '
                          'output and two retain their original rejection. These fixtures do not '
                          'certify PGFPlots manuscript completion or runtime speed.')
    enforce_boundary_diagnostic_parity(result)
    print(json.dumps(result, indent=2))
    return 0 if result['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
