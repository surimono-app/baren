#!/usr/bin/env python3
"""Compare direct NFSS body font acquisition with the pinned LaTeX format."""
import argparse
import json
from pathlib import Path
import shutil

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    fixtures = ROOT / 'Tests/Fixtures/nfss-body-acquisition'
    expected = json.loads((fixtures / 'expected.json').read_bytes())
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The original pdfTeX executable differs from the fixed observations')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('An original font metric differs: ' + name)
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=fixtures, boundary_reasons={
                        'negative/changed-page-loader.tex':
                            'A redefined try@load@fontshape during standard page output is unsupported',
                        'negative/series-adjustment.tex':
                            'Series or shape adjustment with a changed NFSS loader is unsupported',
                        'negative/substitution.tex':
                            'NFSS substitution or size functions during body acquisition are unsupported',
                        'negative/changed-request.tex':
                            'Changing the request inside an NFSS body loader is unsupported',
                        'negative/pending-assignment.tex':
                            'Pending afterassignment during NFSS body acquisition is unsupported',
                        'negative/modified-extract.tex':
                            'A redefined helper during NFSS body acquisition is unsupported: extract@font',
                        'negative/modified-family-setup.tex':
                            'A redefined NFSS declaration program during body acquisition is unsupported',
                        'negative/modified-shape-program.tex':
                            'A redefined NFSS declaration program during body acquisition is unsupported',
                        'negative/changed-shared-physical-font.tex':
                            'Changing a shared physical font during NFSS body acquisition is unsupported',
                        'negative/nonstandard-declared-setup.tex':
                            'A nonstandard NFSS body family setup is unsupported',
                        'negative/modified-global-primitive.tex':
                            'A redefined primitive during NFSS body acquisition is unsupported: global',
                        'negative/mixed-physical-policies.tex':
                            'Mixed physical-font hyphen policies during NFSS body acquisition are unsupported',
                        'negative/loader-futurelet.tex':
                            'Inspecting an NFSS body acquisition continuation is unsupported',
                        'negative/loader-argument.tex':
                            'Inspecting an NFSS body acquisition continuation is unsupported',
                        'negative/aftergroup-lookahead.tex':
                            'Inspecting an NFSS body acquisition continuation is unsupported',
                        'negative/conditional-context.tex':
                            'Inspecting conditional state during NFSS body acquisition is unsupported',
                    },
                    trace_prefix='BAREN-NFSS-BODY:', require_reference_format=True,
                    scope='Direct non-Japanese OT1/cmtt/m/n body acquisition: textual size keys, '
                          'global font cache meanings, local loader scope, aftergroup order, '
                          'pre-existing selections and shape redefinitions. Series/shape adjustment, '
                          'substitution, continuation lookahead/argument inspection, changed request callbacks and changed page-output loaders '
                          'remain explicit unsupported boundaries.')
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    return 0 if report['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
