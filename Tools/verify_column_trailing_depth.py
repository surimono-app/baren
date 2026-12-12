#!/usr/bin/env python3
"""Check column depth at and after glue and kern breaks against the fixed LaTeX format."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/column-trailing-depth'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--wasm', type=Path, required=True)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    profiles = {}
    with TemporaryDirectory(prefix='baren-column-depth-') as directory:
        work = args.keep.resolve() if args.keep else Path(directory)
        for profile, engine in [('standard', 'pdflatex'), ('dvi', 'latex')]:
            profiles[profile] = verify(
                args.cli.resolve(), args.texmf_dist.resolve(),
                args.wasm.resolve(), work / profile,
                fixtures=FIXTURES, boundary_reasons={}, trace_prefix='DEPTH=',
                require_reference_format=True, latex_engine=engine,
                scope='Final depth when choosing a column break and packing the body.')
    passed = all(p['allChecksPass'] for p in profiles.values())
    print(json.dumps({'profiles': profiles, 'allChecksPass': passed}, indent=2))
    return 0 if passed else 1


if __name__ == '__main__':
    raise SystemExit(main())
