#!/usr/bin/env python3
"""Check the outer page builder's processed prefix against the fixed LaTeX format."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/page-contribution-timing'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--wasm', type=Path, required=True)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    profiles = {}
    with TemporaryDirectory(prefix='baren-page-contributions-') as directory:
        work = args.keep.resolve() if args.keep else Path(directory)
        for profile, engine in [('standard', 'pdflatex'), ('dvi', 'latex')]:
            profiles[profile] = verify(
                args.cli.resolve(), args.texmf_dist.resolve(),
                args.wasm.resolve() if args.wasm else None, work / profile,
                fixtures=FIXTURES, boundary_reasons={}, trace_prefix='STATUS=',
                require_reference_format=True, latex_engine=engine,
                scope='Accumulated outer-page width and shrink, kern lookahead and table breaks.')
    passed = all(p['allChecksPass'] for p in profiles.values())
    print(json.dumps({'profiles': profiles, 'allChecksPass': passed}, indent=2))
    return 0 if passed else 1


if __name__ == '__main__':
    raise SystemExit(main())
