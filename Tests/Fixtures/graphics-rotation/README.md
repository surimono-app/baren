# Finite graphics rotation

These unchanged LaTeX inputs exercise the `graphics` and `graphicx` rotation
macros with the pinned dvips driver. The original engine computes each box's
width, height, depth and origin. Its emitted DVI supplies the physical rotation
scopes, glyphs and rules; the fixture expectations are frozen before comparison
with Baren.

`verify_graphics_rotation.py` checks exact integer scaled-point geometry,
quarter-turn glyph orientation, box-dimension messages, painting order, and
Baren's DVI re-export. The accepted inputs include positive and negative quarter
turns, full turns, custom origins, nesting, saved-box copies, vertical splitting,
math boxes and discarded material. A 45-degree rotation is original-valid but remains an explicit Baren
diagnostic. The Swift tests also exercise rotated links, destination anchors,
PGF paths and clips, reader scaling, JSON round trips, and malformed scopes.

Raw rotation specials require the explicit `latex` DVI profile. The default
`pdflatex` profile uses a DVI-mode graphics driver internally. It accepts
the two typed rotation operations defined by the implicitly selected
`dvips.def` at graphics package load. The driver's raw PostScript hook,
an explicit dvips request, a different live driver or a raw rotation in
the document still stops. The `ptex` and `uptex` profiles reject these
rotation operations, including driver macros. In particular, original
pdfTeX PDF mode ignores raw dvips PostScript specials.
The protocol uses only ASCII whitespace, and both begin and restore payloads
are limited to 1,024 bytes.

The Page IR's optional `quarterTurns` field is an integer enum: 0 is identity,
1 is 90 degrees counterclockwise, 2 is 180 degrees and 3 is 90 degrees clockwise.
Zero is normally omitted. A run's `xSP` and `ySP` are its already-transformed
baseline origin; `advanceSP`, glyph offsets and outline offsets remain in its
local axes. Rules and paths use final page coordinates. This lets SVG rotate
both selectable glyphs and outline glyphs while preserving the link hit region.
Classic DVI reconstructs a fixed trusted driver rotation around each glyph;
manuscript PostScript bytes are not executed or copied into the output.

This is a bounded driver interface. General angles, scale/shear transforms,
rotation scopes crossing physical pages, and rotation nodes crossing an active
PGF section are unsupported. Classic DVI emits the resolved page-space paths
in the paint order. See the [landscape fixtures](../landscape-output/README.md)
for real column handling. The optional `pdftex` profile rejects raw DVI
specials and uses the graphics package's save, matrix and restore operations.
The matrix must be an exact multiple of a quarter turn inside a saved scope.
The restore must occur at the saved position.

This test does not accept raster or PDF output. In a separate 600 dpi dvips /
Ghostscript observation, the original and re-exported PDFs have matching glyph
directions, but some glyph origins differ by approximately 0.12 PDF points (one
device dot), despite exact DVI scaled-point geometry. That difference is not
hidden by a comparison tolerance. The affected glyphs and differences change
with dvips resolution and maximum-drift settings; the 300 dpi default and
600 dpi `-e 0` observations match exactly. This isolates a dependency on driver
rounding state without establishing general PDF equality. Canonical WebKit
print acceptance remains a separate gate.

Run the fixed comparison with:

```sh
python3 Tools/verify_graphics_rotation.py --cli /path/to/baren \
  --texmf-dist /path/to/reference/profile --wasm /path/to/baren.wasm
```
