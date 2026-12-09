#!/usr/bin/env python3
"""Compare package-level command-definition helpers with the fixed LaTeX kernel."""
import argparse
import json
from pathlib import Path
import shutil

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/kernel-new-command'
BOUNDARIES = {
    'negative/duplicate.tex': r'LaTeX error: Command \probe already defined.',
    'negative/illegal-name.tex': r'LaTeX error: Command \endprobe already defined.',
    'negative/short-paragraph.tex': 'Paragraph ended before a non-long macro argument was complete',
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The original pdfTeX executable differs from the fixed observations')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('An original font metric differs: ' + name)
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='COMMAND:', require_reference_format=True,
                    scope='Ordinary package-level new@command and @newcommand dispatch, '
                          'current helpers, caller assignment prefixes, scope, and error boundaries.')
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    return 0 if report['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
