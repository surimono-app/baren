#!/usr/bin/env python3
"""Compare shifted native paragraph handoff with pinned original DVI and Wasm."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/native-shifted-paragraphs'
BOUNDARIES = {
    'negative/outer-move.tex': 'Horizontal box movement outside a packed vertical list is unsupported',
    'negative/outer-unbox.tex': 'A horizontally shifted box on the outer vertical list is unsupported',
    'negative/persistent-geometry.tex': 'Persistent layout changes in a custom native output routine are unsupported',
    'negative/running-width-rule.tex': 'A running-width rule returned by a custom native output routine is unsupported',
    'negative/constructor-nested-shipout.tex': 'Nested direct shipout while constructing its operand is unsupported',
    'negative/constructor-global-everyhbox.tex': 'Direct shipout with nonempty box callbacks is unsupported',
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
    with TemporaryDirectory(prefix='baren-native-shifted-paragraphs-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='SHIFT:',
                        zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope='Signed paragraph-line shifts from parshape and hanging indentation '
                              'survive native column packing, custom output, reboxing, splitting, '
                              'copying and returned contribution suffixes. Lastbox resets only the '
                              'extracted line shift. Deferred writes, saved positions, marks, color, '
                              'rules and output reentry keep their original order and ownership. '
                              'Direct hbox and vbox operands use real packing, including fractional '
                              'target width, deferred writes and aftergroup ordering. '
                              'Outer box movement, running-width returned rules, display alignment '
                              'shifts, nested direct shipout, nonempty box callbacks, other direct '
                              'box constructors and arbitrary output routines are not certified by this family.')
        if args.latex_engine == 'latex':
            verify_reexport(report, args.cli.resolve(), args.texmf_dist.resolve(), work, expected)
        else:
            report['nativeDVIReexport'] = {'status': 'not-applicable',
                'reason': 'Classic DVI export is available only for the latex profile'}
    report['candidateLatexEngine'] = args.latex_engine
    report['originalEngineOutput'] = 'dvi'
    report['directPDFPhysicalAcceptanceGranted'] = False
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
