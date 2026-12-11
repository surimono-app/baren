#!/usr/bin/env python3
"""Compare returned native output material with pinned original DVI and Wasm."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/native-returned-output'
BOUNDARIES = {
    'negative/explicit-standard-continuation.tex': r'Unsupported material in a packed vbox: \@opcol',
    'negative/outer-lastpenalty.tex': 'Last penalty in the outer vertical page builder is unsupported',
    'negative/running-width-rule.tex': 'A running-width rule returned by a custom native output routine is unsupported',
    'negative/nonpositive-goal.tex': 'Returned native output material requires a positive page goal',
    'negative/returned-deadcycles.tex': '2 consecutive dead cycles',
    'negative/pending-source-shipout.tex': 'Direct shipout requires a single-column explicit output routine',
    'negative/pending-source-unvbox.tex': 'Outer vertical unboxing with pending native source contributions is unsupported',
    'negative/pending-source-rule.tex': 'An outer rule with pending native source contributions is unsupported',
    'negative/pending-source-page-total.tex': 'Page-total observation after deferred native source spacing is unsupported',
    'negative/pending-source-center.tex': 'This vertical operation with pending native source contributions is unsupported',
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
    with TemporaryDirectory(prefix='baren-native-returned-output-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='RETURN:',
                        zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope='A completed custom output group returns actual boxes, glue, kerns, penalties and '
                              'nonpainting nodes before the suspended input resumes. Each copied box owns its '
                              'deferred writes. Forced returned penalties reenter output through an iterative '
                              'page-builder continuation. Composed suffix lines and boxes retain their pending '
                              'operations behind the returned prefix. Source glue and its following nonpainting '
                              'contributions wait for a real box, paragraph or penalty trigger. Unrepresented suffix '
                              'material, pending-source unboxing/rules/shipout/page-total reads, running-width '
                              'rules and nonpositive page goals remain explicit boundaries.')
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
