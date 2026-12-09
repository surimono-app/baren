# Native column handoff observations

These 17 small inputs preserve the original nonempty-column contract observed with pdfTeX and the pinned LaTeX format. The original inputs all succeed. Their source hashes, reference engine and dependency hashes, first-column traces, and full DVI document observations are recorded in `expected.json`.

The compiler's normal native output path still rejects a replaced `@makecol`. These fixtures do **not** establish acceptance of the complete documents, landscape output, or a complete returned-column page adapter.

## Internal handoff tests

`NativeColumnHandoffTests` uses the same class-geometry probe as the explicit make-column tests. It intercepts the first selected native column, installs its actual line and vertical material in a separate measurement layout owned by the same `EngineJob`, and invokes the current helper. The test deliberately stops immediately after that helper returns, before normal page construction or physical shipout.

The checks cover real box255 ownership, the first output assignment and its callbacks, the current helper meaning, maximum-depth restoration, original children exposed by `lastbox` and `vsplit`, stored write copies, discarded writes, and output-group lifetimes. The first-column trace is the corresponding prefix of the original observation. Returned box dimensions are retained for the future page adapter.

`NativeColumnMaterialTests` separately checks natural glue specifications, line dimensions, mark migration, page-cut carry, and the real empty write contributed by clearpage. A nonempty write trace does not count that empty write; both must retain their correct node ownership.

The unit-test class probe is not the original `article.cls`. Complete acceptance requires replaying the unchanged inputs with the pinned original class and driver, comparing every physical page, glyph, rule, paint order, paper size and coordinate, and checking Native/Wasm document and auxiliary-output agreement.

## Remaining page adapter

The returned box must replace the selected body's rendered material and pending I/O. The output group must remain active through the header, folio, physical writes and page-counter actions. The folio must use the returned box's actual height and depth, and the existing native glue packing must not run a second time.

The initial full-input target is cases 01–10 and 13–17. Cases 11 and 12 contain real float or footnote ownership and remain explicit boundaries until that ownership is implemented. Unrepresented outer boxes, shifted paragraph lines, and unsupported vertical specials must not be replaced with an opaque painted-page box.
