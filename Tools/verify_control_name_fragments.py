#!/usr/bin/env python3
"""Compare literal name fragments and delimited arguments with frozen original TeX behavior."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/control-name-fragments'
BOUNDARIES = {
    'negative/outer.tex': 'Forbidden outer control sequence while scanning',
    'negative/paragraph.tex': 'Paragraph ended before a non-long macro argument was complete',
    'negative/relax.tex': 'Invalid csname token',
    'negative/unmatched.tex': 'Runaway delimited macro argument',
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    parser.add_argument('--latex-engine', choices=('latex', 'pdflatex'), default='pdflatex')
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The pinned original executable changed')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('The pinned font metric changed: ' + name)
    with TemporaryDirectory(prefix='baren-control-name-fragments-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, work,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='SYM=', zero_page_cases=expected['zeroPageCases'],
                    require_reference_format=True, latex_engine=args.latex_engine,
                    scope='Literal byte runs, nested and overlapping delimiters, active '
                          'characters, name probes and aliases. Invalid arguments must stop. '
                          'These cases do not establish wall-clock speed or PGFPlots support.')
        for row in report['cases']:
            name = row['case']
            pinned = expected['cases'][name]
            reference = work / Path(name).stem / 'physical/reference-pages.json'
            if sha(reference) != pinned['referenceSHA256']:
                raise ValueError('Reference page geometry changed: ' + name)
            pinned['referenceDocument'] = json.loads(reference.read_bytes())
            row['referenceSHA256'] = pinned['referenceSHA256']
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
    return 0 if report['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
