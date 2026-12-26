# Segmented macro replacements

An ordinary macro call has already stored its body and scanned each argument.
For larger replacements with repeated or multiple arguments, one execution
frame can retain views of those arrays instead of copying their tokens into a
new array. Decoded parameter pairs retain the second marker token exactly.

The segmented representation is used for at least 32 output tokens, at most
64 nonempty slices, and an average of at least two output tokens per slice.
These conditions bound the cost of the index. Replacements averaging less
than four tokens per slice retain the verified read boundaries of their old
flat storage. Other segmented frames still copy one slice at a time.
Argument boundaries and the cancellation interval still bound each batch.
Other replacements still materialize and retain their cumulative token charge.
Borrowed replacements avoid only the token copies that no longer occur. The
5,000,000-token, 8,000,000-step and 512-frame limits remain unchanged.

Every parameter insertion, including an empty argument, retains the existing
250,000-token check. Literal suffixes keep the existing bound. Source points,
categories, spelling, protection and alignment flags are retained. Previously
scanned balanced-argument ranges keep the same proof; no proof is inferred for
literal body text or unverified internal arguments. Replacing a frame's token
array discards both borrowed storage and proofs.

The twelve valid fixtures cover repeated and multiple parameters, decoded
parameter markers, reordered and empty arguments, delimiters crossing slices,
active tokens and current meanings, saved definitions, repeated side effects,
long arguments, protected values, and physical boxes and alignments. Three
invalid fixtures retain original rejection for outer and paragraph boundaries.
Frozen expectations are observations from the pinned original engine.

The verifier runs both LaTeX entry profiles against that original DVI behavior,
requires full Native/Wasm document and auxiliary equality, and checks complete
boundary diagnostics. Physical cases also require original DVI positions and
structure; the latex entry reexports DVI. The Swift tests independently verify
actual buffer sharing, copy-on-write behavior, random reads and cursor rewinds,
scanner suspension, frame return actions, quotas, cancellation and deadlines.

These finite checks do not certify PGFPlots completion, a runtime speedup, or
completion of the entire compatibility corpus.
