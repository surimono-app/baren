# Reusing already balanced macro arguments

An ordinary macro call has already scanned its arguments for balanced braces.
When the replacement inserts those exact tokens into another group, the group
reader can retain that proof instead of dispatching on every brace again.
Literal replacement tokens still use the ordinary scanner. Small or highly
fragmented replacements still allocate the full result and retain its token
charge. Larger bounded replacements can retain existing array slices; see the
separate [segmented replacement fixtures](../macro-segments/README.md). Both
representations carry the same balanced-argument proof and read actions.

The proof retains token categories, protection flags and source points. It is
discarded when the frame's token array changes. Live outer definitions,
alignment handling, NFSS continuations, unverified internal arguments, optional
fallbacks, brace delimiters and group-size boundaries use the ordinary reader.
Copies are bounded to 1,024 tokens, with deadline and cancellation checks.
The 8,000,000-step, 5,000,000-token and frame limits are unchanged.

The seven valid inputs compare nested and repeated arguments, delimited and
long arguments, saved meanings, current categories, literal parameter decoding,
and an alignment inside an actually packed box. Five produce only trace data;
two also compare complete original DVI geometry and drawing structure. Three
invalid inputs retain explicit rejection and complete Native/Wasm diagnostic
equality. The expected observations come only from the pinned original engine.

The verifier accepts both LaTeX entry profiles against the DVI reference and
requires complete Native/Wasm document and auxiliary equality. Physical cases
also reexport classic DVI for the latex entry. These finite checks do not claim
that every manuscript now completes within the resource limits.
