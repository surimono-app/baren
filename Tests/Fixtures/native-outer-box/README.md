# Typed outer boxes in native pages

These inputs place real TeX boxes between ordinary paragraphs before the page
enters a custom output routine or the live standard column helper. The output
receives the original hbox, vbox or vtop node, including its child list, width,
height, depth and stored operations. It can therefore inspect the node with
`lastbox`, split its vertical contents, repack it, copy it or discard it.

A contribution is an immutable snapshot. Changing or replacing its original
register later does not alter a box already on the page. Its painted provisional
copy owns separate pending operations; only the boxes eventually shipped by the
output routine execute their stored writes. Native page carry preserves the
same typed nodes and supplies the next page's own top skip.

## Fixed observations

`expected.json` contains the original pdfTeX traces and full DVI observations,
with hashes for the inputs, executable, format, source profile and font metrics.
It is independent of Baren output.

The thirteen inputs cover hbox/vbox/vtop insertion, later register edits and
replacement, signed box dimensions, copied and discarded output writes,
`lastbox` followed by `vsplit`, marks retained inside the child list, real empty
boxes versus void registers, rule identity, and natural page carry through both
custom and standard output.

The mixed carry input combines ordinary paragraph adjustment penalties with
typed outer boxes in a short page. Marks stay in migration order, marks inside
the box remain inside its child list, and each custom output ships two copies.
The line writes and box writes must observe each actual shipout's local state;
carried material must not acquire an extra logical occurrence.

`NativeOuterBoxTests` compares the complete original traces, paper size, glyphs,
rules, coordinates and painting order. Its separate Reader tests use A6 and A5,
80%, 137% and 200% text scales, and four independent fractional-millimetre
margins. The unit-test class probe is not the original `article.cls`.

`Tools/verify_native_outer_box.py` uses the unchanged original input, class and
driver. The `latex` profile compares both native page data and actual exported
DVI with the pinned original at zero sp difference. Supplying `--wasm` also
requires full document and auxiliary equality. The `pdflatex` profile records
its own native/Wasm and original-DVI observations; it does not grant direct-PDF
physical precision acceptance.

## Remaining boundaries

Shifted outer material without a native vertical shift node remains an explicit
diagnostic. General output reentry from returned boxes, glue or penalties,
float/footnote ownership and unsupported persistent layout changes retain their
existing boundaries. This finite family does not certify complete `longtable`
or `multicol` manuscripts or arbitrary output routines. Resource limits and the
existing Reader boundaries are unchanged.
