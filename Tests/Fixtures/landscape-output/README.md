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

The native column adapter passes the packed body to the live output helper.
It supports the body, empty, page-switch, multiple-page, saved-box,
split-box and float-page cases. The class's initial column selection performs its clear
before later preamble wrappers take effect. The float-page case transfers the original
deferred vbox and executes the final void call after the float page ships.

The default Baren `pdflatex` profile selects DVI-mode macros and accepts
the typed rotations from their implicitly selected graphics driver. Its
page geometry and callback trace are checked against the DVI original.
Classic DVI export still requires the explicit `latex` profile. Select
`--latex-engine pdflatex --engine-profile pdftex` to exercise the direct
driver. The pinned format starts with `pdfoutput=1`. The original observation
above forces `-output-format=pdf`, for which pdfTeX reports `pdfoutput=2`.
Keep the two engine invocations and their complete traces distinct.

For a compiler comparison, run the following command. It checks the live
driver and trace against the corresponding unmodified TeX input, verifies
the integer page geometry against the DVI observations, and replays the
document or diagnostic with Wasm. The empty case has no DVI to re-export.
Expected stops are reported separately from completed documents.

```sh
python3 Tools/verify_graphics_drivers.py --cli /path/to/baren \
  --texmf-dist /path/to/reference/profile --wasm /path/to/baren.wasm
```
