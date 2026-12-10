# Standard physical pages from a custom output routine

This is an original-engine reproduction for the next unsupported boundary.
It is not an accepted Baren fixture family. Baren currently diagnoses the
standard output action encountered while packing the custom output routine.

The input first builds an ordinary paragraph, then contributes a real vbox,
then another ordinary paragraph. Its custom output routine consumes box 255
with `@makecol` and passes the resulting `@outputbox` to `@outputpage`.
The pinned original succeeds with one physical page. `expected.json` records
the normal article page frame and page-one folio, and the single delayed-write
trace `OUTER:standard-write=1`, together with input and original-engine hashes.
These are original-engine expectations for the future connection, not a Baren
pass result.

The body cannot be substituted by a raw direct shipout: that changes margins,
the footer, page-counter behavior, and the standard shipout hook scope.
See `Tests/Fixtures/native-custom-standard-output/DESIGN.md` for the required connection and
its acceptance conditions. Returned boxes and penalties are a separate
remaining part of longtable output and are not covered by this reproduction.
