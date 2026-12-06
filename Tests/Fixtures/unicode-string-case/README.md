# Unicode string case reference inputs

These fixtures target Unicode 16.0.0 as used by expl3 2025-01-18. `basic.tex` has 31 representative trace lines. `all-bmp.tex` groups 2,417 candidate Basic Multilingual Plane code points into chunks of 32 and captures 228 trace lines, covering 7,251 conversions across three operations.

Expected values are byte-by-byte observations of strings produced by real pdfTeX/LaTeX, not values regenerated from Baren's conversion table. They cover non-expanding `n` forms, variable-reading `V` forms, multi-character mappings, excluded language-dependent rules, preserved combining characters, Unicode 16 additions, and the referenced version's Cherokee behavior.

Non-BMP input, malformed UTF-8, and non-ASCII pTeX/upTeX conversion remain separate unsupported boundaries. See [Unicode provenance and generation](../../../Notices/Unicode/README.md) for the original data, license, and generator.
