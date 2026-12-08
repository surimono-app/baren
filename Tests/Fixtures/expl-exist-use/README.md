# Named control-sequence use and token-list equality

These fixtures freeze the behavior of l3kernel 2025-01-18 in the specified pdfTeX/LaTeX format. The source hashes and observed traces are in `expected.json`.

The `cs_if_exist_use:c`, `cT`, `cF`, and `cTF` helpers return the current target token when it exists and does not have the current stop-token meaning. They consume the conditional branches before the returned target reads any arguments. A missing name is not implicitly defined.

The pinned pdfTeX does not provide `lastnamedcs`. Its portable branch expands the name once for the existence check and again only when that check succeeds. The second expansion supplies the token used for the stop-token comparison and the eventual call. The state-changing name fixtures preserve this behavior rather than assuming that every engine takes the single-lookup branch.

The protected `tl_if_eq:Nn` and `cn` T/F/TF helpers are also covered because the protected-target observation uses them. They compare macro meanings, including token categories and long/protected flags, using the current token-list setter inside a local group. Fixtures cover scratch restoration, assignment callbacks, global definitions, saved wrappers, and protection during expanded definitions.

The suite contains 22 original-valid cases and 3 original-rejected cases. Five original observations deliberately produce zero pages; the verifier checks that the native output is empty and the original engine created neither DVI nor PDF. Other successful fixtures compare all DVI glyph/rule positions and full Native/Wasm document and auxiliary data.

```sh
python3 Tools/verify_expl_exist_use.py \
  --cli /path/to/baren \
  --wasm /path/to/baren.wasm \
  --texmf-dist /path/to/pinned/texmf-dist \
  --keep /path/to/new-evidence
```
