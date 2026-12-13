# Math symbols in nested text tables

The original format binds circled binary operators as math characters
and vertical arrows as protected delimiters. Check ordinary formulas,
binary spacing, scripts and tall delimiter recipes. Cover local changes
to the definitions and their saved meanings. A nested tabular combines
these commands with plain bracket commands in text and math.

An escaped end of line and an escaped tab expand to control spaces.
The Swift tests also exercise literal tabs and CRLF input.

Run `Tools/verify_math_table_symbols.py` with `--cli`, `--wasm` and
`--texmf-dist` pointing at the pinned distribution. Each input is
compared with original TeX geometry and frozen traces. The two profiles
check Native and Wasm document and auxiliary output independently.
