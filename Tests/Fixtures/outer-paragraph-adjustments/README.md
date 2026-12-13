# Outer paragraph adjustment fixtures

These fixtures distinguish a penalty list attached to a paragraph line from a
penalty inserted before that line. Accepted cases require exact original DVI
coordinates and structure, matching Native/Wasm documents and auxiliary files,
and matching write/mark traces.

The frozen `negative/nonpenalty-glue.tex` input now runs the same full
comparison as the positive inputs. Its path, original trace and hash stay
fixed. Plain vertical glue can occur before, between, or after penalties.
Leaders, kerns, boxes, marks and writes inside the adjustment still require
diagnostics, as do columns with floats or insertions.

## Standard output and special output

`standard-output.tex` uses `\penalty-10000`, which requests an ordinary forced
page break under the standard LaTeX output routine. Both glyphs on the adjusted
line must remain together before the following line moves to the next page.

LaTeX treats smaller values as a special output protocol. For example, `-10005`
stores the selected column in `\@holdpg`; it is not equivalent to shipping that
column. This protocol is outside the accepted outer-adjustment scope, so the
compiler must diagnose it when the adjustment would trigger standard output.
The same value remains available to a custom output routine. A custom routine
can restore standard output during a paragraph, so the boundary is checked
when each adjustment is applied, using the current routine.

`negative/standard-specialoutput.tex` preserves the exact bytes originally
recorded as `standard-output.tex` in commit
`9bc8f4f559700cd0dd15d10bc7efc856247e085d`. Its SHA-256 is
`92c14cd27d7c2a45fab0dc1eb5a0a3948942b8439a1f23732c4b597f0dbe0b43`.
The frozen original observation is retained under the new path: it has one
page containing only `C`, not two pages containing `AB` and `C`.
`negative/standard-after-custom.tex` exercises the live transition back to
standard output before a later adjusted line in the same paragraph.
