#!/usr/bin/env python3
"""Compare outer paragraph adjustment penalties and glue with pinned original DVI data."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/outer-paragraph-adjustments'
BOUNDARIES = {
    **{f'negative/nonpenalty-{kind}.tex':
       'Outer paragraph vertical adjustments support only penalties and plain glue'
       for kind in ('kern', 'mark', 'write', 'box')},
    'negative/restricted-hbox.tex': 'Vertical adjustments outside a packed paragraph are unsupported',
    'negative/vertical-mode.tex': 'Vertical adjustments outside a packed paragraph are unsupported',
    'negative/footnote.tex': 'Outer paragraph vertical adjustments with floating material or insertions are unsupported',
    'negative/two-columns.tex': 'Outer paragraph vertical adjustments require a single unframed column without insertions',
    'negative/standard-specialoutput.tex': 'LaTeX special output penalties in an outer paragraph vertical adjustment are unsupported',
    'negative/standard-after-custom.tex': 'LaTeX special output penalties in an outer paragraph vertical adjustment are unsupported',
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
    with TemporaryDirectory(prefix='baren-outer-paragraph-adjustments-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                        trace_prefix='BAREN-OUTER-ADJ:', zero_page_cases=expected['zeroPageCases'],
                        require_reference_format=True, latex_engine=args.latex_engine,
                        scope='Penalty and glue adjustment lists migrate after their actual containing lines in '
                              'an outer single unframed column. Marks migrate in encounter order with the '
                              'adjustments; deferred writes stay inside the original line and execute once '
                              'per actual shipout. Empty lists and multiple penalties are retained without '
                              'manufacturing blank pages. Leaders, boxes, marks, kerns and writes inside '
                              'an adjustment list remain unsupported, as do restricted horizontal mode, '
                              'vertical mode, columns and insertion ownership. '
                              'Penalties below -10000 that trigger the standard LaTeX special output protocol '
                              'are diagnosed; an ordinary -10000 forced break and raw custom output remain supported.')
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
