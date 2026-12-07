#!/usr/bin/env python3
"""Compare previous-depth state around native clear-page and column operations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/clearpage-depth'
BOUNDARIES = {name: 'inside native column or double-page switching is unsupported' for name in (
    '12-current-clearpage-before-column-switch.tex',
    '13-current-newpage-before-column-switch.tex',
    '14-current-clearpage-before-double-page.tex',
)}

BOUNDARIES.update({name: "Custom TeX output routine at clearpage's empty-box output is unsupported" for name in (
    '16-custom-output-empty-clearpage.tex', '19-custom-output-column-clearpage.tex',
    '20-custom-output-double-clearpage.tex', '21-custom-output-two-sided-clearpage.tex',
)})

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
                    boundary_reasons=BOUNDARIES, trace_prefix='CLEARDEPTH:',
                    scope='The clearpage empty-vbox side effect resets previous depth to zero, '
                          'including during class loading and column switches without a physical page. '
                          'Format entry, internal lists, newpage, explicit assignments and begin-document '
                          'hooks retain their own state. Replaced nested clearpage/newpage helpers '
                          'remain explicit boundaries of the native column and double-page adapter.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
