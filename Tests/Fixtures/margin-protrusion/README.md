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

- 15–18 isolate stock upright T1 Times ptmr8t: sized virtual TFM code state,
  Cork slots above 127 and a zero-advance glyph, actual ligatures and quotes,
  signed packing and the final-fill distinction. The TFM identity is the
  virtual Times font, not its VF's underlying character or font.
- 19 proves the level-one right packing difference on a justified line for
  virtual bytes 255, 30 and 17 with deliberately wrong VF paint-side codes.
- 21 compares a 15pt indent box with no indent and a zero-width indent.

Later passes can reuse the original edges when hyphenation adds no
breakpoints. Text edges include OT1 upright Computer Modern roman and
sans and stock T1 Times ptmr8t. Active Times edges are not supported
in a document that executes LaTeX text case conversion; explicit glyph
commands and inactive levels retain their prior handling. Discretionary and hanging lines, native
reboxing, Reader layout, font expansion and live quad writes remain
outside this subset.
