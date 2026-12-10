# Reference observations for box packing badness

This family fixes the original observations for `\badness`, the result of the
last actual horizontal or vertical box pack. The compiler implements a finite
subset covering eight inputs. `custom-output.tex` and `standard-head.tex`
remain original-valid unsupported inputs; this subset does not complete the broader box-packing or
multicol ticket.

The blocked operation is multicol's comparison of the badness of a newly
packed column with `\c@columnbadness`. Returning a constant or retaining the
value from an earlier box can choose a different balancing result.

| Input | Observable behavior |
| --- | --- |
| `horizontal.tex` | Natural, fixed, empty and nonempty hboxes; finite stretch/shrink, infinite glue and overfull packing. |
| `vertical.tex` | The corresponding vertical packing values. |
| `signed-orders.tex` | Signed coefficients and cancellation at a higher glue order. |
| `top-depth.tex` | Badness before vtop reference-point adjustment and with a limited final depth. |
| `scope-copy.tex` | Nonlocal state across groups, unchanged values after copy/take, void splitting and a primitive alias. |
| `split-order.tex` | The returned split head determines the final value, after the remainder has been repacked. |
| `paragraph.tex` | The final actual line pack, including finite glue and an overfull line. |
| `custom-output.tex` | Unsupported default-backend boundary: page packaging, packing inside output, and resuming later lines of the same paragraph. |
| `adjustment-and-nesting.tex` | The natural vpack performed by vadjust and the order of nested hbox packing. |
| `standard-head.tex` | Unsupported boundary: observations in standard output fields and deferred writes at physical shipout. |

Trace lines start with `BAREN-PACK-BAD:`. Each input leaves physical output so
that acceptance compares its DVI structure and coordinates as well as its
numeric trace. `expected.json` preserves the original DVI observations and
pins the executable, format, source and metric hashes. `expected-pdf.json`
independently fixes the PDF driver's numeric traces with the same inputs and
reference format. Neither reference file alone grants candidate acceptance.

The verification helper runs both original drivers. Both compiler entry
profiles, `latex` and `pdflatex`, retain the existing DVI macro-execution
contract: `\pdfoutput` is zero, and native PDF rendering does not enable the
true PDF backend. A separate, unchanged-input probe reads that value in Native
and Wasm and requires zero, while the original DVI and true-PDF probes require
zero and a positive value respectively. The pinned PDF runtime currently
reports 2; the raw value is retained instead of assuming that PDF mode must
be represented by 1.

Candidate traces are therefore compared with the frozen DVI observation in
both entry profiles. Physical structure must match the unchanged DVI oracle at
0 sp, and the complete Native and Wasm document and auxiliary results must
agree. The `latex` profile also reexports DVI and compares it independently.
The report retains a separate raw comparison with the true-PDF trace for
accepted inputs, and the original DVI/PDF trace difference for the unsupported
custom-output input. Passing this family grants neither
true-PDF execution acceptance nor direct-PDF physical acceptance.

## Observed order across output

The frozen `custom-output.tex` trace records the following values:

| Observation | Value |
| --- | --- |
| First output entry | 10000 |
| Explicit vbox inside that output | 12 |
| Continuation after the paragraph | 10000 |
| Next output entry | 0 |
| Explicit vbox inside that output | 12 |
| Continuation after newpage | 12 |

The first continuation does not simply retain the last explicit vbox value.
The DVI backend's first-page special enters LaTeX's background-box wrapper. It
unpacks the actual vertical children, prepends a zero-size background hbox, and
appends a zero kern inside a new vbox with the original total height. Repacking
that list is underfull in this input. The implementation calculates this pack
from its actual vertical nodes when the backend or first-page declaration has
actually been initialized; it does not substitute a constant for shipout.
The independently frozen PDF-driver trace retains 12 after that paragraph:
its first-page hook adds no backend special and does not create this wrapper.
This is the only trace difference between the two driver references in this
ten-input family.

The current compact format leaves its default backend-loading macro empty.
A plain external class therefore does not load the DVI backend unless package
code initializes it. The original `custom-output.tex` reaches that missing
first-page wrapper, so reading badness there is explicitly unsupported. The
compiler does not return the preceding explicit box's value of 12. A later
actual supported pack restores a known value. Tests separately exercise the
real loaded backend and an explicitly registered first-page declaration; those
tests do not count the unchanged input as supported. Initializing the default
backend, preserving its hook order and dependencies, and accepting all ten
original inputs remain functional completion conditions.
The same reference file records split-head badness 12, split-remainder badness
1000000, and preservation of 1000000 when the now-void register is split again.

## Source contract

The upstream algorithm was inspected at TeX-Live source commit
[`47e9c9cf1a2342e8e60d80bbcfdd1c21fe79cbcb`](https://github.com/TeX-Live/texlive-source/blob/47e9c9cf1a2342e8e60d80bbcfdd1c21fe79cbcb/texk/web2c/tex.web).
Its `hpack`, `vpackage`, `vsplit`, `post_line_break`, `insert_group` and
`output_group` operations define the order of observations. In particular,
vadjust does perform a temporary natural vpack; returning from an output group
does not package the returned contribution list as another vbox.

The observation belongs to a compilation job and survives local groups. Box
copy, box removal, void splitting and internal render measurements preserve it.
Successful real packing in a child engine used for an output field commits its
observation to its parent; unrelated jobs share no mutable observation.

Natural null boxes, completed float/column-heading vboxes, LaTeX measurement
commands and the NFSS strut-box update also perform real packs. Their updates
follow pending real box endings, while paragraph line packaging precedes the
page-builder callbacks that consume those lines.

Standard physical output, unmodeled math/alignment packaging and first-page
wrapping of a horizontal shipout remain explicit observation boundaries.
Reading `\badness` at such a boundary fails with its context, rather than
returning an unrelated earlier value. A later supported real pack supplies a
new observation. Extending these contexts requires their actual packing order,
not a relaxation of the original traces or physical comparison.
