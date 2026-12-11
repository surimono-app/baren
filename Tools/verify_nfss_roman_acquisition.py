#!/usr/bin/env python3
"""Compare finite NFSS roman font acquisition with the pinned LaTeX format."""
import argparse
import json
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify
from verify_native_custom_output import verify_reexport


# The frozen documents include this face in the series-register observation.
# Pin its original TFM explicitly without rewriting those frozen documents or
# allowing the reexport importer to resolve an unverified host metric.
ADDITIONAL_METRIC_FILES = {
    'fonts/tfm/public/cm/cmbx10.tfm':
        'ae296e8e41b2b0f73e9a17fdc42c743b9ddcc58d23c30acaa3411206f7824780',
}


def reexport_expectations(expected):
    metrics = dict(expected['reference']['metricFiles'])
    for name, digest in ADDITIONAL_METRIC_FILES.items():
        if name in metrics and metrics[name] != digest:
            raise ValueError('Conflicting pinned font metric: ' + name)
        metrics[name] = digest
    return {**expected, 'reference': {**expected['reference'], 'metricFiles': metrics},
            'zeroPageCases': []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    parser.add_argument('--latex-engine', choices=('latex', 'pdflatex'), default='pdflatex')
    args = parser.parse_args()
    fixtures = ROOT / 'Tests/Fixtures/nfss-roman-acquisition'
    expected = json.loads((fixtures / 'expected.json').read_bytes())
    exported_expected = reexport_expectations(expected)
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The original pdfTeX executable differs from the fixed observations')
    for name, digest in exported_expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('An original font metric differs: ' + name)
    with TemporaryDirectory(prefix='baren-nfss-roman-acquisition-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None,
                        work,
                        fixtures=fixtures, boundary_reasons={
                            'negative/series-request-afterassignment.tex':
                                'Pending afterassignment during deferred NFSS series request is unsupported',
                            'negative/series-default-after-pending.tex':
                                'Series or shape adjustment with a changed NFSS loader is unsupported',
                            'negative/series-loader-globaldefs.tex':
                                'Nonzero globaldefs is unsupported for the modeled format command',
                            'negative/series-loader-afterassignment.tex':
                                'An altered deferred series acquisition continuation is unsupported',
                            'negative/series-continuation.tex':
                                'A redefined NFSS body acquisition continuation is unsupported',
                            'negative/changed-series-program.tex':
                                'A changed deferred series program during NFSS body acquisition is unsupported',
                            'negative/changed-series-rule.tex':
                                'A redefined helper during NFSS body acquisition is unsupported: series@m@bx',
                            'negative/series-and-shape.tex':
                                'Series or shape adjustment with a changed NFSS loader is unsupported',
                            'negative/nonliteral-series.tex':
                                'A nonliteral deferred series request during NFSS body acquisition is unsupported',
                            'negative/changed-maybe-loader.tex':
                                'A redefined helper during NFSS body acquisition is unsupported: maybe@load@fontshape',
                            'negative/series-adjustment.tex':
                                'Series or shape adjustment with a changed NFSS loader is unsupported',
                            'negative/changed-family-program.tex':
                                'A redefined NFSS declaration program during body acquisition is unsupported',
                            'negative/changed-shape-program.tex':
                                'A redefined NFSS declaration program during body acquisition is unsupported',
                            'negative/nonstandard-family-setup.tex':
                                'A nonstandard NFSS body family setup is unsupported',
                            'negative/substitution.tex':
                                'NFSS substitution or size functions during body acquisition are unsupported',
                            'negative/modified-gen-helper.tex':
                                'A redefined helper during NFSS body acquisition is unsupported: gen@sfcnt',
                            'negative/changed-request.tex':
                                'Changing the request inside an NFSS body loader is unsupported',
                            'negative/changed-page-loader.tex':
                                'A redefined try@load@fontshape during standard page output is unsupported',
                        },
                        trace_prefix='BAREN-NFSS-ROMAN:', require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope='Direct non-Japanese OT1/cmr/m/n and bx/n body acquisition: '
                              'textual size keys, generated physical names, nearest declared sizes, '
                              'global font cache meanings, local loader scope, aftergroup order, '
                              'pre-existing selections, shape redefinitions, and literal m/bx deferred series requests. '
                              'Series-default declarations, shape adjustment, '
                              'substitution, changed family/extractor programs and page-output loaders '
                              'remain explicit unsupported boundaries.')
        if args.latex_engine == 'latex':
            verify_reexport(report, args.cli.resolve(), args.texmf_dist.resolve(), work,
                            exported_expected)
        else:
            report['nativeDVIReexport'] = {'status': 'not-applicable',
                'reason': 'Classic DVI export is available only for the latex profile'}
    report['candidateLatexEngine'] = args.latex_engine
    report['originalEngineOutput'] = 'dvi'
    report['directPDFPhysicalAcceptanceGranted'] = False
    report['additionalPinnedMetricFiles'] = ADDITIONAL_METRIC_FILES
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    return 0 if report['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
