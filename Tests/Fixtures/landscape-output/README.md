# Landscape output-column oracle

These small inputs record the original `lscape` package's live output helpers.
Each input is compiled in both pdfTeX DVI mode (`dvips.def`) and direct PDF mode
(`pdftex.def`). `trace.tex` wraps the real helpers without replacing their work.
The frozen record includes the input hashes, 77 observed dependency hashes, the
pdfTeX executable hash, PDF observer versions, helper call order and box dimensions.
The group level is expanded before `typeout` enters its own reporting group. DVI glyph origins,
quarter turns, rules and paint order are recorded as integer scaled points.
Direct PDF glyph origins, directions, media boxes and rules are recorded
separately; PDF coordinates are not a substitute for the DVI integer contract.

| Input | Observed pages | Purpose |
| --- | ---: | --- |
| `body-rule.tex` | 1 | Body and three rules rotate; the folio keeps its normal axes. |
| `empty.tex` | 0 | The empty float helper still invokes rotation on a void box. |
| `page-switch.tex` | 3 | Normal pages before and after a landscape page retain their axes. |
| `multiple-pages.tex` | 2 | Both landscape body pages rotate independently. |
| `float-page.tex` | 1 | A float-only column goes through the float helper and rotation. |
| `saved-box.tex` | 2 | Two saved-box copies rotate with the body; later reuse outside the environment does not. |
| `split-reuse.tex` | 2 | A split box and its remainder rotate in the body and retain their material on later unrotated reuse. |

The original `@makecol` produces a real 550 pt wide, 345 pt high vertical box
for the ordinary landscape page. `LS@rot` changes it to 345 pt wide and 550 pt
high. Its depth is zero. After shipping, an empty `@makefcolumn` leaves the
output box void; the following `LS@rot` converts it to a real vertical box
whose width, height and depth are all zero. The empty environment also makes
this distinction observable without producing a page.

Body baselines point upwards (`[0, -1]` in PDF coordinates), while page numbers
remain rightward (`[1, 0]`). The PDF pages have `/Rotate` equal to zero. This
package rotates the output-column contents rather than the physical medium.

Run the independent observation check with:

```sh
python3 Tools/observe_landscape_output.py --texmf-dist /path/to/reference/profile
```

The frozen observation uses pdfTeX 1.40.26 from TeX Live 2025/dev/Debian, PyMuPDF 1.26.6
and pypdf 6.21.4; the executable and source hashes are in `expected.json`. `--keep` retains generated
reference output in a fresh directory. A successful report establishes that
the original observations still match their fixed inputs and dependencies;
it does not claim Baren landscape support or Native/Wasm agreement.

Baren currently diagnoses a changed `@makecol` at native column output. This
also covers ordinary page breaks and output-entry callbacks that change the
helper. Previously, a document could restore the helper before its final
`clearpage` and obtain apparently successful pages while its custom column
transformation had never executed. Restoring the original meaning before any
column is produced remains valid.

Completing landscape support requires passing the packed body to the live
output helper as real box material, preserving deferred writes, color and
drawing order, anchors and links. Running heads and the folio must be composed
after the transformed body. Baren's standard profile currently executes
`pdfoutput=0`; accepting a raw dvips rotation there would not establish the
direct-PDF driver semantics of the fixed landscape manuscript. Both remaining
conditions stay explicit rather than being counted as an accepted manuscript.
