#!/usr/bin/env python3
"""Compare pdfTeX identity, font names, page fields and byte strings with the pinned format."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/pdftex-identifiers'
BOUNDARIES = {
    'negative/badcounter.tex': 'Bad match number',
    'negative/interval.tex': 'Unsupported pdfmatch expression',
    'negative/nontextfont.tex': 'Unavailable physical text font',
    'negative/persisthead.tex': 'persistent font assignment',
    'negative/undefhead.tex': r'Unsupported control sequence \unknownhead',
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
    if {key for key in expected['cases'] if key.startswith('negative/')} != set(BOUNDARIES):
        raise ValueError('Boundary coverage changed')
    if len({Path(name).stem for name in expected['cases']}) != len(expected['cases']):
        raise ValueError('Each case must have a distinct working directory')
    if args.keep and args.keep.exists() and any(args.keep.iterdir()):
        raise ValueError('--keep requires an empty or new directory')
    # This frozen profile uses the same canonical Linux mount and exact
    # format hash as the other original-TeX suites. Never set up a mount here.
    executable = shutil.which('pdftex')
    if not executable or not Path(executable).is_absolute() or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The pinned original executable changed')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('The pinned font metric changed: ' + name)
    if str(args.texmf_dist.resolve()) != expected['reference']['formatProfilePath']:
        raise ValueError('Run with the pinned original TeX profile at its recorded path')
    with TemporaryDirectory(prefix='baren-pdftex-identifiers-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='PT-',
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
