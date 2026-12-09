#!/usr/bin/env python3
"""Compare page goal/shrink state, transitions and physical output with pdfTeX."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT
from verify_expl_quarks import enforce_boundary_diagnostic_parity, verify

FIXTURES = ROOT / 'Tests/Fixtures/page-state-primitives'
BOUNDARIES = {
    'pageshrink/negative/advance.tex': 'Expected a count or dimension register after advance',
    'pagegoal/negative/advance-target.tex': 'Expected a count or dimension register after advance',
    'pageshrink/negative/overflow.tex': 'Dimension overflow',
    'pageshrink/negative/infinite-shrink.tex': 'Infinite glue shrinkage found on current page',
    'pageshrink/negative/infinite-paragraph.tex': 'Infinite glue shrinkage found on current page',
    'pagegoal/boundary/insertion-only.tex': 'Page-goal assignment to an insertion-only native page is not supported',
    'shipout/boundary/everyhbox.tex': 'Direct shipout with nonempty box callbacks is unsupported',
    'shipout/boundary/everyvbox.tex': 'Direct shipout with nonempty box callbacks is unsupported',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', required=True, type=Path)
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    profiles = {}
    with TemporaryDirectory(prefix='baren-page-state-') as temporary:
        work = args.keep.resolve() if args.keep else Path(temporary)
        for profile, engine in [('standard', None), ('dvi', 'latex')]:
            profiles[profile] = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                        args.wasm.resolve() if args.wasm else None, work / profile,
                        fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                        trace_prefix='BAREN-', require_reference_format=True, latex_engine=engine,
                        scope='Page goal and page shrink reads and direct assignments, '
                              'saved primitive aliases, grouping and globaldefs, afterassignment, '
                              'contribution timing, output snapshots and reset. Assigned shrink '
                              'affects page selection while physical packing retains node glue. '
                              'Goal assignment before a first body box on an insertion-only native page '
                              'is an explicit unsupported boundary. '
                              'This does not accept complete longtable output or arbitrary output routines.')
            enforce_boundary_diagnostic_parity(profiles[profile])
    report = {'schema': 1, 'nativeSHA256': profiles['standard']['nativeSHA256'],
              'wasmSHA256': profiles['standard']['wasmSHA256'],
              'frozenExpectationsSHA256': profiles['standard']['frozenExpectationsSHA256'],
              'uniqueInputs': 26, 'originalValidInputs': 21, 'originalRejectedInputs': 5,
              'originalValidSupportedInputs': 18, 'originalValidUnsupportedInputs': 3,
              'profiles': profiles,
              'allChecksPass': all(profile['allChecksPass'] for profile in profiles.values())}
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
