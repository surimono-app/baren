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
own column builder for ordinary pages. In a supported first column,
it transfers the selected material and placeholder to the live TeX
special-output handler in two passes. The package computes the split
and the strip box. Baren places that box above the following column pair.

The tests use the command patterns with a minimal class and can also
run the reference installation. Baren does not ship the generated
style file.

The original work is copyright 1997–2021 Sigitas Tolušis, UAB VTeX.
It is licensed under the LaTeX Project Public License 1.3 or later.
The Baren project maintains these adaptations under the
[LaTeX Project Public License 1.3c or later](LPPL-1.3c.tex).
