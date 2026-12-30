# Inner paragraph-line unpacking

The fixtures exercise a line captured by `lastbox` after a paragraph in a
`vbox`, then reused through `unhbox` or `unhcopy`. The retained material must be
the unadjusted horizontal list. Copying the old painted positions would lose
glue elasticity, tail-node observations, nested boxes and deferred writes.

`expected.json` was generated independently with the pinned original pdfTeX,
format, LaTeX sources and TFM metrics recorded in its `reference` object. It
contains original traces and full physical DVI structure for every fixture,
including the valid TeX inputs under `negative/`. The verifier lists the
remaining Baren boundaries explicitly in `BOUNDARIES`.

The positive cases cover natural and fixed-width repacking, finite and infinite
left/right/final-line glue, penalties, a trailing explicit kern, nested box
identity, copied and discarded writes, consumed registers, color, ordinary
ligature boundaries, multiline paragraphs, zero-width space, adjacent explicit
glue and rules whose omitted height/depth must resolve in the new box.
Explicit `unkern` removes only a real terminal kern, including zero-width
kerns; it does not cross a box, penalty or glue. Unretained leading kerns
and implicit font-boundary kern removal remain explicit boundaries.

The original one-skip fixture `negative/unretained-terminal-glue.tex` now
runs through the physical comparison. Its path and frozen observation
are unchanged. LaTeX removes the only skip before ending the paragraph,
leaving no line to extract. A separate two-skip test retains the explicit
diagnostic for an unretained line.

Tail observations first assign `lastskip`, `lastpenalty` or `lastkern` to a
register and then print that register. Expanding the primitives inside a TeX
`write` would observe the write expansion's mode and produce misleading zeros.

The implementation deliberately retains its previous explicit failure for
unretained discretionary alternatives and paragraph representations that have
already merged leading kerns with glue. Inline math, Japanese boundaries,
vertical migrations, direct glue-only paragraph tails and the raw lists of outer native paragraphs are not
certified by this family. Their currently printable packed boxes remain
printable, but unpacking them must not invent a list from coordinates.

Run `Tools/verify_paragraph_line_unboxing.py` for both `latex` and `pdflatex`
entry profiles. The `latex` run additionally reimports exported DVI and requires
zero-sp geometry and identical structure. The `pdflatex` entry does not grant
direct-PDF physical acceptance.
