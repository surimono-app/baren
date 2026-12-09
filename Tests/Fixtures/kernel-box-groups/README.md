# Kernel box groups and counter assignments

These 13 unchanged inputs were observed with the fixed original LaTeX kernel,
independently of Baren. Twelve complete; the undefined-counter input is rejected
by the original engine. `expected.json` records input hashes, source hashes,
traces, diagnostics and the canonical reference-format identity.

The supported scope covers `color@setgroup`, the current begin-group and
`endgraf` helpers, saved wrappers, local restoration and aftergroup, and writes
in copied or discarded boxes. Counter assignments inside packed vertical boxes
use the existing ordinary assignment path. Their current register aliases,
assignment callbacks, globaldefs and everyvbox remain observable.

The verifier reruns the original observations and requires zero-scaled-point
DVI glyph/rule agreement plus complete Native/Wasm document and auxiliary-data
equality when a Wasm binary is supplied. The fixtures do not establish complete
AMS-class, caption, or longtable support.
