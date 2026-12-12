# Hyphenation at a font change

The three documents compare 20 paragraphs with the fixed LaTeX format.
A font switch stops TeX's letter collection, but a later character need not
prevent the first run from hyphenating. A following box is different. Test
the same font across groups, a switch in the middle of the letters, a size
change, adjacent punctuation, explicit kerns, ligatures on each side and
the width of an unbroken alternative. Explicit exceptions isolate the
boundary from the hyphenation patterns.

Run `Tools/verify_hyphenation_font_boundary.py` with `--cli`, `--wasm` and
`--texmf-dist` pointing at the fixed profile. For each engine profile, compare
with the reference DVI and require identical Native and Wasm results. The coordinates here are integer sp. The fixtures
do not grant direct-PDF or arbitrary mixed-script paragraph acceptance.
