# Live float helpers on an empty native clear-page tail

These inputs exercise a changed `@makefcolumn` or `@tryfcolumn`, or an initial `everyvbox` callback, without replacing the document's output token register. The native page builder first finishes preceding body output. A tail with no pending floats, insertions, column material or unsupported prefix nodes can then enter the existing explicit vertical-list builder. The original kernel output token list receives the actual box 255, so its helper calls, box operations and local groups execute normally.

The fixed observations cover helper invocation groups, void versus empty-vbox identity, copying and unboxing, repeated local and global assignments, live lookup after an assignment callback, discarded-box writes, delayed writes returned to the next physical page, output after a body page, and saved material that is copied or split after the output group has ended. Two inputs have no physical pages: their initial vbox callback must still run, and local changes must restore after repeated calls. The verifier checks that the original engine creates no DVI and Baren returns no pages for those inputs. Other positive inputs compare exact DVI glyph, rule, paper and paint-order data. With `--wasm`, all positive cases require the Native/Wasm document and auxiliary data to match.

```sh
python3 Tools/verify_native_empty_clearpage.py \
  --cli /path/to/baren \
  --texmf-dist /path/to/frozen/texmf \
  --wasm /path/to/baren.wasm
```

`expected.json` records observations from the pinned pdfTeX and LaTeX sources. They are independent original-engine results, not expectations derived from Baren. Fixtures use the standard `pdflatex` profile and Computer Modern metrics.

The adapter does not execute ordinary `@makecol` body transformations. A two-column layout, pending float queue, recursive clearpage, nonempty initial `everyvbox` material, and returned painting material remain explicit boundaries. The negative inputs are valid in the original engine and require an explicit Baren diagnostic. A native two-sided `cleardoublepage` also rejects a nonempty vbox callback. The built-in compact `baren` class does not initialize LaTeX's column registers. It preserves its existing native empty flush only when no page, pending node, float, insertion or column material exists; that compact path does not construct the LaTeX empty vbox. Stored boxes and unused box hooks alone do not create page material. Its native output-state checks remain active, and vbox callbacks with pending nodes or physical output still receive an explicit diagnostic. This compact-class contract is separate from the original LaTeX-class fixtures above. An `afterassignment` callback that first installs a helper at output entry, without an earlier live helper or vbox callback selecting this path, also remains outside this initial interface. These inputs do not establish `lscape`, new WebKit PDF, or application printing acceptance.
