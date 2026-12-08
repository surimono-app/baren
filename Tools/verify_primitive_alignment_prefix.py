#!/usr/bin/env python3
"""Compare primitive alignment entry boundaries with original pdfTeX."""
import argparse
import json
from pathlib import Path
import shutil

from compare_tex_document import ROOT, sha
from serve_playground import reference_runtime
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/primitive-alignment-prefix'
BOUNDARIES = {
    '18-rejected-explicit-open-implicit-close.tex': 'Unsupported token & with category 4',
    '19-rejected-implicit-open-explicit-close.tex': 'Missing row terminator in halign',
    '20-rejected-tab-in-explicit-box.tex': 'Unsupported token & with category 4',
    '21-rejected-tab-in-implicit-box.tex': 'Unclosed group at end of alignment entry',
    '24-rejected-prefix-at-entry-end.tex': 'Invalid assignment prefix at end of alignment entry',
    '29-rejected-discarded-template-end.tex': 'Forbidden alignment template end while scanning',
    '30-rejected-template-end-argument.tex': 'Forbidden alignment template end while scanning',
    '31-template-end-meaning-boundary.tex': 'Inspecting alignment template completion is unsupported',
    '32-rejected-stolen-template-end.tex': 'Alignment template end was not executed',
}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    dist = args.texmf_dist.resolve()
    reference = json.loads((FIXTURES / 'expected.json').read_bytes())['reference']
    if str(dist) != reference['formatProfilePath']:
        raise ValueError('Mount the reference profile at ' + reference['formatProfilePath'])
    for name, digest in reference['executables'].items():
        path = shutil.which(name)
        if not path or sha(Path(path)) != digest:
            raise ValueError('Original executable changed: ' + name)
    with reference_runtime(dist, bundled_fonts=False) as runtime:
        if sha(Path(runtime[1]['TEXFORMATS']) / 'pdflatex.fmt') != reference['formatSHA256']:
            raise ValueError('Original format changed')
    report = verify(args.cli.resolve(), dist,
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='ALIGN:',
                    scope='Primitive halign templates may inspect an entry before '
                          'opening implicit groups. Explicit input braces, scanner '
                          'lookahead, let-consumed braces, aliased tabs, empty cells, '
                          'nested alignments, repeated templates, character-code '
                          'constants and eqnarray row lookahead are checked '
                          'against original traces and exact physical DVI placement. '
                          'Unclosed groups remain errors. General span and arbitrary '
                          'output-routine material are outside this finite family.')
    report['referenceFormatSHA256'] = reference['formatSHA256']
    report['referenceFormatProfilePath'] = reference['formatProfilePath']
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
