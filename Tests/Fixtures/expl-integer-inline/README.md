# Inline integer iteration

These fixtures compare `int_step_inline:nn`, `int_step_inline:nnn`, and
`int_step_inline:nnnn` with the pinned l3kernel 2025-01-18 definitions.

The implementation uses the kernel's TeX wrappers and shared mapping register.
Each call increments the register, creates a protected global callback through
the current definition setter, invokes the current function-based iterator,
and decrements the register at the mapping break point. A saved short wrapper
still calls the current full wrapper. The callback body retains the surrounding
group, `globaldefs`, and assignment-hook semantics.

The original nine inputs cover the forms, evaluated bounds, nesting, protected
definitions, saved wrappers, assignment hooks, local state, early break cleanup,
and the rejected zero-step case. Additional inputs observe current setters and
helpers, callback lifetime and redefinition, empty-range assignments and retained
callbacks, both signs of `globaldefs`, nested
and mapping breaks, callback layout, integer overflow, undefined bounds, and
invalid callback parameters. `expected.json` freezes the input hashes and the
original engine's exit status, trace, and error lines. Original-rejected inputs
remain explicit product diagnostics; error recovery is not claimed.

`Tools/verify_expl_integer_inline.py` reruns the pinned original and compares
trace, all glyph/rule DVI positions at 0 sp, and optional complete Native/Wasm
document and auxiliary data. Its source and input hashes, reference profile
path, and generated format hash must match before
any acceptance comparison. This scope does not certify other data types'
inline mapping implementations or longtable pagination and repeated heads.
