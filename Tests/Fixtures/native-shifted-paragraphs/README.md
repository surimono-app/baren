# Shifted native paragraph lines

Paragraph shaping can offset a line without moving the whole outer box. The
native column handoff must retain that line's signed displacement alongside
its width, height, depth and actual horizontal material. Custom output and a
wrapped standard makecol can then inspect, split, repack, copy and ship the
same line. Extracting it with lastbox clears the displacement, as in TeX.

The cases cover one-, two- and three-entry parshape lists, repeated final
shapes, positive and negative hanging indentation, negative hangafter,
paragraph reset, and zero-shift control. Output cases cover original box 255,
reboxing, vsplit, lastbox, deliberate copying and discarding, wrapped standard
columns and global output counters. Short page goals leave shaped paragraph
lines on the composed suffix while an output routine returns a prefix or
reenters output. Writes, saved positions, marks, color and rules preserve
their ownership and shipout order through those paths.

Direct `hbox` and `vbox` shipout operands are packed as real boxes. The
additional cases cover deferred writes from a constructor, `aftergroup`
relative to physical shipout, and a fractional `hbox to` width.

## Independent observations

`expected.json` contains original pdfTeX traces and complete imported DVI
pages from the fixed, readonly reference profile. It is generated without
running Baren. The verifier checks zero-sp geometry, complete drawing
structure, original traces, full Native/Wasm document and auxiliary equality,
and classic DVI reexport for the latex entry point. The pdflatex entry point
uses the same DVI reference; this does not certify direct-PDF precision.

Case 24 retains the original returned-rule input and checks the second
page even when its rule receives zero width and paints no ink.

Three negative inputs preserve the exact original bytes of the existing
outer-move, outer-unbox, and persistent global geometry boundaries. Two
more preserve explicit rejection for a nested shipout during operand
construction and nonempty box callbacks installed globally inside a
constructor. All five remain original-valid but explicitly unsupported. Outer box movement, display-alignment displacement, other
direct box constructors, arbitrary output routines and whole manuscript
acceptance remain outside this finite family.
