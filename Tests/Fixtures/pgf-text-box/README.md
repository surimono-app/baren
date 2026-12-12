# Translation-only PGF text boxes

PGF's dvips driver suspends a picture with `pgfs` and `ps::[end]` before it
ships an ordinary TeX box. It resumes with `ps::[begin]` and `pgfr`. The text
and rules in that box use the current PGF translation and physical ink.
`pgfr` restores the graphics state saved by `pgfs`; a raw black, binary RGB or DVI color
change inside the text does not leak into the next vector path. Ending the
whole picture restores the ink that preceded it. Dvips' logical color stack
continues independently and supplies the initial ink on the next page.

Baren accepts this complete finite protocol only for translation matrices.
Text with scaling, rotation, shear, clipping, pending object callbacks,
destination anchors or links has an explicit diagnostic. Nested pictures are
accepted only through the separately tested [suspended-parent protocol](../pgf-nested-picture/README.md).
Unmatched, repeated or out-of-order protocol operations and a picture left
open at page output also fail. A text protocol inside an object procedure is
not accepted. No PostScript program is executed by Baren.

The five fixed inputs use the byte-exact standard PGF prolog declaration
18 from `Notices/PGF-standard-prologs.json`. The original source contract is
the pinned `pgfsys-dvips.def` hbox implementation and its `pgfs`/`pgfr`
definitions. `plain.tex` paints a red text box between two red paths.
`translated.tex` moves those marks by 12 bp horizontally and 8 bp upwards.
`black-in-text.tex` changes only the later label glyph and its rule to black;
the following path returns to red and following ordinary text returns to
black. `logical-stack.tex` pushes blue inside a red picture's text box: the
resumed path is red, later text outside the picture is the entry green, the
next page begins in logical blue, and popping the color stack restores green.
`rgb-in-text.tex` uses the same translated text-box protocol as the black
case, changing the later glyph and rule to exact raw blue. `pgfr` restores
the red path and picture end restores the preceding ordinary ink.
The unchanged original PDF and DVI observations are frozen in
`expected.json`, including their executable, format, package, font and
driver hashes.

`pdfsavepos` records the TeX location before the PostScript driver paints
the special. It therefore remains unchanged between the plain and translated
inputs. Baren consumes the deferred-position marker during page output,
before resolving PGF painting, and the comparison checks the original
position messages exactly.

`verify_pgf_text_box.py` performs distinct comparisons:

- Original DVI glyph/rule layout is compared in exact integer scaled points,
  after removing the fixture's known translation from the resolved labels.
- The real dvips/Ghostscript PDF independently supplies glyph origins, font
  sizes, rule edges, path vertices, stroke widths, colors and paint order.
  Coordinate differences may be at most 0.02 bp, an explicit allowance for
  the pinned 8000 dpi driver's rounding. This is not pixel equality.
  The comparison explicitly passes `-t letter` to dvips, matching the source
  article's default 612 by 792 bp paper. The original driver's configured
  A4 default would otherwise select different media and introduce a separate
  page-origin offset when Ghostscript rounds its MediaBox. The actual argv
  and observed MediaBox values are frozen and reported.
- HTML's embedded PageDocument is checked against JSON. The shared renderer
  is executed through `prerender.mjs`, and the SVG glyph positions, rules,
  paths, widths, colors and paint order must match Page IR exactly.
- Optional Native/Wasm document and auxiliary equality is checked. The
  exported DVI is decoded in sp, then printed with the same dvips setup to
  compare ink and geometry independently. The translated example is also
  printed at 137% with dvips offsets of 0.25 and 0.125 inches.

The fixtures use the `latex` profile for the original-driver comparison.
The existing standard-profile PGF bridge is not evidence that direct
pdfTeX paints raw dvips commands. Raw `ps: 0 setgray` and the finite binary
`setrgbcolor` special remain inactive in that profile, including inside a
PGF text box. A logical color push still supplies its explicit ink. Direct-PDF PGF rendering,
fresh WebKit PDF, arbitrary PostScript and complete TikZ support are outside
this comparison.

The original format embeds its profile path. Run with the profile mounted
read-only at `/tmp/baren-reference/039/profile`, using the `bwrap` command in
the [raw-black fixture notes](../postscript-black/README.md), and substitute
`Tools/verify_pgf_text_box.py` for its script. The same `--cli`,
`--texmf-dist`, `--driver-dist`, optional `--wasm` and `--keep` arguments
apply. PyMuPDF, Node, dvips and Ghostscript are required. Missing original
dependencies or changed frozen hashes are failures.
