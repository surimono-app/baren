# Positive, uniform graphics scaling

Run `python3 Tools/verify_graphics_scale.py --cli PATH --wasm MODULE --texmf-dist TREE`.
Pass a fresh output directory via `--keep` to preserve the original DVI, project
inputs, and native output. The reference runs the unmodified files under
pdfTeX's LaTeX format with DVI output. The hashes in `expected.json` cover
the stock driver and graphics packages, input files and reference geometry.
Each geometry digest is the SHA-256 of the UTF-8 JSON list produced by
`ink_geometry`, with sorted keys and compact separators.

The independent decoder unwinds the actual enclosing scopes for each mark
using Python fractions. It checks the scale and origin of each reciprocal,
including repeated copies. Page coordinates and dimensions round separately
to the nearest sp with ties away from zero. Nested scales and quarter turns
compose before this rounding. A subsequent Reader transformation acts on that
integer page, as it does for ordinary text. Re-export checks use the new
font's TFM widths to decode moves, and compare every actual glyph origin.

The five positive files exercise discarded material and saved copies, column
spans and partial rules, color, rotation in both nesting orders, math height
with depth, and two-page output. Compare box traces, glyphs and rule
rectangles, their colors, orientations, and paint order. Both `latex` and
default `pdflatex` use the live dvips driver. Only `latex` emits classic DVI.
The three boundary files exercise explicit stops for unequal axes, reflection
and a physical font outside the supported TFM range. With `--wasm`, compare
complete documents and auxiliary data or replay the exact diagnostic and stack.

These fixtures do not cover direct pdfTeX matrix scaling, nonuniform or
negative factors, arbitrary PostScript, or a PDF-coordinate acceptance gate.
Nested decimal factors that exceed the checked Int64 composition range
produce a diagnostic even when the final geometric extent would fit.
