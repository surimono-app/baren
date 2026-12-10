#!/usr/bin/env python3
"""Compare custom output of native paragraphs with pinned original DVI data."""
import argparse
import json
from pathlib import Path
import shutil

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/native-custom-output'
BOUNDARIES = {
    'negative/returned-material.tex': 'Returned material from a custom native output routine is unsupported',
    'negative/unconsumed-box.tex': 'Output routine did not use all of box 255',
    'negative/deadcycles.tex': '2 consecutive dead cycles',
    'negative/footnote.tex': 'Floating material requires a separate ownership handoff',
    'negative/float.tex': 'Floating material requires a separate ownership handoff',
    'negative/persistent-geometry.tex': 'Persistent layout changes in a custom native output routine are unsupported',
    'negative/shipout-hook.tex': 'Direct shipout with nonempty shipout/before hook is unsupported',
    'negative/shipout-box-callback.tex': 'Direct shipout with nonempty box callbacks is unsupported',
}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected.json').read_bytes())
    executable = shutil.which('pdftex')
    if executable is None or sha(Path(executable)) != expected['reference']['executableSHA256']:
        raise ValueError('The pinned original executable changed')
    for name, digest in expected['reference']['metricFiles'].items():
        if sha(args.texmf_dist / name) != digest:
            raise ValueError('The pinned font metric changed: ' + name)
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=FIXTURES, boundary_reasons=BOUNDARIES, trace_prefix='CUSTOM:',
                    zero_page_cases=expected['zeroPageCases'], require_reference_format=True,
                    scope='Native single-column paragraphs enter the live custom output token list. '
                          'The routine owns real box255 and may discard it or ship one or several copies. '
                          'Nonpainting marks and deferred operations return before pending body material. '
                          'Returned boxes/glue/penalties, floating ownership, persistent layout mutations and nonempty '
                          'shipout hooks remain explicit boundaries.')
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
