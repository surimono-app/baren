#!/usr/bin/env python3
"""Compare bounded information messages and log payloads with original pdfTeX."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/expl-message-info'
BOUNDARIES = {
    'hidden-expanded.tex': r'Undefined control sequence \UnknownHiddenArgument',
    'hidden-unknown.tex': "Unknown message 'missing' for module 'probe'",
    'unsupported-module-class.tex': 'Unsupported expl3 message redirection class',
    'unsupported-module-target.tex': 'Unsupported expl3 message redirection target',
    'unknown-message.tex': "Unknown message 'missing' for module 'probe'",
    'unsupported-redirection.tex': 'msg_redirect_name:nnn',
}


def log_fragments(messages):
    return [line[line.index('BAREN-INFO:'):].strip()
            for message in messages for line in message.splitlines()
            if 'BAREN-INFO:' in line]


def verify_info(cli, dist, wasm=None, keep=None):
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    with TemporaryDirectory(prefix='baren-info-') as temporary:
        work = keep or Path(temporary)
        report = verify(cli, dist, wasm, work, fixtures=FIXTURES,
                        boundary_reasons=BOUNDARIES, trace_prefix='BAREN-INFO-TRACE:',
                        scope='Bounded information-message catalog lookup and literal, expanded, protected or omitted arguments, local template changes, protected and saved wrappers, and scoped module info/none delivery. Terminal wrapping, other message classes and per-name routing remain outside this check.')
        for row in report['cases']:
            name = row['case']
            folder = work / Path(name).stem
            reference_log = folder / 'reference' / Path(name).with_suffix('.log').name
            native_auxiliary = folder / 'physical/out/current/auxiliary.json'
            native_document = folder / 'physical/out/pages.json'
            row['referenceLogMatchesFrozen'] = log_fragments([reference_log.read_text()]) == expected['cases'][name]['logFragments']
            if native_auxiliary.is_file() and native_document.is_file():
                auxiliary = json.loads(native_auxiliary.read_bytes())
                document = json.loads(native_document.read_bytes())
                row['nativeLogFragments'] = log_fragments(auxiliary.get('logOnly', []))
                row['nativeLogMatchesFrozen'] = row['nativeLogFragments'] == expected['cases'][name]['logFragments']
                row['infoNotSentToTerminal'] = not log_fragments(document['messages'])
            else:
                row['nativeLogMatchesFrozen'] = False
                row['infoNotSentToTerminal'] = False
            row['allChecksPass'] = row['allChecksPass'] and row['referenceLogMatchesFrozen'] and row['nativeLogMatchesFrozen'] and row['infoNotSentToTerminal']
        report['allChecksPass'] = all(row['allChecksPass'] for row in report['cases'] + report['boundaries'])
        return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify_info(args.cli.resolve(), args.texmf_dist.resolve(),
                         args.wasm.resolve() if args.wasm else None,
                         args.keep.resolve() if args.keep else None)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
