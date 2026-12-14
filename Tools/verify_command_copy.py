#!/usr/bin/env python3
"""Compare command copies and argument boundaries with pinned original DVI and Wasm."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/command-copy'
BOUNDARIES = {
    'negative/absent.tex': r'Command \betaT undefined',
    'negative/relaxrenew.tex': r'Command \betaT undefined',
    'negative/dup.tex': r'Command \alphaS already defined',
    'negative/badname.tex': 'Expected a control sequence or active character',
    'negative/literal.tex': 'Expected a horizontal box, box or copy in box assignment',
    'negative/nobrace.tex': r'Undefined control sequence \betaT',
    'negative/letopt.tex': r'Undefined control sequence \\foo',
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
    with TemporaryDirectory(prefix='baren-command-copy-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='BAREN-COPY:',
                        zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope=expected['scope'])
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
