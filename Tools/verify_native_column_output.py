#!/usr/bin/env python3
"""Compare returned native column boxes with frozen pdfTeX traces and DVI."""
import argparse
import json
from pathlib import Path
import shutil

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/native-column-handoff'
BOUNDARIES = {
    '11-float-boundary.tex': 'Floating material requires a separate ownership handoff',
    '12-footnote-boundary.tex': 'Floating material requires a separate ownership handoff',
    '18-ignore-depth-boundary.tex': 'Returned native column depth at or below -1000pt is unsupported',
}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The pinned original pdfTeX executable changed')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('The pinned original font metric changed: ' + name)
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='COL:',
                    require_reference_format=True,
                    scope='Seventeen finite native-column inputs: actual box255 ownership, live '
                          'helper execution, copied/discarded writes, natural glue, page carry, '
                          'returned height/depth, local/global maximum-depth restoration, physical folio and output-group lifetime. '
                          'The [t] float in case 11, the footnote in case 12 and the depth at or below '
                          '-1000pt in case 18 remain explicit boundaries. NativeColumnOutputTests '
                          'covers admitted [h] floats separately. All frozen inputs are unchanged.')
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
