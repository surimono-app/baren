# Native paragraphs and custom output routines

These inputs check what happens when a page assembled from ordinary paragraphs
enters a user-defined TeX `\output` routine. The routine receives the actual
selected vertical material in box 255. Physical pages are created by the
routine's explicit `\shipout` operations.

The supported scope includes a single unframed column, local output-group
assignments, a global return to the standard output routine, consuming or
discarding box 255, and shipping several copies. A copied box executes its
deferred writes separately at each actual shipout. Discarded material executes
none of those writes.

Nonpainting material returned by the routine, including deferred writes, marks,
color state and empty specials, is placed before the unprocessed contribution
list. Such material alone does not create an empty physical page. Local page
state must be restored when its group ends; global assignments remain visible.

## Reference and comparisons

`expected.json` records the original-engine observations and the exact input,
format, executable, source-profile and font-metric identities. The original
engine is run independently of the candidate. Expected traces are not generated
from Baren output.

The family verifier compares original shipout traces, glyphs, rules, positions
and painting order. Supported cases require zero-sp geometry differences and
complete Native/Wasm document and auxiliary-data equality. A genuinely empty
output is identified explicitly; it is not a reason to skip comparisons for
ordinary inputs. Unsupported cases require explicit diagnostics, including
Native/Wasm diagnostic parity.

A primitive `\shipout` uses the backend's page origin. It does not implicitly
add the standard document class's header or margin frame. Reader checks therefore
compare both standard output and custom output against independently configured
original documents, with the Reader's paper, scale and composition dimensions.
Successful Reader inputs restore the standard output routine before ending the
document; keeping a custom routine for the separate clearpage empty-box or
explicit vertical-list path still reaches its explicit Reader boundary.

## Remaining boundaries

Returned boxes, glue or penalties can trigger output again while a paragraph is
suspended. That reentry is not implemented by this finite scope and is rejected.
Float and footnote ownership, nonempty shipout hooks or box callbacks, nested
output handoffs, and unsupported persistent layout changes are also diagnosed.
The existing dead-cycle and resource limits remain in force.

Passing this family does not certify arbitrary output routines, the complete
`longtable` or `multicol` packages, every document class, or an entire manuscript.
Original-valid unsupported inputs and original-rejected inputs remain separate
from the supported cases in the observations.
