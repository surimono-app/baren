#!/usr/bin/env python3
"""Compare expl3 f argument variants with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-f-variants'
BOUNDARIES = {
    '11-protected-variant-in-edef.tex': 'Undefined control sequence',
    '22-nine-arguments-convert-ninth.tex': 'An argument adapter may convert at most eight arguments',
    '23-declaration-positive-globaldefs.tex': 'Nonzero globaldefs is unsupported during expl3 f variant generation',
    '25-declaration-assignment-hook.tex': 'Pending afterassignment is unsupported during expl3 f variant generation',
    '29-invalid-N-to-f.tex': 'Unsupported expl3 variant',
    '30-undefined-head.tex': 'Undefined control sequence',
    '37-negative-generation-observation-only.tex': 'Nonzero globaldefs is unsupported during expl3 f variant generation',
    '49-variant-signature-too-long.tex': 'Variant signature is longer than its base',
    'sol-05-generation-capture-out-of-range.tex': 'Undefined parameter in macro definition',
    'sol-06-generation-capture-trailing-marker.tex': 'Undefined parameter in macro definition',
    'sol-09-generation-marker-zero.tex': 'Undefined parameter in macro definition',
    'astra-01-current-protection-string.tex': 'Unbalanced group in expl3 argument protection',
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
                    boundary_reasons=BOUNDARIES, trace_prefix='FVAR:',
                    scope='Front expansion of f arguments, original predefined adapters, one-step capture of current protection helpers when generating fresh adapters, current bases and continuations, saved aliases, mixed c/e/o/x/V/f arguments, and preservation of the remaining tokens. Generation under pending assignment callbacks or nonzero globaldefs, and conversion of the ninth argument, remain explicit implementation boundaries.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
