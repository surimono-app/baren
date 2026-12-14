#!/usr/bin/env python3
"""Compare minipage footnotes with pinned original DVI and Wasm."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from deferred_destinations import exported_destinations
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/minipage-footnotes'
BOUNDARIES = {
    'negative/badmark.tex': 'Alphabetic page counter outside 1...26',
    'negative/dup.tex': r'Control sequence already defined: \@mpfootnotetext',
    'negative/tabtest.tex': r'Unsupported control sequence \halign',
    'negative/undefined.tex': r'Unsupported control sequence \notaprovidedcommand',
}


def footnote_destinations(expected):
    # Each of these seven labels is immediately after the final m in
    # Bottom. Derive both coordinates from the original TeX glyphs only.
    result = {}
    for suffix in ('explicit', 'local', 'nested', 'normal', 'numeric', 'optional', 'pageref'):
        name = 'ref-' + suffix + '.tex'
        pages = expected['cases'][name]['referenceDocument']['pages']
        if len(pages) != 1 or (FIXTURES / name).read_text(encoding='utf-8').count(r'Bottom\label{key}') != 1:
            raise ValueError('The footnote label probe changed: ' + name)
        runs = pages[0]['runs']
        text = ''.join(chr(run['texSlot']) for run in runs)
        if text.count('Bottom') != 1:
            raise ValueError('Ambiguous original label position: ' + name)
        last = runs[text.index('Bottom') + len('Bottom') - 1]
        marker = [1, 'key', last['xSP'] + last['advanceSP'], last['ySP']]
        result[name] = exported_destinations([marker], pages)
    return result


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
    with TemporaryDirectory(prefix='baren-minipage-footnotes-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='MP:',
                        zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope=expected['scope'])
        if args.latex_engine == 'latex':
            verify_reexport(report, args.cli.resolve(), args.texmf_dist.resolve(), work, expected,
                            destinations_by_case=footnote_destinations(expected))
        else:
            report['nativeDVIReexport'] = {'status': 'not-applicable',
                'reason': 'This comparison reexports classic DVI only for the latex profile'}
    report['candidateLatexEngine'] = args.latex_engine
    report['originalEngineOutput'] = 'dvi'
    report['directPDFPhysicalAcceptanceGranted'] = False
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
