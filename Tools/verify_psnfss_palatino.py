#!/usr/bin/env python3
"""Compare bounded T1 Palatino selection and original TFM/VF placement."""
import argparse
import json
from pathlib import Path

from compare_tex_document import ROOT
from verify_expl_quarks import verify

BOUNDARIES = {
    '09-current-selectfont.tex': 'A redefined selectfont during standard page output is unsupported',
    '11-font-hyphen-state.tex': 'Hyphenchar assignment outside bounded body font extraction is unsupported',
    '13-family-hook-before-selector.tex': 'A redefined selectfont during standard page output is unsupported',
    '15-selector-assignment-callback.tex': 'A redefined selectfont during standard page output is unsupported',
    '16-selector-positive-globaldefs.tex': 'Nonzero globaldefs is unsupported for the modeled format command',
    '17-selector-negative-globaldefs.tex': 'Nonzero globaldefs is unsupported for the modeled format command',
    '22-family-hyphen-state.tex': 'Unsupported NFSS hyphen slot: 33',
    'negative/selector-undefined.tex': 'Undefined control sequence \\selectfont',
    'negative/unknown-physical.tex': 'Unavailable physical text font: barennonexistentpalatino',
    'unsupported/missing-perthousandzero.tex': 'Original PSNFSS virtual font has no glyph: perthousandzero',
    'unsupported/missing-dotlessj.tex': 'Original PSNFSS virtual font has no glyph: dotlessj',
    'unsupported/missing-capital-eng.tex': 'Original PSNFSS virtual font has no glyph: Eng',
    'unsupported/missing-lowercase-eng.tex': 'Original PSNFSS virtual font has no glyph: eng',
    'unsupported/ot1.tex': 'Font family ppl requires a supported stock text encoding',
    'unsupported/ts1.tex': 'Font family ppl requires a supported stock text encoding',
}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', required=True, type=Path)
    parser.add_argument('--texmf-dist', type=Path, default=Path('/usr/share/texlive/texmf-dist'))
    parser.add_argument('--wasm', type=Path)
    parser.add_argument('--keep', type=Path)
    args = parser.parse_args()
    report = verify(args.cli.resolve(), args.texmf_dist.resolve(),
                    args.wasm.resolve() if args.wasm else None,
                    args.keep.resolve() if args.keep else None,
                    fixtures=ROOT / 'Tests/Fixtures/psnfss-palatino',
                    boundary_reasons=BOUNDARIES, trace_prefix='BAREN-PPL:',
                    scope='The eight T1 PSNFSS Palatino text faces and bx substitutions, '
                    'continuous size selection, original ligatures, kerning, punctuation, accents, '
                    'physical fonts, grouping, saved boxes and loaded-instance state. '
                    'Original-valid missing VF glyphs, OT1, TS1, direct font hyphen assignments, '
                    'nonstandard visible hyphen slots, nonzero globaldefs and selector redefinitions active during standard page output '
                    'remain explicit unsupported boundaries. '
                    'DVI compares logical VF slots and positions; Pagella display derivatives '
                    'are not claimed to match Adobe or URW outlines.')
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['allChecksPass'] else 1)
