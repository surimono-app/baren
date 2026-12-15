# Character widths from physical TFM selectors

These one-page inputs use the stock LaTeX article class in DVI mode.
Run the original pdfTeX LaTeX format without a font override, compare
the FW: lines against FontCharacterWidthTests, then compare physical
output with compare_tex_document.py using computer-modern and latex.

- 01 treats the width as an internal dimension, including missing slots.
- 02 uses a width to set the minipage (2031620sp) and another for a
  kern. The two cmr9 A origins are 909122sp apart; the captured outer
  selector remains cmr10.
- 03 distinguishes a primitive alias from a frozen font selector.
- 04 inspects family registers before and after math initialization.
- 05 uses T1 Times widths, scaled arithmetic and the measured TX ring.
- 06 covers a large scale, glue, character codes and a frozen dimension.

The historical etex-inventory unsupported-fontcharwd case predates this
stock eight-bit implementation. It does not enable widths for Japanese
or bundled profiles. Unmeasured TX symbols are not missing characters.
The PDF-compatible profiles' text and math catalogs parse complete TFM
character directories. Shared physical faces read the same original
metric bytes. The independent TX ring measurement is the only partial
TFM in this profile; see Notices/TX-text-ring.md for its verified slot
range. A present zero-width glyph, such as cmsy10 slot 54, is not absent.

The lightweight Swift trace tests use a small class that selects the same
initial 10pt OT1 face. The minipage test and external physical comparator
use the actual pinned article class, including its math initialization.
The latter compares unchanged inputs, original traces and glyph advances
and positions; a trace match alone does not establish physical parity.

Baren currently reports fontcharwd undefined in Japanese engine and
bundled-font profiles. This is a known difference from e-pTeX/e-upTeX,
not a statement about the originals. The other e-TeX character dimension
primitives (fontcharht, fontchardp and fontcharic) are not implemented by
this slice. No protrusion, expansion or margin placement is implied.
