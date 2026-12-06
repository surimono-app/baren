# PDF Unicode generation parameter

These 14 authored inputs freeze the original pdfTeX PDF-mode behavior of
`\pdfgentounicode` with the explicit registration `A` → `03A9` (Omega).
`expected.json` records the engine, format, original font and source hashes,
trace, final parameter value, page count, ToUnicode presence, and extracted text.
No generated PDF or engine log is required in the fixture directory.

The final value controls the font's ToUnicode map. Values `1` and `2` generate
the map; values `0` and `-1` do not. Changing the value after a page has shipped
changes that page's final font map as well. Group restoration and two-page
cases distinguish this behavior from a parameter sampled at each shipout.

The originals were run with `pdftex -fmt=pdflatex -output-format=pdf`, shell
execution disabled, and the original `cm.map` and CMR10 Type 1 font. The source
was copied to `main.tex` in a new directory for each run. Date-dependent output
was fixed with `SOURCE_DATE_EPOCH=1735689600` and `FORCE_SOURCE_DATE=1`.

Text extraction without ToUnicode may use another font table. An observed `A`
in that case does not mean that the explicit Unicode registration was applied,
nor that every PDF reader will recover the same text. These are reference
observations, separate from validation of a new WebKit print operation.

## Portable companions

The original 14 inputs above call `pdfmapfile` directly and are PDF-mode-only
reference probes. They are retained unchanged. `portable/` contains 14 separately
authored companions that run that font-map command only when `pdfoutput` is
positive. Both original PDF and DVI engines have accepted every companion;
`portable-expected.json` freezes their distinct source hashes. Their PDF traces,
page counts, ToUnicode maps, and extracted text match the original PDF-only
observations. The companion set is used for unchanged-source native/Wasm and
physical DVI comparisons by `Tools/verify_pdf_unicode_generation.py`.
