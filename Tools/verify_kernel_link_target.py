#!/usr/bin/env python3
"""Verify kernel link targets and empty DVI whatsits against fixed originals.

The marker's coordinates, count and output order are compared separately from
visible rules. This finite kernel command does not implement hdvips destinations.
"""
import argparse
import json
from pathlib import Path
import shutil

from compare_tex_document import ROOT, sha
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/kernel-link-target'
BOUNDARIES = {
    '12-special-explicit-shipout.tex': 'Direct shipout requires a single-column explicit output routine',
    '16-positive-globaldefs-and-alias.tex': 'MakeLinkTarget with positive globaldefs is unsupported',
    '16b-positive-globaldefs-reset.tex': 'MakeLinkTarget with positive globaldefs is unsupported',
    'negative/nested-leader.tex': 'A mark or anchor inside horizontal leaders is unsupported',
    'negative/nested-running-head.tex': 'An empty special in a running head is unsupported',
    'negative/rotated-special.tex': 'An empty special inside graphics rotation is unsupported',
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    expected = json.loads((FIXTURES / 'expected-original.json').read_bytes())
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
                    boundary_probe_cases=('negative/rotated-special.tex',),
                    zero_page_cases=('14-special-only-page.tex',),
                    trace_prefix='TARGET:', require_reference_format=True,
                    expectations_file='expected-original.json', latex_engine='latex',
                    scope='The latex/DVI profile: finite kernel MakeLinkTarget name/counter/group/socket semantics and '
                          'empty-special node ownership, physical positions and output order. '
                          'The direct inline-math marker runs through the original DVI comparison. '
                          'Arbitrary direct shipout boxes, positive globaldefs, leader/running-head/'
                          'rotation placements, and hdvips destinations are not accepted.')
    enforce_boundary_diagnostic_parity(report)
    print(json.dumps(report, indent=2))
    return 0 if report['allChecksPass'] else 1


if __name__ == '__main__':
    raise SystemExit(main())
