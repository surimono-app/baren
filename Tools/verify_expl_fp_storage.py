#!/usr/bin/env python3
"""Compare floating-point variable storage with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-fp-storage'
BOUNDARIES = {
    'negative/duplicate.tex': 'Control sequence already defined',
    'negative/reserved-temp.tex': 'Control sequence already defined',
    'negative/invalid-target.tex': 'Control sequence already defined',
    'negative/undefined-name.tex': 'Invalid csname token',
    'negative/protected-undefined-target.tex': 'Undefined control sequence',
    'unsupported-expression.tex': 'fp_set:Nn',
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
                    trace_prefix='BAREN-FP:', scope='Original floating-point variable construction, token-preserving value copies, zeroing, existence tests, named variants, current and captured helpers, grouping, globaldefs and assignment callbacks. The unchanged former decimal boundary now reads stored zero. General arithmetic remains explicitly unsupported; finite literal assignment and decimal formatting have a separate verifier.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
