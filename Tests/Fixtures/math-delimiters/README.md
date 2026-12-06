# Radical and extensible-delimiter references

`reference.tex` uses fixed 10 pt Computer Modern fonts and standard LaTeX math settings. Each expression is placed in an independent horizontal box and emitted on one DVI page without headers or surrounding text.

The small specimen uses the natural dimensions of italic `x`. The medium specimen adds an invisible, zero-width rule with height 14 pt and depth 5 pt; the large specimen uses height 47 pt and depth 23 pt. The inputs distinguish single glyphs, next-larger glyphs, and assembled extensible recipes.

| Delimiter | Small | Medium | Large |
| --- | --- | --- | --- |
| Radical | One cmsy10 glyph | One cmex10 glyph | Ten cmex10 pieces plus a separate overbar |
| Parentheses | One glyph on each side | One glyph on each side | Ten pieces on each side |
| Braces | One glyph on each side | One glyph on each side | Nineteen pieces on each side, with balanced repeats around the middle |
| Left floor / right ceiling | — | — | Twelve pieces on each side |

The indexed radicals compare `sqrt[3]{x}` and `root 3\of{x}`. The Swift delimiter tests preserve independent pdfTeX observations of box width, height, depth, recipe pieces, and rules. Positions use integer scaled points; glyph vertical positions are baselines, while rule vertical positions are top edges. Input glyphs and expected dimensions must remain fixed when changing the compositor.
