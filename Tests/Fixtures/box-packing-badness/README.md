# Reference observations for box packing badness

This is a reference-only fixture family for the next `\badness` implementation.
The compiler still rejects this primitive. These files and their original
observations do not grant compiler acceptance or complete the multicol ticket.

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
| `custom-output.tex` | Page packaging, packing inside output, and resuming later lines of the same paragraph. |
| `adjustment-and-nesting.tex` | The natural vpack performed by vadjust and the order of nested hbox packing. |
| `standard-head.tex` | Observations in standard output fields and deferred writes at physical shipout. |

Trace lines start with `BAREN-PACK-BAD:`. Each input leaves physical output so
that later acceptance can compare its DVI structure and coordinates as well as
its numeric trace. The reference executable, format, source and metric hashes
must be pinned in `expected.json`; that file records observations rather than
asserting that any candidate passes them.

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
Before implementing this family, identify the intervening packing in the
pinned LaTeX shipout path. The observation stays fixed while that work is open.
The same reference file records split-head badness 12, split-remainder badness
1000000, and preservation of 1000000 when the now-void register is split again.

## Source contract

The upstream algorithm was inspected at TeX-Live source commit
[`47e9c9cf1a2342e8e60d80bbcfdd1c21fe79cbcb`](https://github.com/TeX-Live/texlive-source/blob/47e9c9cf1a2342e8e60d80bbcfdd1c21fe79cbcb/texk/web2c/tex.web).
Its `hpack`, `vpackage`, `vsplit`, `post_line_break`, `insert_group` and
`output_group` operations define the order of observations. In particular,
vadjust does perform a temporary natural vpack; returning from an output group
does not package the returned contribution list as another vbox.

An implementation must distinguish actual TeX packaging from internal render
measurements. It must also preserve the global observation through local
groups and through any child engine used to execute a real output field.
Untracked contexts must remain explicit boundaries instead of returning a
stale value.
