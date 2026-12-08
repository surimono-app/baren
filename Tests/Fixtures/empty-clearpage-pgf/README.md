# PGF declarations in an empty clear-page output

These inputs place a parsed PGF object declaration on the contribution list before an empty custom `clearpage`. The callback returns, splits and copies, discards, or creates a declaration. A declaration is a dimensionless TeX whatsit; it must not become a box or change `prevdepth`, `vtop`, or `lastbox` behavior.

The pinned original pdfTeX observations in `expected.json` record every shipped declaration and fixed drawing special in physical order, together with the DVI origin of the final line probe. The copy case inserts a different definition between two copies. Original DVI contains the old, replacement, and old declaration in that order. The later copy must therefore win when the existing PGF driver collects shipped declarations.

The discard case deliberately uses the object after discarding its only declaration. TeX itself writes the drawing specials without interpreting them. Its DVI contains no object declaration; the typed Baren driver must report `Undefined PGF object pgf1`. This expected driver error is distinct from a TeX rejection or an unsupported valid object declaration.

`Tools/verify_empty_clearpage_pgf.py` compares original DVI node transport and ordinary glyph/rule geometry. It additionally checks one fixed native driver line at the original DVI origin, with exact integer-sp length and width, and can compare Native/Wasm documents. The 2 bp and 8 bp values are 131564 sp and 526254 sp after rounding; 4 bp is 263127 sp. This bounded check does not run a PostScript interpreter or assert complete PGF/PDF visual equivalence.

Only already parsed PGF object declarations are transferred through this interface. Pending drawing instructions and unsupported specials remain explicit diagnostics. The five inputs also have focused Swift tests, together with two tests retaining those boundaries.
