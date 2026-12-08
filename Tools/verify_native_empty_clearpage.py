#!/usr/bin/env python3
"""Compare live empty native-clearpage helpers with fixed pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/native-empty-clearpage'
BOUNDARIES = {
    'negative/body-with-vbox-hook.tex': 'Box callbacks or nonstandard font protection during standard page output are unsupported',
    'negative/two-column-vbox-hook.tex': 'Box callbacks in a nonempty or two-column native clearpage are unsupported',
    'negative/two-sided-vbox-hook.tex': 'Box callbacks in a two-sided native cleardoublepage are unsupported',
    'negative/vbox-material.tex': 'Material from everyvbox in custom clearpage is unsupported',
}
ZERO_PAGE_CASES = ('11-vbox-first-helper-empty.tex', '12-local-vbox-hooks-empty.tex')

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
                    boundary_reasons=BOUNDARIES, trace_prefix='EMPTY:', zero_page_cases=ZERO_PAGE_CASES,
                    scope='A changed makefcolumn or tryfcolumn on an actually empty, '
                          'single-column native clear-page tail, including everyvbox callbacks '
                          'which run before the first helper is changed. The original kernel output '
                          'receives real box255 material; wrappers observe real box types, '
                          'grouping, assignment callbacks and deferred writes. Nonempty '
                          'float queues, pending column material, ordinary makecol body '
                          'transforms and landscape output remain unsupported.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
