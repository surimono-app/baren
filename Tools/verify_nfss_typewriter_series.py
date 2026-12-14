#!/usr/bin/env python3
"""Compare bounded NFSS typewriter series and substitutions with the pinned LaTeX format."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from original_dvi_reference import complete_original_documents
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport


# Pin the original faces used by the finite series and promoted shape cases.
# The DVI importer must not resolve an unverified host metric.
ADDITIONAL_METRIC_FILES = {
    'fonts/tfm/public/cm/cmitt10.tfm':
        'bef521b29b7f2cd162767471db15078e30fd2df5a4bb1e1293a1a4c081ed3f6a',
    'fonts/tfm/public/cm/cmbx10.tfm':
        'ae296e8e41b2b0f73e9a17fdc42c743b9ddcc58d23c30acaa3411206f7824780',
}


def reexport_expectations(expected):
    metrics = dict(expected['reference']['metricFiles'])
    for name, digest in ADDITIONAL_METRIC_FILES.items():
        if name in metrics and metrics[name] != digest:
            raise ValueError('Conflicting pinned font metric: ' + name)
        metrics[name] = digest
    return {**expected, 'reference': {**expected['reference'], 'metricFiles': metrics}, 'zeroPageCases': []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    parser.add_argument('--latex-engine', choices=('latex', 'pdflatex'), default='pdflatex')
    args = parser.parse_args()
    fixtures = ROOT / 'Tests/Fixtures/nfss-typewriter-series'
    expected = json.loads((fixtures / 'expected.json').read_bytes())
    exported_expected = reexport_expectations(expected)
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The original pdfTeX executable differs from the fixed observations')
    for name, digest in exported_expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('An original font metric differs: ' + name)
    with TemporaryDirectory(prefix='baren-nfss-typewriter-series-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None,
                        work,
                        fixtures=fixtures, boundary_reasons={
                            'negative/outside-unchanged-sub-helper.tex': 'A redefined helper during NFSS body acquisition is unsupported',
                            'negative/outside-preamble-correction.tex': 'A redefined helper during NFSS body acquisition is unsupported',
                            'negative/outside-unchanged-extract.tex': 'A redefined helper during NFSS body acquisition is unsupported',
                            'negative/altered-sub-helper.tex': 'A redefined helper during NFSS body acquisition is unsupported',
                            'negative/nonstandard-substitution.tex': 'This typewriter body substitution is unsupported',
                            'negative/nested-target-substitution.tex': 'Missing declared font shape: OT1/cmr/m/n',
                            'negative/changed-font-info.tex': 'A redefined helper during NFSS body acquisition is unsupported',
                            'negative/size-substitution.tex': 'A nested or size-changing typewriter body substitution is unsupported',
                            'negative/masked-target-global.tex': 'An altered globally defined NFSS body font cache is unsupported',
                            'negative/masked-source-global.tex': 'An altered globally defined NFSS body font cache is unsupported',
                        },
                        trace_prefix='BAREN-CMTT:', require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope='Bounded OT1/cmtt m/n and bx/n body declarations with a changed loader: '
                              'ordinary default helpers and hooks, staged series requests, the original '
                              'silent bx/n to m/n substitution program, nested loader groups, physical '
                              'font assignment and aftergroup correction of both font cache keys. '
                              'The retained original typewriter-shape boundary is supported by the separate n/it shape adapter. General substitution targets, size substitution and changed extraction '
                              'helpers, and callback changes to saved source or target cache meanings '
                              'remain explicit boundaries.')
        if args.latex_engine == 'latex':
            exported_expected, references = complete_original_documents(exported_expected, report,
                fixtures, args.texmf_dist.resolve(), work, {'negative/typewriter-shape.tex'})
            report['originalDVIReferenceDocuments'] = references
            verify_reexport(report, args.cli.resolve(), args.texmf_dist.resolve(), work,
                            exported_expected)
        else:
            report['nativeDVIReexport'] = {'status': 'not-applicable',
                'reason': 'This comparison reexports classic DVI only for the latex profile'}
    report['candidateLatexEngine'] = args.latex_engine
    report['originalEngineOutput'] = 'dvi'
    report['directPDFPhysicalAcceptanceGranted'] = False
    report['additionalPinnedMetricFiles'] = ADDITIONAL_METRIC_FILES
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    return 0 if report['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
