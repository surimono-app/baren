# Standard physical pages from a custom output routine

A custom output routine can consume box 255 with `@makecol`, place the current
`@outputbox` in the document's standard physical frame, and resume after
`@outputpage`. The physical page includes the existing supported running
material, standard shipout hooks, delayed operations and page-counter step.
The wrapper surrounding the native page action is executed only once.

The detached frame retains paper, text origin, two-sided margins, Reader
geometry and page-style state. It does not retain the suspended provisional
page or its contribution list. Replacing the output box therefore replaces
its actual painted body and stored writes; a void output box contributes no
body writes. Copies execute independent delayed writes at each physical
shipout. The page counter advances once for each standard page, while raw
shipout preserves its existing counter behavior.

## Fixed comparisons

`expected.json` records independent original-engine traces and DVI data,
including the exact input, executable, format, source-profile and font-metric
identities. The original engine observations are not generated from Baren.

The inputs cover an ordinary paragraph and typed box in the article frame,
replaced, horizontal and void output boxes, two standard pages in one custom
cycle, two separate output cycles, wrapper and hook scopes, a local caller,
headings, different first/bottom and numbered marks, two-sided margins,
one-shot page styles across two pages and two cycles, and mixed raw/standard
pages. Rejected cases preserve the original
engine's success or rejection as a separate classification.

`Tools/verify_native_custom_standard_output.py` compares paper, glyph and rule
positions, painting order and the complete trace. The `latex` profile also
compares actual exported DVI at zero sp difference. `--wasm` requires equality
of the full document and auxiliary data, and complete diagnostic equality for
explicitly unsupported input. The `pdflatex` profile has its own observations;
this family does not grant direct-PDF physical precision acceptance.

`NativeCustomStandardOutputTests` exercises the behavior with a minimal class
probe. The pinned original family uses the actual `article.cls`; those checks
remain distinct. Separate Reader checks retain A6/A5 paper, 80/137/200 percent
text scales and four independent fractional-millimetre margins.

## Explicit boundaries

The connection requires a single unframed native column and ordinary
assignment scope. It rejects unsupported local physical-frame or page-style
changes (including one-shot styles inside a measured box), changed omitted
drawing commands, legacy running-mark footers, recursive output, invalid depth,
and unsupported box callbacks. Existing validators still govern fonts,
paragraph resets, running material and shipout-hook effects. An unsupported
change must not silently reuse an earlier frame snapshot.
The finite connection checks stock drawing controls, the kernel `normalcolor`
and original physical-frame register bindings, even when a document changes
them before entering its output routine. Replacements supplied by a color or
page-layout package require their own supported contract.
Supported shipout hooks are registered before the custom routine runs.
Hook registration commands inside its packed output program remain outside
the existing command contract.

Returned boxes, glue and penalties use the contribution-list reentry covered
by `native-returned-output`; the original returned-material input here retains
its original trace and receives a complete DVI comparison. Float and footnote
ownership are unchanged. Passing this
finite family does not complete `longtable`, `multicol`, a full manuscript or
Phase A. See `DESIGN.md` for the material ownership and caller continuation.
