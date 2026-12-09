#!/usr/bin/env python3
"""Compare preloaded OT1 typewriter declarations and selection with original LaTeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

BOUNDARIES = {
    'negative/unknown-family.tex': 'Unknown font family: OT1+barenunknown',
    'unsupported/sc.tex': 'Missing stock TFM: cmtcsc10',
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
                    args.keep.resolve() if args.keep else None,
                    fixtures=ROOT / 'Tests/Fixtures/preloaded-typewriter',
                    boundary_reasons=BOUNDARIES, trace_prefix='BAREN-TT:',
                    scope='Preloaded OT1/cmtt family and all original shape declarations, '
                    'normal physical size selection, physical-font hyphen-character inspection and sharing, bold substitutions, '
                    'global redeclarations, unspecified setup preservation, document-entry font defaults and hook counts, '
                    'running-head state propagation, '
                    'discretionary-hyphen rendering, local selection and retention of loaded font instances. '
                    'Original italic typewriter metrics and outlines are accepted; '
                    'the original-valid small-cap face remains explicitly unsupported at selection.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
