# Single-column deferred float pages

Each file loads the stock landscape package and observes the real float
registers before and after the saved column builder. The ordinary pages
exercise the same two graphics drivers as the landscape pair.

- `mixed-lists` and `next-queue` distinguish allocation order from top,
  bottom and deferred placement. The second queue reuses the changed free list.
- `partial-fit` and `split-column` check type blocking, page count and
  delayed writes at the physical page number.
- `landscape-pair` rotates two float pages, then returns to upright text.
- `after-assignment` and `body-and-mark` check the empty-box callback,
  output marks and the next physical page.
- `saved-copy`, `discarded-write` and `repacked-column` change the actual
  output box. A stored copy retains its operations. A discarded box does
  not write.

The original pdfTeX DVI observations in `expected.json` include the fixture
and distribution hashes, console traces and integer geometry. The direct PDF
driver is checked against its own live trace and the same DVI page geometry.
Run this from the repository root with a fresh optional output directory.

```sh
python3 Tools/verify_graphics_drivers.py --cli /path/to/baren \
  --texmf-dist /path/to/reference/profile --wasm /path/to/baren.wasm \
  --keep /path/to/new-directory
```

Only a complete single-column queue can enter this handoff. Two-column
placement, unsupported insertion material, callbacks that leave a register
unconsumed, and a conflicting pre-existing register remain diagnostics.
A destination in a float with a custom column helper still requires a
navigation handoff. This family does not establish general float placement
or PDF-coordinate equality.
