# Finite primitive alignment spans

These inputs compare ordinary `span`, `omit`, and the original standard `multispan`/`multicolumn` helpers with the pinned pdfTeX/LaTeX2e 2024-11-01 patch level 2 format. The source and input hashes, traces, and exit codes are frozen in `expected.json`.

A span runs the previous column's suffix and the next column's prefix inside the same entry group. Omitted templates do not run. The complete entry supplies a width constraint over its columns. Resolution preserves negative residual widths and removes the following tabskip only for a column that has no individual or ending-span width. The packed material uses the whole spanned width while the first box retains its first-column width; empty following boxes preserve the ordinary row node structure.

The 15 original-valid cases cover ordinary and omitted spans, overlapping constraints, unmeasured columns, positive/negative tabskip, stretch and shrink with fractional dimensions, local state and aftergroup, saved aliases, nested alignments, row-node inspection, standard multicolumn with rules and a paragraph column, and deferred writes through stored copies and discarded boxes. Three invalid templates remain errors. Two additional original-valid inputs exceed Baren's bounded per-column or spanned-box dimension range even though cancellation keeps the total width within range; both remain explicit diagnostics. The verifier compares all DVI glyph/rule origins with zero tolerance and full Native/Wasm document and auxiliary data.

This scope covers primitive alignments inside vertical boxes. Outer direct alignment and longtable pagination remain separate acceptance conditions. The earlier original-valid outer-alignment boundary inputs are retained in `array-preamble/negative`.

```sh
python3 Tools/verify_alignment_span.py \
  --cli /path/to/baren \
  --wasm /path/to/baren.wasm \
  --texmf-dist /path/to/pinned/texmf-dist \
  --keep /path/to/new-evidence
```
