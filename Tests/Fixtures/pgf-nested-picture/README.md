# Nested PGF pictures inside suspended text

These five inputs exercise the dvips protocol for a nested picture inside a
translation-only PGF text box. Original pdfTeX, dvips and Ghostscript supply
the frozen observations. No Baren result supplies the expected positions or ink.

The cases cover cumulative parent/child translations, a translated TeX rule,
three picture levels, inherited line width with a black child start, restoration
of the parent ink, a logical DVI color change that survives into the next page,
and copied or discarded TeX boxes. The original driver resets physical ink to
black at `@beginspecial`, while its line style remains inherited.

`Tools/verify_pgf_nested_picture.py` compares exact original DVI placement after
removing the specified translations from Baren's resolved glyphs and rules.
It independently compares PDF paint order, glyph origins, rule edges, line
vertices, widths and RGB ink with the frozen 0.02 bp device tolerance. HTML's
embedded document and prerendered SVG paint must equal the resolved IR. An
inferred selectable space is excluded only when it is a single unpainted space
with the renderer's strict marker; all adjacent glyph positions remain compared.
An optional Wasm run compares the complete document and auxiliary output.
The exporter preserves the resolved drawing order. Its DVI geometry, nominal
ink and printed dvips result are checked separately. The translated case
is printed again with different horizontal and vertical offsets at 137%.

The finite protocol permits a child only while its parent is suspended for DVI
text and has no unpainted path. Active-section nesting, incomplete picture
beginnings or endings, page crossings and more than 64 saved parent contexts
remain explicit errors. The outermost picture is not included in that depth.
A closed child must finish its matching section before another picture can
start; reopening it early cannot discard or reinitialize the suspended parent.

The reference profile must be mounted at `/tmp/baren-reference/039/profile` in
a private mount namespace. The format SHA, input files, executable files, driver
prologs, PGF declarations and driver media are fixed in `expected.json`, matching
the portable reference convention used by the PGF text-box family. The profile
and product inputs stay read-only; use a separate writable evidence directory.

These finite driver cases do not establish acceptance of a complete TikZ
manuscript, the direct-PDF PGF backend, arbitrary PostScript, nontranslation text
transforms, or WebKit PDF output.
