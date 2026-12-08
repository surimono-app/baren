# Standard alignment preamble construction

These fixtures compare the original `@mkpream` implementation and its column helpers with the pinned LaTeX2e 2024-11-01 patch level 2 format. `expected.json` records the input/source hashes and original traces.

The finite syntax covers l/c/r columns, paragraph-width tokens, at-expressions, rules, and repeated column groups. The tests inspect the generated preamble token list and parser state. They also exercise saved parser aliases, current column/separator helpers, local restoration, pending assignment callbacks, protected insertions, and the current error callback with the original help text.

Two fixtures execute the generated preamble through ordinary TeX alignment inside a vertical box, the same containing mode used by longtable chunks, and compare all glyph/rule positions with original DVI. The suite has 14 original-valid supported cases, 3 original-rejected cases, and 2 original-valid outer-alignment cases that Baren explicitly rejects. The original outer-alignment inputs remain unchanged under `negative/`; boxing the successful cases does not claim support for outer `halign`. Longtable pagination, paragraph-column material, and the extended array package remain separate acceptance scopes.

```sh
python3 Tools/verify_array_preamble.py \
  --cli /path/to/baren \
  --wasm /path/to/baren.wasm \
  --texmf-dist /path/to/pinned/texmf-dist \
  --keep /path/to/new-evidence
```
