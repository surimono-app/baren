# Saved positions at physical shipout

The saved-position primitives report the location of a nonpainting node when its physical page is shipped. Scanning or storing `\pdfsavepos` does not change either getter. A subsequent deferred write sees the most recent position earlier in the shipped list. `\pdflastxpos` and `\pdflastypos` are integer values, with the vertical coordinate measured upward from the physical output height. The values survive ordinary TeX groups and reset for each compilation job.

The frozen inputs cover copied and unboxed text/math material, math spacing and scripts, math-choice branches, bottom floats, footnotes, two columns, vertical-list depth and glue, page breaks, late page-height assignments, saved aliases, integer expressions, and write order. The verifier compiles each unchanged input with the pinned original LaTeX format in both pdfTeX DVI and PDF modes. It compares the position traces with `expected.json`, and independently compares original DVI drawing with Baren's DVI output. PDF-mode trace agreement is not a PDF rendering or PDF-byte comparison.

## Leaders

A leader remains a glue node. TeX removes a trailing leader glue at paragraph end; its unshipped content cannot update saved positions. The earlier paragraph-tail probe therefore did not distinguish write suppression from saved-position execution. Those cases are separate from `leaders-visible.tex`, which retains and paints its leader copies.

In a visible leader, the original engine suppresses stream writes, opens and closes, but executes each saved-position node. The getters therefore retain the position from the last physical occurrence. The visible-leader inputs also copy the packed material into text, math, footnotes and unboxed lists. These cases check that one saved node may occur repeatedly within a copied list, while each independent box copy has its own operation identity. Raw leader nodes remain available even when the original packing produced no tile: unboxing can realign and make them visible.

A vertical prefix carried past a page break remains pending until an actual box reaches the next page. Intervening glue is discarded before that box. A prefix containing only saved-position and write nodes does not produce an extra page at `\clearpage` or document end, and unshipped nodes do not execute.

## Coordinate conventions

The original engine scans `1in` as `4,736,286sp`. Baren's existing page representation and DVI writer use a driver inch rounded to `4,736,287sp`; saved TeX coordinates explicitly convert between those origins. This conversion changes no glyph, rule or page location.

The host's `ReaderPageLayout` supplies absolute physical margins and a text scale. Its saved positions follow the same final coordinate conversion and rounding as the rendered page. Swift tests compare them directly with the corresponding physical glyph coordinates across several scales. This application layout setting is separate from TeX's `\mag` primitive.

`whatsits-internal-vertical-box.tex` now compares direct saved-position nodes in a packed vertical list. Its input and frozen original observations are unchanged. Additional direct-vlist stream, copy and split cases are in `vertical-whatsits`.

## Explicit boundaries

The frozen corpus distinguishes the following original-valid unsupported inputs from accepted inputs:

- `media-zero.tex`: automatic output height derived from the shipped box;
- `unsupported-headings-positions.tex`: a running-head template containing a saved-position operation;
- `unsupported-magnification.tex`: the renderer's existing non-default physical `\mag` boundary.

`negative-global-prefix.tex` is rejected by both the original engine and Baren. `no-shipout.tex` and `only-vertical-node.tex` produce no physical pages and no original DVI/PDF file; the verifier checks empty output rather than calling it a DVI drawing comparison. Custom PDF driver origins, custom shipout/output routines, vertical leaders, and Japanese class/JFM output are not established by this corpus.

## Reproduction

Run from the repository root:

```sh
python3 Tools/verify_save_positions.py \
  --cli /path/to/baren \
  --texmf-dist /path/to/the-pinned-reference-profile \
  --keep /path/to/new-evidence
```

Add `--wasm /path/to/baren.wasm` to compare the portable compiler's document and auxiliary output with the supplied native compiler. The reference profile must contain the original sources identified in `expected.json`; changed source bytes are an error. The observations were frozen with pdfTeX 1.40.26 and the LaTeX 2024-11-01 format. The generated evidence includes original commands, recorder files, logs, traces, drawing comparisons and executable hashes.
