# Returning material from a native custom output routine

An output routine can return real boxes and vertical spacing after it consumes
box 255. That material becomes the beginning of the next page's contribution
list. It is processed before the next source token or suspended paragraph line.

The handoff retains actual stored boxes and already composed paragraph lines,
their dimensions, horizontal shifts, delayed writes, color operations, marks
and empty specials. Each newly returned box occurrence owns a separate pending
write copy. A composed suffix keeps its existing pending operations. Writes
execute only at physical shipout, with the definitions then in force.

Returned lists already contain interline glue. Replaying them does not insert
another baselineskip. The next page discards leading glue, kerns and penalties
only while it has no box; its first box receives the new topskip. A kern followed
by glue offers a breakpoint before the kern. A forced returned penalty may run
output again before the source continues. That continuation uses the existing
page-output loop and retains dead-cycle and deadline limits. Each output return
precedes the composed suffix and the unprocessed tail of an earlier return.

Source glue in a native custom page is different: appending a skip does not
call TeX's page builder. Its following kerns, marks and nonpainting operations
remain on a contribution queue until a box, penalty or paragraph operation
runs the builder. Definitions and assignments between those operations take
effect before output. Tail observations read the actual unprocessed node, and
unskip removes only an unprocessed terminal glue. The queue does not alter the
timing of an already running returned-list replay or the stock-only path.
Coalescing source spacing retains the kernel's old, cancelling and new glue
nodes. Removing the new skip exposes its actual predecessor. Separate inputs
retain the different behavior when optional glue scanning expands addvspace
before the preceding skip has finished, and when an explicit relax ends it.

## Independent reference

`expected.json` records observations from the pinned pdfTeX executable and
readonly reference profile. It includes input and tool identities, original
traces and complete imported DVI pages. Expectations do not use Baren output.
The verifier checks both compiler entry points against the DVI reference,
including zero-sp geometry, complete drawing structure, and full Native/Wasm
document and auxiliary equality. DVI reexport is checked separately.

`01-return-source.tex` and `02-standard-return-box.tex` retain the exact bytes of
the earlier returned-material boundaries in the existing custom-output families.
Their original exit, trace, errors and input hashes are unchanged. Additional
independent DVI observations supply the previously unrecorded physical structure.

The composed-suffix probes change the page goal after the document starts.
`14-preamble-page-goal.tex` retains an earlier probe whose preamble assignment
is reset by the document class; it does not establish composed-suffix coverage.
Separate cases cover actual composed lines and box writes, kern/glue cuts,
list-tail observations, saved positions, empty boxes and dead-cycle rejection.

Cases 32 through 37 cover a returned rule receiving no width, a wider box
following it, an unboxed page with a rule, a duplicate, direct shipout, and
a rule appended after an unboxed page. Only the final enclosing vertical
list determines the visible width. Case 32 retains the exact bytes of the
old running-width boundary and includes the second page without ink.

## Remaining boundaries

Unrepresented suffix material, floating material and insertions, nonpositive
page goals, and outer vertical `lastpenalty` queries require further ownership
or page-builder work. They remain explicit errors. Passing these inputs does not
certify arbitrary output routines, complete `longtable` or `multicol`
manuscripts, or all document classes.

Pure-box input can enter the separate explicit contribution builder before any
native paragraph exists. Its remaining stock-output continuation boundary is
kept in `negative/explicit-standard-continuation.tex`. That input and the outer
`lastpenalty` probe preserve their original bytes and DVI observations; their
source-case mappings are recorded in `expected.json`.

Outer vertical unboxing, outer rules, direct shipout and unmodeled vertical
layout adapters such as center while native source
contributions are pending remain explicit boundaries. They must not use a
synthetic paragraph event to run the page builder early. The finite source
queue also rejects outer page-total reads after processed spacing remains
outside a box; its previous aggregate dimension model cannot yet supply that
observation faithfully. The original 10 pt to 15 pt transition is retained in
the boundary fixture. This does not affect the dimensions observed inside the
output routine. These are functional conditions, not precision exceptions.
