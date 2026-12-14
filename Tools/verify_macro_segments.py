#!/usr/bin/env python3
"""Compare segmented macro replacements with frozen original TeX behavior."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/macro-segments'
BOUNDARIES = {
    'negative/later-outer.tex': 'Forbidden outer control sequence while scanning',
    'negative/unused-outer.tex': 'Forbidden outer control sequence while scanning',
    'negative/nonlong-paragraph.tex': 'Paragraph ended before a non-long macro argument was complete',
}


def reexport_expectations(expected, report, work):
    zero_pages = set(expected['zeroPageCases'])
    rejected = {name for name, row in expected['cases'].items() if row['exit'] != 0}
    physical = set(expected['cases']) - zero_pages - rejected
    observed = [row['case'] for row in report['cases'] if row['case'] not in zero_pages]
    if len(physical) != 2 or len(observed) != 2 or set(observed) != physical:
        raise ValueError('The two physical macro fixtures differ from their frozen classification')
    cases = {name: dict(row) for name, row in expected['cases'].items()}
    for name in sorted(physical):
        # check() writes this document from original TeX DVI and original
        # paper-size probes before invoking Baren. Never use physical/out or
        # any Native document as the reference for the exported DVI.
        path = work / Path(name).stem / 'physical/reference-pages.json'
        reference = json.loads(path.read_bytes())
        if (not isinstance(reference, dict) or not isinstance(reference.get('pages'), list)
                or not reference['pages']):
            raise ValueError('Missing nonempty original DVI document for ' + name)
        if 'referenceDocument' in cases[name] and cases[name]['referenceDocument'] != reference:
            raise ValueError('Original DVI differs from the frozen document for ' + name)
        cases[name]['referenceDocument'] = reference
    return {**expected, 'cases': cases}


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
    with TemporaryDirectory(prefix='baren-macro-segments-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None, work,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='SEGMENT:', zero_page_cases=expected['zeroPageCases'],
                    require_reference_format=True, latex_engine=args.latex_engine,
                    scope='Multiple and repeated macro arguments and decoded parameter pairs use '
                          'existing slices when the result is large enough and has bounded metadata. '
                          'Frozen observations cover token categories, current and saved meanings, '
                          'nested/delimited/empty arguments, side effects, protected values, and '
                          'physical boxes and alignments. Original DVI positions and structure, '
                          'complete Native/Wasm document and auxiliary values, and explicit '
                          'outer/paragraph diagnostics remain required. This does not certify '
                          'PGFPlots completion, eight-million-step success, or runtime speed.')
        if args.latex_engine == 'latex':
            verify_reexport(report, args.cli.resolve(), args.texmf_dist.resolve(), work,
                            reexport_expectations(expected, report, work))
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
