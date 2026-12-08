#!/usr/bin/env python3
"""Compare vertical non-glue unskip behavior with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/vertical-unskip'
BOUNDARIES = {name: 'Removing vertical glue with unskip is unsupported' for name in (
    '04-after-zero-glue.tex', '05-after-positive-glue.tex', '08-initial-glue.tex',
    '16-initial-zero-glue.tex', '17-retained-stretch-glue.tex',
    '27-outer-unvcopy-glue-boundary.tex', '29-rejected-page-owned-glue.tex',
    '30-rejected-discarded-page-glue.tex', '31-rejected-empty-paragraph-after-body.tex',
    '32-rejected-initial-empty-paragraph.tex', '33-rejected-zero-parskip-recorded-in-vertical-mode.tex',
)}
BOUNDARIES['28-output-wrapper-empty-vertical-list.tex'] = 'Layout or delayed I/O in standard output page actions is unsupported'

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
                    boundary_reasons=BOUNDARIES, trace_prefix='UNSKIP:',
                    scope='Unskip leaves a vertical list with a non-glue tail unchanged. '
                          'Empty lists, paragraph/rule/kern/penalty/mark/write tails, scope, '
                          'assignment callbacks, saved aliases, box modes and page transitions '
                          'are compared with original TeX. Removing observed outer vertical '
                          'glue, including zero or discarded top glue, remains unsupported.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
