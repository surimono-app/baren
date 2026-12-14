# Minipage footnotes

These article inputs exercise LaTeX's local footnote box, italic alphabetic
marks, explicit mark numbers, text without a mark, paragraph breaks, two
adjacent minipages, a nested minipage and the outer page insertion. The
separator uses the current column width. An independent write checks when
the note is actually shipped. Seven reference cases exercise the local label,
its final page, and stable auxiliary output.

The frozen observations come from the original format and TFM files pinned
in `expected.json`. Each positive input must match the glyph slots, fonts,
advances, positions, rules, paper and complete paint order of original DVI.
The native verifier also checks reexport and, with Wasm supplied, the
complete document and auxiliary output.

The negative cases keep the original rejection of an out-of-range mark,
a duplicate command and an undefined command. An original-valid primitive
alignment remains an explicit boundary.
