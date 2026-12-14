#!/usr/bin/env python3
"""Compare reused balanced argument groups with frozen original TeX behavior."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/balanced-argument-groups'
BOUNDARIES = {
    'negative/later-outer.tex': 'Forbidden outer control sequence while scanning',
    'negative/saved-outer-alias.tex': 'Forbidden outer control sequence while scanning',
    'negative/long-to-nonlong.tex': 'Paragraph ended before a non-long macro argument was complete',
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
    with TemporaryDirectory(prefix='baren-balanced-argument-groups-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, work,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='R44GROUP:', zero_page_cases=expected['zeroPageCases'],
                    require_reference_format=True, latex_engine=args.latex_engine,
                    scope='Repeated and delimited macro arguments, nested groups, literal '
                          'parameter decoding, token categories, local/global definitions, '
                          'assignment hooks, and protected/expanded values. Physical box '
                          'and alignment output requires original DVI positions and structure. '
                          'Arguments that become outer after their initial scan, saved outer '
                          'aliases and long-to-nonlong paragraph boundaries remain rejected. '
                          'These fixtures do not certify PGFPlots completion or runtime speed.')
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
