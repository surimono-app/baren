# Horizontal movement inside packed vertical boxes

These inputs preserve TeX's horizontal displacement of a box node inside a
`vbox` or `vtop`. `moveright` and `moveleft` alter the node's horizontal origin.
They do not change its own width, height, depth, stored operations or children.
The enclosing vertical box computes its natural width from each child's width
plus displacement, starting at zero. Its vertical packing and previous-depth
state are unchanged by the horizontal movement.

Internal `unvbox` and `unvcopy` splice the displaced nodes without flattening
them. `vsplit` keeps displacement on both selected and remaining children.
`lastbox` removes only the terminal box and clears that node's displacement,
while retaining its dimensions, type, child list and stored writes. Copying or
consuming a void register contributes no node.

## Original observations

`expected.json` records the original pdfTeX executable, format, source profile,
font metrics, unchanged input hashes, complete `MOVE:` traces and physical DVI
observations. Baren is not executed to generate these expectations.

The twelve supported inputs cover positive, negative and fractional shifts;
copies and consumption; empty and void boxes; signed box widths; running-width
rules; nested `vtop` with later dimension edits; internal unboxing; `lastbox`
and `vsplit`; previous depth; primitive aliases and `aftergroup`; copied and
discarded writes; color, rules and drawing order.

`PackedHorizontalShiftTests` compares full traces, paper dimensions, glyphs,
rules, color and drawing order at zero sp difference. Its Reader checks cover
two inputs on A6 and A5 at 80%, 137% and 200%, with four independent fractional
millimetre margins. The unit-test probe class is separate from the original
`article.cls` used for the fixed observations.

`Tools/verify_packed_horizontal_shift.py` checks the unchanged original class
and inputs. With `--wasm`, it requires full document and auxiliary equality and
complete stopped-diagnostic equality. The `latex` profile also compares actual
exported DVI with the fixed original. The `pdflatex` entry retains Baren's DVI
execution contract; this family does not certify direct PDF positioning.

## Explicit remaining boundaries

Two original-valid inputs retain a diagnostic: direct movement outside a
packed vertical list, and expansion of displaced children into an already
started native page. A separate explicit contribution path can retain typed
children while a custom output page is still empty; that path is not confused
with the native-page boundary input. Horizontal-mode movement and a non-box
operand are also rejected by the original engine.

This finite family does not certify arbitrary outer movement, all custom
output reentry, or complete `multicol` and `longtable` manuscripts. Existing
resource limits and Reader contracts remain unchanged.
