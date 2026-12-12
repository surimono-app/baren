# Column breaks after a descender

Force an output after the letter g. The baseline and the bottom of the
box differ. At a break before a skip, TeX keeps the depth separate.
Even zero glue transfers that depth to the accumulated height when the
break comes after the glue instead. Positive and negative skips, kern
lookahead, the maximum depth, addpenalty, finite and infinite stretch,
and newpage test the same rule.

In the short 35pt columns, the difference changes the selected break.
The legal candidate before glue keeps the second line on page one.
Before an explicit kern there is no such glue breakpoint, so the second
line moves to the next page.

Run `Tools/verify_column_trailing_depth.py` with `--cli`, `--wasm` and
`--texmf-dist` pointing to the pinned distribution. Compare the complete
document and auxiliary state with Wasm, and check the physical DVI
geometry against the original for both engine profiles.
