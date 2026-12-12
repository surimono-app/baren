# Class-based text tables

These 55 inputs target the pdfTeX class profile with Computer Modern. The original uses the pinned LaTeX format in DVI mode. Its loader, class and size file digests, source bytes, exit status, selected traces and errors are recorded in `expected.json`.

The 47 supported cases use the live alignment templates for text cells, including paragraph columns and nested tables. They cover spanning cells, partial and double rules, omitted templates, star widths, signed tabskip, pre-class lookups and explicit definitions, running heads, assignment scope, strut dimensions, surrounding math, box copies, deferred writes and font changes across paragraphs. The standalone case is compared through DVI geometry without a box trace.

Six malformed inputs are rejected by both engines. Two valid inputs exercise explicit limits. One injects an extra math atom into the wrapper around the table. The other leaves a vertical box callback active during standard page output. Both must report an error. The compact and Japanese table adapters, multipage tables and arbitrary alignment variants have separate scopes.

```sh
python3 Tools/verify_text_tabular_template.py \
  --cli "$CLI" --wasm "$WASM" \
  --texmf-dist /tmp/baren-reference/039/profile \
  --keep "$NEW_OUTPUT/text-tabular-template"
```

The verifier checks the original DVI geometry and the selected `TB=` messages. Supplying the matching Wasm executable also compares the complete document and auxiliary data or the complete stopped diagnostic with entry paths normalized.
