#!/usr/bin/env python3
"""Compare template code and instance semantics with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/template-code-instances'
BOUNDARIES = {
    '05-deferred-invalid-real.tex': 'Floating-point expressions beyond a finite scalar literal are unsupported',
    'negative-malformed-binding.tex': 'Incorrect variable description',
    'negative-missing-binding.tex': 'has no implementation',
    'negative-missing-required-key-value.tex': 'Invalid value for key',
    'negative-type-mismatch.tex': 'do not agree',
    'negative-unknown-code.tex': 'has no implementation',
    'negative-unknown-instance.tex': 'is unknown',
    'unsupported-code-positive-globaldefs.tex': 'Nonzero globaldefs is unsupported',
    'unsupported-general-regex.tex': 'outside template assignment-token detection',
    'unsupported-regex-assignment-hook.tex': 'pending assignment hook',
    'unsupported-key-property-assignment-hook.tex': 'Pending afterassignment is unsupported',
    'unsupported-known-key-default-value.tex': 'Default-valued keys are unsupported by returned-key collection',
    'unsupported-inherited-key-default.tex': 'Inherited key defaults are unsupported',
    'unsupported-code-key-declaration-hook.tex': 'Pending afterassignment is unsupported for modeled key lists',
    'unsupported-key-list-assignment-hook.tex': 'Pending afterassignment is unsupported for modeled key lists',
    'unsupported-key-declaration-globaldefs.tex': 'Nonzero globaldefs is unsupported',
    'unsupported-ordinary-keys-globaldefs.tex': 'Nonzero globaldefs is unsupported',
    'unsupported-normal-keys-inside-returned-keys.tex': 'Ordinary key-list application nested within returned-key collection is unsupported',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='NEXT-TEMPLATE:',
                    scope='Template code declarations, delayed assignments in interface order, all original key types with finite-scalar FP boundaries, current public helpers, automatic AssignTemplateKeys insertion, nested instances, copies and edits, grouping/globaldefs and recoverable declaration effects. SetTemplateKeys and returned-key collection retain the original parser, unused-key tokens, relative paths, and context restoration. Generated boolean defaults retain their ordinary metadata and current equality setter. General implicit defaults, inherited defaults, normal key-list calls nested in returned-key collection, general regex patterns, and the recorded pending-assignment adapters remain explicit boundaries. Meta keys inherit returned-key collection, and choice context persists until the end of each key list. Complete xfrac rendering and general floating-point expression evaluation are not claimed.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
