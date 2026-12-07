# Vertical `unskip` with no glue at the tail

In vertical mode, `unskip` leaves a list whose last node is not glue unchanged. This includes an empty list and a list ending in a paragraph box, rule, kern, penalty, mark or deferred write. The compiler keeps the existing page geometry and previous depth; it neither clears the vertical list nor searches backward for an earlier glue node.

An empty paragraph contributes an implicit paragraph skip to the page builder. The original engine rejects a later removal even when the exposed `lastskip` is zero. Baren keeps that history separately from the visible skip value until a box or another non-glue contribution becomes the tail. A page break ends in a penalty and clears this state even when no physical page is emitted.

The implementation tests the observed vertical tail, including zero-width and already discarded top glue. An observed glue node still reports the existing unsupported-removal diagnostic. The separate internal-vertical-box implementation continues to remove a terminal glue node from its own node list; horizontal removal and explicit-output-list restrictions are unchanged.

The independent inputs record original pdfTeX observations using the pinned LaTeX 2024-11-01 and l3kernel 2025-01-18 sources. They compare traces and physical DVI output for preamble length assignment, page transitions, saved aliases, assignment callbacks, nested groups and previous depth, non-glue tails and the existing horizontal/internal-vertical paths. Inputs requiring actual outer vertical glue removal are recorded as original-valid unsupported cases, including zero and stretch-only glue. A successful no-op does not establish general vertical glue removal or arbitrary output routine support.

The frozen suite contains 39 inputs: 27 successful physical comparisons, seven original-valid unsupported removals or output callbacks, and five inputs rejected by the original engine after glue has moved to the page builder. The zero-paragraph-skip case saves `lastskip` to a register before terminal output so write-expansion state cannot hide the observed value.
