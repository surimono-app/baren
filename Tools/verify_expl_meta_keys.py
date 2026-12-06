#!/usr/bin/env python3
"""Compare cross-module meta keys with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-meta-keys'
BOUNDARIES = {
    '25-definition-positive-globaldefs.tex': 'Nonzero globaldefs is unsupported',
    '26-definition-negative-globaldefs.tex': 'Nonzero globaldefs is unsupported',
    '28-definition-assignment-hook.tex': 'Pending afterassignment is unsupported',
    '29-normal-assignment-hook.tex': 'Pending afterassignment is unsupported',
    '30-missing-property-value.tex': 'Missing key property value',
    '31-missing-second-argument.tex': 'Text before begin of document',
    '32-invalid-parameter-number.tex': 'Undefined parameter in macro definition',
    '38-normal-positive-globaldefs-writes.tex': 'Nonzero globaldefs is unsupported',
    '54-boolean-default-after-current-constructor.tex': 'Invalid value for key: alias',
    '55-default-clears-required-after-current-setter.tex': 'Invalid value for key: alias',
    '56-constructor-changes-globaldefs.tex': 'Nonzero globaldefs is unsupported',
    '58-constructor-hook-observes-module.tex': 'Pending afterassignment is unsupported for typed key requirement',
    '65-choice-rejected-double-markers.tex': 'Macro prefix does not match',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES,
                    boundary_reasons=BOUNDARIES, trace_prefix='META:',
                    scope='Cross-module meta:n/meta:nn token storage and internal key-parser re-entry; current code-definition/parser helpers, mutable code meanings, grouping, unknown-key order and relative paths, choice state, and recoverable unknown handlers. Ordinary parser declaration/application and post-constructor metadata under pending assignment hooks or nonzero globaldefs retain explicit boundaries. This does not establish complete chemformula rendering.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
