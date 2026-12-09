# Control-sequence name strings

These inputs observe `cs_to_str:N` from the pinned l3kernel 2025-01-18 format.
The implementation retains the original expandable macro and its current
helpers. It does not expand the named control sequence or create an undefined
control sequence while reading its name.

The six cases cover defined and undefined names, control symbols, control
space, the null control sequence, five nondefault `escapechar` values,
ordinary and active tokens, saved wrappers, current helpers, name construction,
and a pending assignment hook. Ordinary and active character operands keep
the original result, which changes when no escape character is printed.

`expected.json` freezes every input hash and the original exit status, trace,
and error lines. It also fixes the reference profile path and format hash.
`Tools/verify_expl_table_row_helpers.py --family cs-to-str` requires those
format bytes, compares all physical glyph/rule positions at 0 sp, and can
compare the complete Native/Wasm document and auxiliary data.
