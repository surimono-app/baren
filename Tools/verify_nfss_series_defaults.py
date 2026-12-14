#!/usr/bin/env python3
"""Compare bounded NFSS body series declarations with the pinned LaTeX format."""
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
    cases = dict(expected['cases'])
    promotions = json.loads((ROOT / 'Tests/Fixtures/nfss-typewriter-series/promoted-reference.json').read_bytes())
    for name, row in promotions.items():
        if cases[name]['sha256'] != row['sha256']:
            raise ValueError('Promoted source differs from its frozen original: ' + name)
        cases[name] = {**cases[name], 'referenceDocument': row['referenceDocument']}
    return {**expected, 'cases': cases,
            'reference': {**expected['reference'], 'metricFiles': metrics}, 'zeroPageCases': []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    parser.add_argument('--latex-engine', choices=('latex', 'pdflatex'), default='pdflatex')
    args = parser.parse_args()
    fixtures = ROOT / 'Tests/Fixtures/nfss-series-defaults'
    expected = json.loads((fixtures / 'expected.json').read_bytes())
    exported_expected = reexport_expectations(expected)
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The original pdfTeX executable differs from the fixed observations')
    for name, digest in exported_expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('An original font metric differs: ' + name)
    with TemporaryDirectory(prefix='baren-nfss-series-defaults-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None,
                        work,
                        fixtures=fixtures, boundary_reasons={
                            'negative/outside-unchanged-loader-hook.tex':
                                'Series declaration hooks outside bounded roman body acquisition are unsupported',
                            'negative/outside-next-hook.tex':
                                'Series declaration hooks outside bounded roman body acquisition are unsupported',
                            'negative/outside-preamble-hook.tex':
                                'Series declaration hooks outside bounded roman body acquisition are unsupported',
                            'negative/outside-default-update.tex':
                                'A redefined helper during NFSS body acquisition is unsupported',
                            'negative/outside-helper-change.tex':
                                'A redefined helper during NFSS body acquisition is unsupported',
                            'negative/nonliteral-default.tex':
                                'A nonliteral NFSS series default during body acquisition is unsupported',
                            'negative/unsupported-bold-default.tex':
                                'An altered deferred series merge continuation is unsupported',
                            'negative/unsupported-shape.tex':
                                'Series or shape adjustment with a changed NFSS loader is unsupported',
                            'negative/default-afterassignment.tex':
                                'Pending afterassignment during NFSS series declaration is unsupported',
                            'negative/nonzero-globaldefs.tex':
                                'Nonzero globaldefs is unsupported for the modeled format command',
                            'negative/nonliteral-other-control.tex':
                                'A nonliteral deferred series request during NFSS body acquisition is unsupported',
                        },
                        trace_prefix='BAREN-NFSS-DEFAULT:', require_reference_format=True,
                        latex_engine=args.latex_engine,
                        scope='Bounded non-Japanese OT1/cmr m/n and bx/n body series declarations '
                              'with a changed loader, including the separately verified typewriter hook promotion: meaning-based default updates, ordinary public '
                              'helpers and hooks, retained named-default tokens, loader/outer group scope, '
                              'public selectfont and saved declaration aliases. General series, shape, '
                              'family switching, preamble/default initialization and DeclareFontSeriesDefault '
                              'remain separate scopes.')
        if args.latex_engine == 'latex':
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
