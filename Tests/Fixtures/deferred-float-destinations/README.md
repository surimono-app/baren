# Destinations on deferred float pages

These single-column inputs exercise the live clear-page selection loop with
real LaTeX labels. Each case is run against the unmodified pdfTeX format in
DVI and PDF mode. The reference also runs a DVI-only probe that inserts a
nonpainting special immediately before each original label. The decoder
uses the transformed physical DVI position, including a landscape rotation.
The probe must preserve the original trace, auxiliary records and page
geometry. No PostScript is executed.

The frozen observations in `expected.json` came from the Debian pdfTeX and
the read-only reference profile identified by the recorded SHA-256 values.
They contain integer sp geometry, label occurrences in physical order and
the actual page numbers from the original writes. Recheck both output
profiles and Native/Wasm with:

```sh
python3 Tools/verify_graphics_drivers.py --cli "$BAREN" --wasm "$BAREN_WASM" \
  --texmf-dist "$REFERENCE_TEXMF_DIST"
```

- Inline, vertical and nested labels follow a repacked, saved, rotated or
  reordered box. A discarded box contributes neither a label nor a write.
- In the double-label case both definitions ship in order. The first
  destination and both auxiliary writes are retained. If a later body
  definition has already shipped ahead of its deferred original, the live
  selector stops explicitly. It cannot change a page that has already shipped.
- A duplicated box containing the same physical target is an explicit
  unsupported boundary. The reference has both writes and both probes.
  Baren must return its duplicate-destination diagnostic without publishing
  a document, including when replayed through Wasm.
- The DVI exporter uses PDF default space for its own destination specials.
  Check their exact serialization separately from the original sp positions.
  The PDF-mode check covers driver selection, traces, label writes, geometry
  and portability. It does not compare rasterization or PDF coordinates.

These cases do not stand in for the raw hyperref PostScript protocol.
