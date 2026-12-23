# Full-width strips in two columns

The TeX command patterns in `StripColumnOutput.swift` are adapted
from Sigitas Tolušis's [cuted](https://ctan.org/pkg/cuted) 2.0,
2021-10-04. The reference `cuted.sty`, generated from `cuted.dtx`,
has SHA-256
`c5b36722c0e04a4257740233f0fed963a95c4b354fe00d0b4b2c3b737d54e5d5`.
The [sttools distribution](https://ctan.org/pkg/sttools) provides the
package sources and documentation.

Baren tokenizes the patterns to identify a supported output routine,
its two-column assembly and its special output branches. It uses its
own column builder for ordinary pages. At a supported strip, it
transfers the selected material and placeholder to the live TeX
special-output handler. This takes two passes between paragraphs and one
pass inside a paragraph or at the top of a column. For a strip in the
second column, Baren also returns the held first column and the spacing
discarded at the old break. The package computes the split and the strip
box. Baren places that box above the following column pair. If the strip
does not fit, the rest starts the next page. Little room below a strip
leaves empty columns, as in the original output. For the rest, Baren
combines the last step of the package's `\@outputdblcol` with the column
size update of the LaTeX kernel's `\@startcolumn`. See
[LaTeX-command-format.md](LaTeX-command-format.md).

Baren reports a diagnostic for a second strip on a page and for footnotes,
floats or a full-width title beside a strip. It also reports a second
column that would lose its last line, a first column that would print
again below a split strip, and code that reads the box of the first
column before a strip beside it.

The tests use the command patterns with a minimal class and can also
run the reference installation. Baren does not ship the generated
style file.

The original work is copyright 1997–2021 Sigitas Tolušis, UAB VTeX.
It is licensed under the LaTeX Project Public License 1.3 or later.
The Baren project maintains these adaptations under the
[LaTeX Project Public License 1.3c or later](LPPL-1.3c.tex).

## Final column balancing

Baren recognizes the live dispatch and helpers of
[flushend](https://ctan.org/pkg/flushend) 4.0 (2021-10-04).
The reference file generated from `flushend.dtx` has SHA-256
`b3529f122af87bc0e438c6e428bddc3bf8319a60c199d909f17e5ee35a7cbc42`.
`FlushColumnOutput.swift` checks the token sequences using their
parameter counts, control names, character codes and category codes.
The token digests apply to the meanings at shipout, independent of the
installed file path or line numbers.

The Swift implementation in `FlushColumnSplit.swift` and
`FlushColumnPlacement.swift` adapts the vertical-list operations
and trial split algorithm for ordinary final columns. It retains both
the already typeset left column and the spacing discarded at the old
break. It does not implement the package's extraction of footnotes or
top floats, arbitrary token-list hooks, or diagnostic rules.
The original 1997–2021 copyright, authors, distribution and license
above also apply to flushend. No generated package file is bundled.
