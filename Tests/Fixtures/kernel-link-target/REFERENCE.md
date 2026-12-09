# Original link-target and empty-special observations

`expected-original.json` records the original pdfTeX traces and the full DVI page
geometry of the finite physical cases. It preserves every empty special as a typed, zero-dimensional event
in physical output order. The event is not a visible rule and is not discarded
because it paints no ink.

The six unnumbered inputs retain their original bytes: target names and reserved
counter, ordinary and negative `globaldefs`, horizontal `spacefactor`, live
tagging sockets, and copied or discarded boxes. The numbered inputs add
leading and trailing glue, a leading special in `vtop`, copying and consuming
boxes, unboxing, splitting, horizontal positions, a special-only page, native
page cuts, positive `globaldefs`, a saved command alias and an assignment hook.

`12-special-explicit-shipout.tex` observes a direct `shipout` of a constructed
vertical box. This is an original-valid case and is not automatically part of
the compiler's supported finite output path. The separate
`12b-special-output-routine-shipout.tex` observes the current explicit output
routine's `shipout` of box255. Keep these inputs distinct; changing one input
to bypass an unsupported route would lose the boundary observation.

The original inputs are not edited to add instrumentation. Paper dimensions
are recorded by a command-line shipout hook while the physical DVI is produced
in two passes. The trace-only invocation is also retained, and its trace must
agree with the physical invocation. The original executable, stable logical
profile path, generated format, dependency sources, font metrics and input
bytes are pinned in the expectation record.

The special-only input 14 produces no pages in the original: its trace reports
`lastnodetype=-1`, both physical passes report `No pages of output.`, and no DVI
or PDF is written. This one pinned input has an explicit zero-page expectation;
a missing DVI does not make any other case succeed. Input 16 reaches all of its
target-name traces but the original then stops with `Emergency stop.` and
writes no DVI. Its unchanged bytes and original failure remain in the record;
it is not a successful positive-globaldefs geometry observation.

Input 16b restores `globaldefs=0` immediately after creating the target inside
the same group. The original completes with one page and three empty specials;
the globally assigned target name survives the group. Input 16c isolates the
saved command alias and assignment hook without positive `globaldefs` and also
completes with one page and three empty specials. These independent inputs keep
the original failure of input 16 visible while measuring both valid behaviors.

The four inputs below `negative/` complete in the original but exercise explicit
compiler boundaries: math, leaders, running heads, and rotation. Their original
trace and DVI byte hashes are retained without claiming physical geometry
acceptance, including rotation-special interpretation.

An original-engine success is an observation of TeX behavior. Compiler
acceptance additionally requires the supported case's complete trace, every
glyph and visible rule, every empty-special coordinate and output position,
and Native/Wasm document and auxiliary agreement. Original-valid compiler
boundaries remain explicitly identified; they are not counted as supported
cases or as a completed manuscript.
