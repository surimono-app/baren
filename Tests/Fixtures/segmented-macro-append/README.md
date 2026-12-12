# Shared macro prefixes

These six cases exercise the live two-argument helper whose definition uses
an expanded assignment and an unexpanded copy of the old value. The helper
and target names are arbitrary.

- The first case appends four tokens 2,500 times. It executes the resulting
  program and typesets the count. Copying every prior value would allocate
  12,505,000 replacement tokens for these appends alone.
- The remaining cases check local restoration, saved aliases, an assignment
  during execution of the same macro, mixed parameter characters, empty
  tails and changes of definition. The reference records the observed TeX
  messages for each exact input.
- The engine tests also compare storage addresses, check charges for joining
  short tails and obtaining a contiguous body, and exercise failure at the
  five-million-token boundary. These counts describe the interpreter's
  allocation budget. They do not measure process memory.

Run the check with a TeX Live source tree matching the hashes in
`expected.json`, a native CLI and a Wasm build of the same source.

```sh
python3 Tools/verify_segmented_macro_append.py \
  --cli "$BAREN" --wasm "$BAREN_WASM" --texmf-dist "$REFERENCE_TEXMF_DIST"
```

The verifier reruns the original engine, checks the stored traces and
compares physical DVI positions independently from the trace comparison.
