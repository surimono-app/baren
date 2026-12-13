# Operators and single-character fields

TeX can collapse a braced math field into its bare nucleus when the field contains a single, unscripted ordinary atom. A braced binary operator or relation remains a list. These cases include a centered dot with negative glyph depth, a diagonal arrow, an ordinary letter, and scripts on grouped material.

Run `Tools/verify_math_operator_nuclei.py` with a release CLI, its Wasm module and the pinned TeX tree. Check character slots, dimensions, placement, paint order and page geometry against the unmodified original DVI on both profiles. The reference and portable comparisons are independent.
