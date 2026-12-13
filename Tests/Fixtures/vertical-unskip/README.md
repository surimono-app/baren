# Removing glue from the outer vertical list

In vertical mode, `unskip` leaves a list whose last node is not glue unchanged. This includes an empty list and a list ending in a paragraph box, rule, kern, penalty, mark or deferred write. The compiler keeps the existing page geometry and previous depth; it neither clears the vertical list nor searches backward for an earlier glue node.

An empty paragraph contributes an implicit paragraph skip to the page builder. The original engine rejects a later removal even when the exposed `lastskip` is zero. Baren keeps that history separately from the visible skip value until a box or another non-glue contribution becomes the tail. A page break ends in a penalty and clears this state even when no physical page is emitted.

An ordinary vertical skip remains on the contribution list until the page builder runs. A following `unskip` removes one trailing skip, including zero, stretch-only and copied box glue. Earlier skips remain visible in order. Intervening register reads and an assignment to `prevdepth` do not contribute a node. Once material moves to the page builder, a request to remove observed glue still produces a diagnostic. Internal vertical boxes and horizontal lists retain their own removal rules.

The independent inputs record original pdfTeX observations using the pinned LaTeX 2024-11-01 and l3kernel 2025-01-18 sources. The frozen suite contains 39 inputs. It compares the traces and physical DVI output of 33 successful inputs, checks one unsupported output callback, and verifies that five inputs rejected by the original engine also stop in Baren. The zero-paragraph-skip case saves `lastskip` to a register before terminal output so write expansion cannot hide its value.
