#!/usr/bin/env python3
"""Compare live running-page fields with pinned original DVI and Wasm."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport

FIXTURES = ROOT / 'Tests/Fixtures/running-page-material'
BOUNDARIES = {
    'negative/group-observation.tex': 'Physical frame group observation in live running material is unsupported',
    'negative/outer-aftergroup.tex': 'Aftergroup at a live running-field boundary is unsupported',
    'negative/global-box.tex': 'A global box assignment in live running material is unsupported',
    'negative/font-parameter.tex': 'A persistent font assignment in live running material is unsupported',
    'negative/changed-loader.tex': 'A changed NFSS loader in live running material is unsupported',
    'negative/reset-helper-global.tex': 'A running-page reset helper changed during physical page packaging',
    'negative/reset-parbox-global.tex': 'A running-page reset helper changed during physical page packaging',
    'negative/reset-nfss-global.tex': 'A running-page reset helper changed during physical page packaging',
    'negative/reset-register-global.tex': 'A running-page reset helper changed during physical page packaging',
    'negative/global-nullfont.tex': 'A persistent font assignment in live running material is unsupported',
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
    with TemporaryDirectory(prefix='baren-running-page-material-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
            args.wasm.resolve() if args.wasm else None, work,
            fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='FIELD:',
            zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
            latex_engine=args.latex_engine,
            scope='An external-class custom page style packs its selected header and footer in the live '
                  'single-column output job. Physical glyphs, rules and deferred writes retain header/body/footer '
                  'order. Page numbers and field definitions are resolved at physical output; one-shot empty '
                  'pages and two-sided fields retain their ordinary selection. Persistent box/font material '
                  'changes, changed NFSS loaders, unrepresented frame-group observations and field-boundary '
                  'aftergroup remain explicit unsupported boundaries.')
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
