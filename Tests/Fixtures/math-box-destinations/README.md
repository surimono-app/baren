# Labels inside math and vertical boxes

The unmodified LaTeX pass supplies all physical runs, rules, paper sizes and paint order. A separate instrumented pass marks the point of each label, including the original kernel label used by AMS equation tags. The marker pass must preserve the uninstrumented output and the complete sequence of label records. `expected.json` freezes both the geometry digest and the actual list of marker coordinates and written values.

Run `Tools/verify_math_box_destinations.py` with `--cli`, `--wasm` and `--texmf-dist`. This compares the page representation in the standard, DVI and pdfTeX profiles, including the first physical target for repeated names. Classic DVI is decoded separately and its destination coordinates are checked at the precision of the emitted pdfmark commands. The direct profile is checked before physical PDF serialization.

Vertical boxes include local command definitions, rule-led paragraphs, label hooks, saved and discarded boxes and duplicate names. The paired subcaptions case uses two runs of each reference job to settle the forward references and checks both the normal and `sub@` labels.

The recovery cases discard the first labeled column, restore the kernel output helper and discard a second labeled box. Only the last label should be written, on page two. The caption cases include a destination before the first box and targets separated by glue in deferred material.

Eight cases require explicit stops. Copying the same anchored material twice, reintroducing a saved box after another instance has claimed its name, ambiguous duplicates within one formula and leader boxes containing destinations must fail on both runtimes. This includes copying a labeled vertical box twice. Unboxing a packed destination onto the outer vertical list must also stop. Two nested cases still cannot disambiguate repeated targets in separate embedded lists and fail explicitly.
