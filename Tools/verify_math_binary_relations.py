#!/usr/bin/env python3
"""Check binary operators, relation symbols and stacked annotations against the fixed LaTeX format."""
import argparse
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/math-binary-relations'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, required=True)
    parser.add_argument('--texmf-dist', type=Path, required=True)
    parser.add_argument('--wasm', type=Path, required=True)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    profiles = {}
    with TemporaryDirectory(prefix='baren-math-binary-relations-') as directory:
        work = args.keep.resolve() if args.keep else Path(directory)
        for profile, engine in [('standard', 'pdflatex'), ('dvi', 'latex')]:
            profiles[profile] = verify(
                args.cli.resolve(), args.texmf_dist.resolve(),
                args.wasm.resolve(), work / profile,
                fixtures=FIXTURES, boundary_reasons={}, trace_prefix='SYM=',
                require_reference_format=True, latex_engine=engine,
                scope='Stock math slots and classes, aliases, meaning, grouping, scripts, AMS and limits.')
    passed = all(p['allChecksPass'] for p in profiles.values())
    print(json.dumps({'profiles': profiles, 'allChecksPass': passed}, indent=2))
    return 0 if passed else 1


if __name__ == '__main__':
    raise SystemExit(main())
