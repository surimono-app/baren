#!/usr/bin/env python3
"""Compare empty custom-output callbacks with fixed original TeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/empty-clearpage-output'
BOUNDARIES = {
    '12-replaced-write.tex': 'A redefined write inside custom clearpage is unsupported',
    '13-column-heading-condition.tex': 'A pending double-column heading in custom clearpage is unsupported',
    '14-everyvbox-material.tex': 'Material from everyvbox in custom clearpage is unsupported',
    '15-returned-page-material.tex': 'Page material returned by custom clearpage is unsupported',
    '16-outer-aftergroup.tex': 'Aftergroup at the output-routine boundary is unsupported',
    '17-dead-cycle-limit.tex': '2 consecutive dead cycles',
    '18-unconsumed-box.tex': 'Output routine did not use all of box 255',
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
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES,
                    boundary_reasons=BOUNDARIES, trace_prefix='EMPTY:',
                    scope='Empty clearpage custom callbacks, saved kernel output delegation, '
                          'group and page state, current helper lookup, deferred writes, color whatsits, '
                          'output-register shadowing, and the unchanged lineno load-only case. '
                          'Arbitrary custom page construction and line-numbered paragraphs '
                          'remain outside this bounded interface.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
