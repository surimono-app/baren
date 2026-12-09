# Global integer expression assignments

`int_gset:Nn` retains the original protected `l3int.dtx` wrapper, saved global
prefix, and current expression scanner. The existing NV value adapter reaches
this wrapper. Assignments retain `afterassignment` timing and respect negative
`globaldefs`, including inside a boxed alignment's `noalign` group.

Six valid inputs cover expressions, grouping, assignment hooks, protected
expanded definitions, saved primitive aliases and wrappers, the NV adapter,
and alignment use. Arithmetic overflow and undefined expression tokens remain
explicit errors. This scope does not certify untested integer-set variants or
general longtable page construction.

`expected.json` fixes each input and the original exit status, trace, errors,
source hashes, reference profile path, and format hash. Run
`Tools/verify_expl_table_row_helpers.py --family integer-global-set` to compare
all physical glyph/rule positions at 0 sp and optional complete Native/Wasm
document and auxiliary data.
