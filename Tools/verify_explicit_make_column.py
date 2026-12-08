#!/usr/bin/env python3
"""Compare explicit kernel column boxes with fixed pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/explicit-make-column'
BOUNDARIES = {
    'negative/top-float.tex': 'Nonempty top floats in an explicit make-column call are unsupported',
    'negative/bottom-float.tex': 'Nonempty bottom floats in an explicit make-column call are unsupported',
    'negative/footnotes.tex': 'Footnotes in an explicit make-column call are unsupported',
    'negative/enlarged-page.tex': 'An enlarged-page insertion in an explicit make-column call is unsupported',
    'negative/enlarged-afterassignment.tex': 'An enlarged-page insertion in an explicit make-column call is unsupported',
    'negative/enlarged-live-combine.tex': 'An enlarged-page insertion in an explicit make-column call is unsupported',
    'negative/native-combine-wrapper.tex': 'A redefined @combinefloats in native column output is unsupported',
    'negative/explicit-primitive-shipout.tex': r'Unsupported material in a packed vbox: \shipout',
    'negative/direct-primitive-shipout.tex': r'Unsupported material in a packed vbox: \shipout',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES,
                    boundary_reasons=BOUNDARIES, trace_prefix='COL:',
                    scope='The saved kernel make-column meaning operates on explicitly supplied '
                          'box255 material, preserving vertical children, split/lastbox, live hooks, '
                          'assignment callbacks, delayed-write ownership, dimensions and scope. '
                          'Nonempty float queues, footnotes and enlarged-page insertions are '
                          'explicit boundaries. Native paragraph columns are not handed to a '
                          'changed helper by this adapter; landscape is not accepted here.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
