#!/usr/bin/env python3
"""Compare NFSS request token identity and package punctuation dispatch with LaTeX."""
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
    fixtures = ROOT / 'Tests/Fixtures/nfss-token-identity'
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
                        'negative/unsupported-companion.tex':
                            'Encoded text symbols in this NFSS family are unsupported',
                    },
                    trace_prefix='BAREN-NFSS-TOKENS:', require_reference_format=True,
                    scope='Expanded NFSS family and encoding request tokens, ordinary family declarations, '
                          'normalfont defaults, category-sensitive comparison, local restoration, '
                          'selection hooks and punctuation dispatch in the original OT1 typewriter font. '
                          'This does not add new TS1 companion fonts or general font substitution rules.')
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    return 0 if report['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
