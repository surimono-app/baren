#!/usr/bin/env python3
"""Compare finite expl3 helpers used by alignment row metadata with original TeX."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FAMILIES = {
    'cs-to-str': {
        'fixtures': 'expl-cs-to-str', 'trace': 'BAREN-CSSTR:', 'boundaries': {},
        'scope': 'Control-sequence name strings, control symbols, empty names, escapechar changes, '
                 'ordinary and active tokens, saved wrappers, current helpers, and assignment-free expansion.',
    },
    'sequence-left': {
        'fixtures': 'expl-sequence-left', 'trace': 'BAREN-ALIGN:',
        'boundaries': {
            'negative/malformed-sequence.tex': 'Macro prefix does not match',
            'negative/undefined-sequence.tex': 'Undefined control sequence',
            'negative/noalign-text.tex': 'Unsupported material between alignment rows: X',
        },
        'scope': 'Local and global left insertion using the original token-list setters and protected '
                 'tail expansion. Includes Nn, NV, Ne, cn, and ce calls, saved push aliases, current '
                 'setters and tail helper, assignment hooks, globaldefs, and boxed alignment noalign '
                 'groups. Arbitrary text paragraphs between alignment rows remain unsupported; '
                 'general longtable pagination and unrelated sequence operations are not certified.',
    },
    'integer-global-set': {
        'fixtures': 'expl-integer-global-set', 'trace': 'BAREN-GSET:',
        'boundaries': {
            'negative/overflow.tex': 'Integer expression arithmetic overflow',
            'negative/undefined-expression.tex': 'Undefined control sequence',
        },
        'scope': 'Protected int_gset:Nn expression assignments and the existing NV value adapter, '
                 'saved primitive aliases and wrappers, afterassignment, negative globaldefs, and '
                 'boxed alignment noalign groups. Arithmetic overflow and undefined expressions '
                 'remain explicit errors.',
    },
}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    parser.add_argument('--family', choices=['all', *FAMILIES], default='all')
    args = parser.parse_args()
    reports = {}
    for name, family in FAMILIES.items():
        if args.family not in ('all', name):
            continue
        reports[name] = verify(
            args.cli.resolve(), args.texmf_dist.resolve(),
            args.wasm.resolve() if args.wasm else None,
            args.keep.resolve() / name if args.keep else None,
            fixtures=ROOT / 'Tests/Fixtures' / family['fixtures'],
            boundary_reasons=family['boundaries'], trace_prefix=family['trace'], scope=family['scope'],
            require_reference_format=True)
    hashes = {}
    for key in ('nativeSHA256', 'wasmSHA256'):
        values = {value[key] for value in reports.values()}
        if len(values) != 1:
            raise ValueError('Family reports used different compiler binaries: ' + key)
        hashes[key] = values.pop()
    report = {'schema': 1, **hashes, 'binaryHashesConsistent': True, 'families': reports,
              'allChecksPass': bool(reports) and all(value['allChecksPass'] for value in reports.values())}
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
