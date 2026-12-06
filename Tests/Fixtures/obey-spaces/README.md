# Ordinary active spaces

These author-owned inputs were observed with the original pdfTeX engine for
Baren 0.41.0. `expected.json` freezes each input, the original source identities,
and the DVI-mode exit status, trace and semantic errors. Independently observed
PDF-mode runs had the same exit status and traces; pdfTeX appends a PDF-specific
fatal-output summary to its rejected-input diagnostics.

The 27 inputs include 25 original-valid cases and two original-rejected cases.
They exercise the public robust `obeyspaces` command, its hidden command,
initial and current `obeyedspace` meanings, saved meanings versus saved active
tokens, grouping and assignment order. The physical comparisons include
repeated spaces, paragraph breaks, control-word boundaries, line endings,
comments, tabs and sentence-space factors.

The `tabu-saved-space-pattern.tex` input reproduces the small active-space
capture pattern used by the pinned `tabu.sty`. It does not load the complete
package or prove that a table or manuscript is supported.

`ObeySpacesTests` substitutes a minimal class only for its in-process trace
checks. `Tools/verify_obey_spaces.py` compares the unmodified article-class
inputs against the original DVI output and optionally the WebAssembly document
and auxiliary output. The original observations are new 0.41 measurements,
not recovered 0.40 raw results.
