# Line numbering in the output routine

Baren matches the token structure of the output protocol in
[lineno v5.4](https://github.com/latex-lineno/lineno/releases/tag/v5.4)
(2025-01-29). The reference `lineno.sty` has SHA-256
`705545f6331303f8cefe53f9963f552ae63477c9977eddb4ee3d9029850a3c28`.
The [upstream distribution](https://ctan.org/pkg/lineno) provides the
package and its documentation.

The TeX patterns in `LineNumberOutput.swift` and the small test protocol in
`LineNumberOutputTests.swift` are adapted from that program. Baren checks
the dispatcher and saved routine, keeps the existing column during a
non-shipping pass and interprets the user's numbering commands. The test
substitutes simple boxes, writes and counters for the package's formatting.
These adaptations are maintained by the Baren project and are distributed
under the [LaTeX Project Public License 1.3c or later](LPPL-1.3c.tex).

The original code is under the LPPL 1.3a or later.

- Copyright 1995–2003 Stephan I. Böttcher
- Copyright 2002–2005 Uwe Lück for versions 4.x and code from former Ednotes
- Copyright 2021–2025 Karl Wette for versions 5.x
