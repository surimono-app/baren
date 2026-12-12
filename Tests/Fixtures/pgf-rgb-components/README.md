# Fractional PGF RGB transport

PGF can set RGB components that cannot be represented as an eight-bit channel.
Previously Baren reduced every channel to an integer before constructing the
Page IR. A component of `0.5`, for example, became `128 / 255`. These inputs
exercise the original PostScript operands through paths, text, rules, saved
graphics states, copied and discarded boxes, nested pictures, and page changes.

The Page IR now optionally carries three finite components in `rgbComponents`
for paths and `fillRGBComponents` for glyphs and rules. The components represent
the PostScript operands as binary32 numbers, transported in JSON as doubles.
The existing packed RGB value remains their nearest eight-bit projection.
When that projection is exact, the optional field is absent. This keeps the
existing black and binary palette documents unchanged. Older consumers can
continue to use the packed field, with their existing precision limitation.

The renderer and classic DVI exporter validate agreement between both fields.
SVG percentages and DVI color specials use the precise components. Reader
layout changes, page offsets, and rotation preserve the values. Raw `ps:` RGB
specials retain their existing finite grammar; this work does not broaden it.

## Frozen observations

`expected.json` keeps two distinct expectations for every fixture:

- `observation` is measured from the pinned original pdfTeX DVI, dvips, and
  Ghostscript PDF, including unrounded RGB values, geometry, and paint order.
- `nominalPostScriptComponents` is the binary32 representation of the fixture's
  specified color operands. This is the transport contract, and is not a claim
  that the original PDF contains the same values.

| Input | Behavior exercised |
| --- | --- |
| `palette.tex` | Quarter fractions and nonexact binary decimal operands |
| `text-rule.tex` | One precise color shared by a path, glyph, and rule |
| `state.tex` | Saved color procedures and PostScript save/restore |
| `copy-discard.tex` | Repeated boxes and discarded paint effects |
| `nested.tex` | Child picture colors and exact parent restoration |
| `page-reset.tex` | Picture restoration and the next page's logical color |
| `near-colors.tex` | Distinct precise colors with the same packed projection |
| `small-reals.tex` | Small values and values close to zero, one, and one half |

The fixed Ghostscript PDF device additionally quantizes some colors. For
example, the operand `0.7` is observed as `0.6992189884185791` in the resulting
PDF. `near-colors.tex`, `palette.tex`, and `small-reals.tex` retain these physical
PDF differences as failed comparisons. No color tolerance, changed driver
flags, or eight-bit rounding is used to hide them.

`Tools/verify_pgf_rgb_components.py` reports the finite representation checks
separately from the original physical PDF gate. Its combined `allChecksPass`
remains false while any exact RGB or 0.02 bp geometry condition fails. The
representation result requires the frozen original replay, exact original DVI
placement, nominal component equality, HTML document equality, SVG component
preservation, and full Native/Wasm document and auxiliary equality when Wasm is
provided. PDF geometry is also reported independently so a color difference
does not hide its numerical result.

The DVI export observer checks nominal inks and the number of paths in the
frozen paint record, including the text-only case. DeviceGray color management,
general CMYK conversion, arbitrary PostScript and whole-manuscript physical PDF
acceptance remain separate requirements.
