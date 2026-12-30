# Baren Figure Outlines

Baren contributors maintain this renamed outline subset for PDF vector
figures. The regenerated data is in `Sources/BarenCore/PDFVectorFontData.swift`.
The glyphs are rendered as cubic paths in a drawing. They do not replace
the main document fonts or consult fonts installed on the reader's system.

The outline sources are TeX Gyre Heros 2.609 (Regular, Bold, Italic, and Bold
Italic) and TeX Gyre Termes Regular 2.004 by Bogusław Jackowski and Janusz M. Nowacki. The
[GUST Font License](PSNFSS-Times/GUST-FONT-LICENSE.txt) and
[LPPL](LPPL-1.3c.tex) apply. See the [Heros archive and notices](PSNFSS-Helvetica/README.md),
[Termes manifest](PSNFSS-Times/MANIFEST-TeX-Gyre-Termes.txt) and
[Termes distribution](https://www.gust.org.pl/projects/e-foundry/tex-gyre/termes).
The original names in the input PDF identify its requested Base 14 faces.

- The Helvetica and Times-Roman subsets use the printable 7-bit range
  of the verified WinAnsi-based encoding, including quotesingle at 39,
  minus at 45 and quoteleft at 96. The generator checks all advances
  against the corresponding glyph names in phvr8a.afm, phvb8a.afm,
  phvro8a.afm, phvbo8a.afm and ptmr8a.afm. The two italic designs
  supply the oblique and bold oblique Helvetica faces.
- For Symbol the generator looks up slot assignments and numeric advances
  in the local TeX Live `psyr.afm` (Adobe Symbol 001.007, copyright 1985,
  1987, 1989 and 1990 Adobe Systems Incorporated). Only supported slots
  with corresponding Termes outlines are emitted. The horizontal scale
  uses the requested advance divided by the Termes design width.
- For ZapfDingbats, Baren draws its own circle, square, upward triangle,
  downward triangle and diamond as paths. It also supports a space.
  Slot assignments, bounding boxes and advances are checked against
  the local TeX Live `pzdr.afm` metrics (Adobe Systems Incorporated).
  No ZapfDingbats outlines or font files are distributed.
- Glyph contours may differ
  from those chosen by another PDF viewer for the same unembedded fonts.
  Missing slots produce an explicit unsupported input error.

Regenerate with Python 3, FontTools 4.69.1 and the TeX Live distribution
containing the sources whose SHA-256 values are in the generator.

```sh
python3 Tools/build_pdf_vector_fonts.py "$(kpsewhich -var-value=TEXMFDIST)"
python3 Tools/build_pdf_vector_fonts.py "$(kpsewhich -var-value=TEXMFDIST)" --check
```
