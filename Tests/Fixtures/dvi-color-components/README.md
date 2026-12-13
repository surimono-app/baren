# Ordinary DVI RGB and gray components

These finite inputs preserve fractional `color` specials through glyphs, rules,
saved boxes, page boundaries and the PGF driver. The frozen expectations come
from the original pdfTeX, dvips and Ghostscript executables. No Baren output was
used to produce them.

There are 18 supported-input probes and one explicit product boundary.
`stack-set.tex` is the boundary: the original dvips warns when a global color
assignment occurs inside pushed local colors, discards the local color history,
and keeps the new global color on later pops. Baren rejects this combination
with a specific diagnostic. The original successful warning recovery is kept
in the fixture; it is not reclassified as an original-engine rejection.

## Independent observations

`expected.json` pins the source files, original dependencies, driver prologs,
executables, format, PDF observer version and instrumented paint observer.

- The original DVI supplies glyph and rule positions in integer scaled points.
- A normal dvips/Ghostscript run supplies physical PDF geometry, colors and order.
- A separate Ghostscript run observes `currentrgbcolor` immediately before each
  original text/path paint operator. It then calls the original operator with
  its original operands. Its count and text/path order must match the normal
  PDF observation. This records binary32 values before PDF color conversion.
- Scalar Ghostscript observations independently check the finite decimal inputs.
- The four `xcolor` package inputs also retain an original direct-PDF control.
  Raw DVI-only specials are not treated as equivalent direct-PDF operations.

The original PGF `pgfo` calls `@beginspecial`. Its fixed `normalscale` procedure
sets black. A new raw PGF canvas therefore starts black even when ordinary
surrounding text has a fractional color. Closing the canvas restores its entry
color. A standard PGF package may explicitly apply the surrounding color after
opening its canvas. `pgf-inherit.tex` checks this entry reset and restoration;
`xcolor-pgf.tex` checks the separate package path.
`raw-blue-pgf-entry.tex` independently checks red outer text, a raw blue
assignment, a black PGF path, and blue text restored after the canvas closes.

In `raw-decimal.tex`, a raw green channel of 0.5 changes the ink while a
logical color is pushed. A box supplies three more decimal channels twice.
A pop returns to the logical ink, and a page break clears the raw ink.
The final green channel, `.99999999`, rounds to 1 in binary32.
The direct PDF control records the behavior of the original PDF driver
separately from the dvips paint trace.

The original ordinary `color rgb` assignment requires an empty local color
stack. The warning recovery outside that precondition is documented in the
[official Dvips color-special specification](https://tug.ctan.org/systems/doc/dvips/dvips.html#Color-specials).
The existing explicit empty-pop product boundary is retained.

`fractional-folio.tex` and `fractional-headings.tex` use the real `xcolor`
package with a fractional default page-style color and red body text. Their
body, folio and heading groups separately require nominal RGB equality and
zero-scaled-point original DVI placement. The heading fixture also pins the
slanted Computer Modern font used by the original class.

`whatsit-prefix-carry.tex` chooses an earlier page break while only precise
set/push color events and a deferred write remain. The next page must keep both
precise colors, restore the global color on pop, and execute the retained write
exactly once. This specifically checks the reconstruction of a carried prefix.

## Separate acceptance gates

`Tools/verify_dvi_color_components.py` checks nominal components, exact original
DVI placement, geometry within 0.02 bp, the compatible packed field, embedded
HTML JSON, static SVG, and the optional full Native/Wasm document and auxiliary
result. The frozen `dviExportExpected` flag selects the ordinary color
observer for the original non-vector set. The other six cases now check the
exported paths, text, rules and paint order with `Tools/dvi_paths.py`.

The physical PDF gate additionally requires exact observed RGB equality. PDF
color quantization, DeviceGray conversion, and the original named CMYK black
can differ from nominal RGB. Those measured differences remain failures of the
separate physical gate. No tolerance is added to make color values pass.

Packed values are the nearest 8-bit projection of the retained binary32 value.
For example, decimal `0.7` becomes binary32 `0.699999988079071`, whose packed
channel is 178. Its prior direct-Double projection was 179. The packed JSON field
remains available; preserving its field format does not imply every previous
rounded channel is unchanged.

## Reproduction

Mount the fixed profile read-only at `/tmp/baren-reference/039/profile` in an
isolated mount namespace. Put the source, compiler candidate and evidence output
outside `/tmp`. Use the pinned Node runtime. Then run:

```sh
python3 Tools/verify_dvi_color_components.py \
  --cli /path/to/candidate/distribution/linux-x86_64/baren \
  --wasm /path/to/candidate/distribution/baren.wasm \
  --texmf-dist /tmp/baren-reference/039/profile \
  --driver-dist /path/to/environment/runtime/texmf-dist \
  --keep /path/to/new-evidence-directory
```

`allChecksPass` is false while any physical-PDF condition remains unmet, even
when all representation checks and explicit boundary diagnostics pass. Report
those results separately.
