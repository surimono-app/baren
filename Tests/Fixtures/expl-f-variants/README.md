# Expl3 f argument variants

These inputs record original pdfTeX observations with LaTeX 2024-11-01 patch level 2 and l3kernel 2025-01-18. Input hashes, DVI-mode exit statuses, traces, and error lines are frozen in `expected.json`. Separate original DVI and PDF runs produced the same traces and exit statuses. PDF errors may also include the engine's standard fatal-output trailer.

The fixtures distinguish front expansion from full expansion: a head macro, protected macro, or conditional may expand until the first unexpandable token or space stops the scan. The remaining tokens, groups, paragraph tokens, and literal parameter characters are retained. They also cover current bases, saved variants, current adapters and f continuations, protection inside an expanded definition, mixed `c/e/o/x/V/f` arguments, and assignment scope at invocation.

The standard format already defines its short f adapters. A new adapter captures one expansion of the current `exp_not:<type>` helper at generation; later helper redefinition does not replace that captured token sequence. The tests distinguish those stages, including current `use:x`, the saved-name `tex_expanded:D` token, and changed macro or primitive protection helpers.

A protected function token in an `edef` does not automatically protect all following argument tokens: the original rejects an undefined tail in that situation. Those original errors remain separate from original-valid implementation boundaries. Conversion of the ninth argument and generation under nonzero `globaldefs` or a pending assignment callback remain explicit boundaries. These fixtures do not claim complete package or manuscript support.
