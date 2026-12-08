# Standard array and tabular row terminators

These fixtures compare the original `@arraycr`, `@xarraycr`, `@argarraycr`, `@xargarraycr`, `@yargarraycr`, `@tabularcr`, `@xtabularcr`, and `@argtabularcr` definitions from `lttab.dtx` with the pinned LaTeX2e 2024-11-01 patch level 2 format. The frozen input/source hashes and original traces are in `expected.json`.

Ordinary and starred row breaks end the current row. A positive optional dimension adds to the current strut depth through a zero-width rule. Zero or negative dimensions use the original interrow spacing helper after closing the row. The protected wrapper retains its saved meaning in expanded definitions, and the optional paths call the current helper meanings.

The suite has 14 original-valid cases and 2 original-rejected invalid dimensions. Successful cases execute inside boxed primitive alignments, compare all DVI glyph/rule positions with zero tolerance, and compare full Native/Wasm document and auxiliary data. Longtable pagination and the compact native `array`/`tabular` environment adapters remain separate acceptance scopes.

```sh
python3 Tools/verify_array_row_break.py \
  --cli /path/to/baren \
  --wasm /path/to/baren.wasm \
  --texmf-dist /path/to/pinned/texmf-dist \
  --keep /path/to/new-evidence
```
