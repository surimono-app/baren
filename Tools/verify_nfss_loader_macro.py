#!/usr/bin/env python3
"""Compare explicit NFSS loader macro calls and family-file loading with LaTeX."""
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
    fixtures = ROOT / 'Tests/Fixtures/nfss-loader-macro'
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
                        'negative/modified-page-loader.tex':
                            'A redefined try@load@fontshape during standard page output is unsupported',
                    },
                    trace_prefix='BAREN-NFSS-LOADER:', require_reference_format=True,
                    scope='Explicit calls to the public NFSS loader: one-expansion prepend/append, '
                          'saved aliases, nested wrappers, local restoration and aftergroup, '
                          'changed request fields, actual family-file loading and explicit family-cache reset. '
                          'Implicit selectfont acquisition, size-key caching, substitution callbacks '
                          'and changed standard-output loaders remain outside this finite scope.')
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    return 0 if report['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
