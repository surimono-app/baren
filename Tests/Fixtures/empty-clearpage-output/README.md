# Empty clear-page output callbacks

These fixed inputs observe the final output entry created by `clearpage` on an otherwise empty page. The reference engine is the pinned pdfTeX/LaTeX format identified in `expected.json`. The inputs retain their original `article` class for public CLI comparisons.

The observations cover the output group, mode, box 255, page dimensions, penalty, dead-cycle counter, local/global assignments, `everyvbox` and assignment callbacks, repeated calls, saved kernel output delegation, current helper lookup, output-register shadowing, delayed writes, prior stream and saved-position operations, and column changes. `11-lineno-load.tex` also loads the unchanged `lineno` package from the reference profile, then restores the saved kernel output before painting the final page. It is a load-only callback test, not a claim of line-numbered paragraph compatibility.

`EmptyClearPageOutputTests` exercises the first ten inputs and the five prior-operation inputs with a small stock-class initialization. `Tools/verify_empty_clearpage_output.py` compares the sixteen successful original inputs and seven explicit boundaries with the reference DVI, their state traces, and optional Native/Wasm output equality. The older four custom empty-page inputs in `clearpage-depth` keep their original expectations and now exercise the implemented callback.

Returned page-building material, painted `everyvbox` material, nonempty custom pages, pending float queues, and blank custom verso output remain explicit boundaries. The existing custom-output box-consumption and dead-cycle checks still apply. The native standard clear-page adapter also diagnoses changes to helpers whose execution it would otherwise omit.
