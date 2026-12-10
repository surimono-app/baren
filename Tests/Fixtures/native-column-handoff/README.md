# Native column handoff observations

These 20 small inputs preserve the original nonempty-column contract observed with pdfTeX and the pinned LaTeX format. The original inputs all succeed. Cases 01–18 retain their original input bytes and observations; cases 19 and 20 add local and global maximum-depth observations. Case 18 preserves the observed ignore-depth boundary. Their source hashes, reference engine and dependency hashes, first-column traces, and full DVI document observations are recorded in `expected.json`.

The compiler's single-column path retains the original vertical nodes and passes a real box255 to a replaced `@makecol` or `@combinefloats`, or to an output-entry assignment callback. Its returned box replaces the selected body while the output group remains alive through physical shipout. These finite fixtures do **not** establish acceptance of a complete landscape manuscript or Phase A.

## Internal handoff tests

`NativeColumnHandoffTests` uses the same class-geometry probe as the explicit make-column tests. It intercepts the first selected native column, installs its actual line and vertical material in a separate measurement layout owned by the same `EngineJob`, and invokes the current helper. The test deliberately stops immediately after that helper returns, before normal page construction or physical shipout.

The checks cover real box255 ownership, the first output assignment and its callbacks, the current helper meaning, maximum-depth restoration, original children exposed by `lastbox` and `vsplit`, stored write copies, discarded writes, and output-group lifetimes. The first-column trace is the corresponding prefix of the original observation. This deliberately interrupted probe is separate from full-output verification.

`NativeColumnMaterialTests` separately checks natural glue specifications, line dimensions, mark migration, page-cut carry, and the real empty write contributed by clearpage. A nonempty write trace does not count that empty write; both must retain their correct node ownership.

`NativeColumnOutputTests` compares the complete trace and every physical page for cases 01–10, 13–17, 19 and 20. It also checks saved helper boxes on a subsequent page, helper-local definitions in shipout hooks, color-only page carry, and explicit persistent-state boundaries.

The unit-test class probe is not the original `article.cls`. `Tools/verify_native_column_output.py` replays the unchanged inputs with the pinned original class and driver, compares every physical page, glyph, rule, paint order, paper size and coordinate, and checks Native/Wasm document and auxiliary-output agreement. The original executable, stable logical format path, format bytes, dependencies, metrics and input hashes must match the frozen observations. A run without `--wasm` does not establish Native/Wasm agreement.

## Returned material and finite boundaries

The returned box replaces the selected body's rendered material and pending I/O. The output group remains active through the header, folio, physical writes and page-counter actions. The folio uses the returned box's actual height and depth, and the existing native glue packing does not run a second time. Material after the selected cut is saved before this replacement, so new glyph or write counts cannot truncate a later page.

The full-input target is cases 01–10, 13–17, 19 and 20. Cases 11 and 12 contain real float or footnote ownership and remain explicit boundaries until that ownership is implemented. Case 18 sets the returned depth to TeX’s -1000pt ignore-depth sentinel. The original succeeds, but the finite physical-frame adapter does not implement its suppressed baseline glue. Returned depths at or below that sentinel are rejected before physical output instead of publishing an incorrectly placed folio. Cases 19 and 20 preserve a helper-local maximum depth through shipout hooks, while the next column uses the value that survives the output group. A true global assignment persists. Thus the full verifier contains 17 supported inputs and three original-valid explicit boundaries. Direct outer hboxes retain their actual width and raw horizontal material. Typed outer hbox/vbox/vtop contributions are covered by the separate [outer-box fixtures](../native-outer-box/README.md). Shifted paragraph or outer-box nodes and unsupported vertical specials must not be replaced with an opaque painted-page box. Persistent layout changes that cannot be returned to the suspended builder are rejected explicitly.
