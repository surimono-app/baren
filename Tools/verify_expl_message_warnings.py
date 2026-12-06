#!/usr/bin/env python3
"""Compare expl3 warning content and continuation with pinned original TeX."""
import argparse
import json
from pathlib import Path
import re
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT
from verify_expl_quarks import verify as verify_base

FIXTURES = ROOT / 'Tests/Fixtures/expl-message-warnings'
BOUNDARIES = {
    'unknown-message.tex': "LaTeX Error: Unknown message 'missing' for module 'probe'.",
    'pending-hook.tex': 'Pending afterassignment is unsupported for expl3 warnings',
}


def canonical_warnings(messages):
    warnings = []
    for message in messages:
        for line in message.splitlines():
            if re.match(r'^(?:Package .+|LaTeX) Warning:', line):
                warnings.append(line)
            elif warnings and re.match(r'^\([^)]*\)\s+', line):
                warnings[-1] += ' ' + re.sub(r'^\([^)]*\)\s+', '', line)
    return warnings


def verify(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    with TemporaryDirectory(prefix='baren-warnings-') as temporary:
        work = keep or Path(temporary)
        report = verify_base(cli, dist, wasm, work, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                             trace_prefix='BAREN-WARNING:',
                             scope='Warning argument stringification, expansion, protected calls, current wrappers, canonical message content and continued execution. Native output records one canonical warning string; original terminal wrapping is normalized for comparison. Redirection and pending assignment hooks remain unsupported.')
        for row in report['cases']:
            name = row['case']
            directory = work / Path(name).stem
            console = (directory / 'reference/console.txt').read_text()
            row['referenceWarnings'] = canonical_warnings([console])
            row['referenceWarningsMatchFrozen'] = row['referenceWarnings'] == expected['cases'][name]['warnings']
            output = directory / 'physical/out/pages.json'
            if output.is_file():
                document = json.loads(output.read_bytes())
                row['nativeWarnings'] = canonical_warnings(document['messages'])
                row['nativeWarningsMatchFrozen'] = row['nativeWarnings'] == expected['cases'][name]['warnings']
            else:
                row['nativeWarningsMatchFrozen'] = False
            row['allChecksPass'] = row['allChecksPass'] and row['referenceWarningsMatchFrozen'] and row['nativeWarningsMatchFrozen']
        report['allChecksPass'] = all(row['allChecksPass'] for row in report['cases'] + report['boundaries'])
    return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
