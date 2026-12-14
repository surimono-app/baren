#!/usr/bin/env python3
"""Compare packed horizontal box movement with pinned traces, DVI and Wasm."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/packed-horizontal-shift'

BOUNDARIES = {
    'negative/outer-move.tex': 'Horizontal box movement outside a packed vertical list is unsupported',
    'negative/outer-unbox.tex': 'A horizontally shifted box on the outer vertical list is unsupported',
    'negative/horizontal-move.tex': 'Horizontal box movement outside a packed vertical list is unsupported',
    'negative/nonbox.tex': 'Expected a stored box, copy, or vbox',
}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    parser.add_argument('--latex-engine', choices=('latex', 'pdflatex'), default='latex')
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The pinned original executable changed')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('The pinned font metric changed: ' + name)
    with TemporaryDirectory(prefix='baren-packed-horizontal-shift-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='MOVE:',
                        zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope='Signed horizontal movement of real boxes inside packed vbox/vtop lists. '
                              'The node keeps its own width, height, depth, children, stored writes and marks. '
                              'Vpack includes width plus displacement; lastbox clears displacement, while '
                              'vsplit and internal vertical unboxing preserve it. '
                              'This finite family does not certify outer horizontal movement, native output '
                              'reentry, arbitrary multicol inputs or whole manuscripts.')
        if args.latex_engine == 'latex':
            verify_reexport(report, args.cli.resolve(), args.texmf_dist.resolve(), work, expected)
        else:
            report['nativeDVIReexport'] = {'status': 'not-applicable',
                'reason': 'This comparison reexports classic DVI only for the latex profile'}
    report['candidateLatexEngine'] = args.latex_engine
    report['originalEngineOutput'] = 'dvi'
    report['directPDFPhysicalAcceptanceGranted'] = False
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
