#!/usr/bin/env python3
"""Compare custom-to-standard physical pages with pinned original DVI and Wasm."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/native-custom-standard-output'
BOUNDARIES = {
    'negative/recursive-output.tex': 'A standard output page must ship its packed page exactly once',
    'negative/changed-head.tex': 'Changed physical frame commands inside custom standard output are unsupported',
    'negative/local-margin.tex': 'Changed physical frame or page style inside custom standard output is unsupported',
    'negative/nested-box.tex': 'A standard physical page requires an ordinary custom output scope',
    'negative/invalid-depth.tex': 'Returned native column depth at or below -1000pt is unsupported',
    'negative/box-callback.tex': 'Box callbacks or nonstandard font protection during standard page output are unsupported',
    'negative/returned-material.tex': 'Returned material from a custom native output routine is unsupported',
    'negative/measured-once-style.tex': 'One-shot page style changes inside custom output are unsupported',
    'negative/legacy-mark-footer.tex': 'Legacy running marks inside custom standard output are unsupported',
    'negative/preexisting-drawing-command.tex': 'Nonstandard drawing commands in custom standard output are unsupported',
    'negative/preexisting-frame-register.tex': 'Nonstandard physical frame registers in custom standard output are unsupported',
    'negative/preexisting-zero-skip.tex': 'Nonstandard drawing commands in custom standard output are unsupported',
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
    with TemporaryDirectory(prefix='baren-native-custom-standard-output-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='OUTER:',
                        zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope='The current custom-output @outputbox becomes one standard physical page, '
                              'using the detached document frame, existing supported running material and '
                              'standard hooks. Each native action executes once and returns to its caller; '
                              'copies own independent writes and actual page counters. Local physical-frame '
                              'changes, nested output, invalid depth, callbacks and returned painting material '
                              'remain explicit boundaries. General longtable reentry is not certified.')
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
