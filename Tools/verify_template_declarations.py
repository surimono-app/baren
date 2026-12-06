#!/usr/bin/env python3
"""Compare template declarations with frozen original pdfTeX observations."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

FIXTURES = ROOT / 'Tests/Fixtures/template-declarations'
BOUNDARIES = {
    'negative-arity.tex': 'takes 1 argument',
    'negative-choice-argument.tex': 'requires an argument',
    'negative-duplicate-key.tex': 'appears twice',
    'negative-duplicate-type.tex': 'already defined',
    'negative-empty-key.tex': 'Unknown message',
    'negative-expandable-choice-type.tex': 'key-type',
    'negative-extra-equals.tex': 'Misplaced equals sign',
    'negative-function-argument.tex': 'requires an argument',
    'negative-instance-argument.tex': 'requires an argument',
    'negative-keyval-blank.tex': 'Blank key name',
    'negative-missing-keytype.tex': 'missing a key-type',
    'negative-reserved-choice.tex': 'Unknown message',
    'negative-type-minus.tex': 'Bad number of arguments',
    'negative-type-ten.tex': 'Bad number of arguments',
    'negative-unknown-keytype.tex': 'key-type',
    'negative-unknown-type.tex': 'is unknown',
    'unsupported-colon-hook.tex': 'pending assignment hook',
    'unsupported-token-replacement.tex': 'outside template colon normalization',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(), args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None, fixtures=FIXTURES, boundary_reasons=BOUNDARIES,
                    trace_prefix='BAREN-TEMPLATE:',
                    scope='Template type creation and legacy declaration helper, argument counts, declaration-time interface metadata for eleven key types, literal default tokens, grouping and globaldefs, interface redeclaration, key order, current public helpers, chained integer comparisons, debug callbacks and custom value handlers. The previously unsupported declaration-only input is now accepted; code execution and instance semantics are covered by the separate template-code-instances corpus. The original key-value parser and current helper calls are retained. The low-level token replacement adapter only normalizes template colons and diagnoses other patterns or a pending assignment hook.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
