#!/usr/bin/env python3
"""Compare token-list key properties with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-token-list-keys'
BOUNDARIES = {
    'negative/undefined-name.tex': 'Invalid csname token',
    'negative/invalid-target-application.tex': 'Expected a control sequence or active character',
    'negative/after-define.tex': 'Pending afterassignment is unsupported for token-list key declaration',
    'negative/after-set.tex': 'Pending afterassignment is unsupported for token-list key application',
    'negative/constructor-pending-hook.tex': 'Pending afterassignment is unsupported for token-list key registration',
    'negative/setter-pending-hook.tex': 'Pending afterassignment is unsupported for token-list key context restoration',
    'negative/globaldefs.tex': 'Nonzero globaldefs is unsupported',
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
                    trace_prefix='BAREN-KEY-TL:',
                    scope='Literal and expanded (e and x) local and global token-list key properties with N and c targets, current constructors and setters, group restoration, and initial/default values. Pending afterassignment and nonzero globaldefs are original-valid inputs that remain explicitly unsupported by the modeled key parser.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
