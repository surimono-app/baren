# Left sequence insertion in alignment row metadata

Local and global left insertion now execute the original `l3seq.dtx` macro
bodies. They call the current kernel token-list setter and protect the existing
sequence tail with the current helper. Consequently, insertion inside a boxed
alignment's `noalign` group reaches ordinary TeX assignments without adding a
new exception to the alignment-material guard.

Six supported inputs observe assignment hooks, local scope, both signs of
`globaldefs`, named expanded insertion inside an integer loop, saved push
aliases, current local/global setters, a changed tail helper, empty items,
unexpanded tokens, and Nn/NV/Ne/cn/ce calls. The sequence state is recorded as a
complete token representation rather than only a count or first item.

Two malformed operands remain original-engine errors. A separate `noalign`
paragraph input is valid in original TeX and remains an explicit unsupported
input in Baren. This boundary is not counted as a supported case. Arbitrary
alignment material, other sequence-operation families, and general longtable
pagination or repeated heads are outside this finite comparison.

`expected.json` fixes input and original-source hashes, the reference profile
path and format hash, and every original trace and diagnostic. Run
`Tools/verify_expl_table_row_helpers.py --family sequence-left` to compare
physical DVI glyph/rule positions at 0 sp and optional complete Native/Wasm
document and auxiliary output.
