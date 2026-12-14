#!/usr/bin/env python3
"""Compare inner paragraph-line unpacking with pinned original DVI and Wasm."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/paragraph-line-unboxing'
BOUNDARIES = {
    name: 'Missing unpacked horizontal box material' for name in (
        'negative/explicit-discretionary.tex',
        'negative/automatic-hyphen.tex',
        'negative/kern-before-glue.tex',
        'negative/vertical-adjustment.tex',
        'negative/inline-math.tex',
        'negative/unretained-terminal-glue.tex',
    )
}
BOUNDARIES['negative/font-boundary-kern.tex'] = 'Removing a font boundary kern from a horizontal list is unsupported'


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
    with TemporaryDirectory(prefix='baren-paragraph-line-unboxing-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='UNBOX:',
                        zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope='Finite Latin paragraph lines captured inside vboxes retain their '
                              'unadjusted glue, penalties, explicit tail kerns, nested boxes, '
                              'ligature boundaries, writes, color and running rules. Unhbox '
                              'consumes a register and unhcopy preserves it; repacking uses '
                              'the retained list rather than the old painted coordinates. '
                              'Discretionary alternatives, mixed leading kern/glue, inline '
                              'math, Japanese boundaries, migrated vertical material and '
                              'raw lists of outer native paragraph lines remain outside this family.')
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
