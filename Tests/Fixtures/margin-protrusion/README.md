# Bounded margin protrusion

Use the unmodified LaTeX article class and pinned pdfTeX in DVI mode.
Compare the reported line counts, retained overfull diagnostics, and
physical slots, advances and positions. The fixtures do not claim
support for microtype as a package.

- 01–09 cover the state, level-one packing and its original boundaries.
  09 is a deliberate rejection of live quad writes.
- 10 proves level 2 can change a nonfinal break without changing the
  measured advances. Levels -1, 0 and 1 keep three lines; 2 and 3 use two.
- 11–12 isolate the right edge of the final line. A canonical zero
  parfillskip permits scoring the glyph; default nonzero fill masks it.
- 13–14 use a negative right amount. With the default fill, level 2
  chooses one line but the packed line is overfull by 116511sp. With
  zero fill, level 2 sees that amount while scoring and instead splits.

Only ordinary, unindented OT1 roman paragraphs that can be selected in
the first pass are covered. Discretionary and hanging lines, native
reboxing, Reader layout, font expansion and live quad writes remain
outside this subset.
