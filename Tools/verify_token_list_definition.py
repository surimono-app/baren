#!/usr/bin/env python3
"""Compare token-register-to-definition execution with frozen original PGF inputs."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/token-list-definition'
BOUNDARIES = {
    'negative/invalid-target.tex': 'Expected a control sequence or active character',
    'negative/nonlong-paragraph.tex': 'Paragraph ended before a non-long macro argument was complete',
    'negative/outer-argument.tex': 'Forbidden outer control sequence while scanning',
    'negative/unknown-key.tex': "Package pgfkeys error: I do not know the key '/r38/undefined'",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    empty_cases = [name for name, row in expected['cases'].items() if row['exit'] == 0]
    result = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='R38KEY:', zero_page_cases=empty_cases,
                    require_reference_format=True,
                    scope='PGF key token retention, live helper and register meanings, local/global '
                          'assignment scope, pending assignment hooks, single-step expansion, literal '
                          'parameter quoting, and explicit malformed/unknown-key diagnostics. These '
                          'trace-only fixtures produce no physical pages and do not certify PGFPlots '
                          'manuscript completion or performance.')
    enforce_boundary_diagnostic_parity(result)
    print(json.dumps(result, indent=2))
    return 0 if result['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
