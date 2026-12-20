# Finite empty Catalog PUT compatibility

These fixed manuscripts measure the empty Catalog update emitted by the
hyperref dvips driver:

```text
ps:SDict begin [ {Catalog}<<>> /PUT pdfmark end
```

The original pdfTeX DVI was converted by dvips and Ghostscript before the
expected values in `expected.json` were recorded. Engine, format, input and
driver-prolog hashes identify the observation environment. The PDF observations
normalize indirect page references, omit the structural page tree and generated
XMP metadata, and retain the remaining Catalog fields and page count. Original
direct-PDF observations separately establish that pdfTeX ignores these raw
PostScript specials.

An empty dictionary leaves the Catalog unchanged. The compiler nevertheless
retains a typed declaration until the containing box actually ships. An unused
or overwritten box contributes no declaration. Copying, consuming, unboxing,
vertical boxes, zero-dimension boxes and a text box in math follow the recorded
original event counts. Captured boxes can ship in a different order from their
creation. DOCVIEW settings before and after the empty update retain their
observed field-merging behavior.

The supported grammar admits ASCII whitespace and literal token delimiters
around `Catalog`, a literal dictionary and `/PUT pdfmark`. The original
`nonempty-language.tex` fixture now carries its frozen `/Lang (en)` value
through the compiler. The input, page observation and both original PDF
catalogs are unchanged. The supported nonempty fields are a short ASCII
language with an optional region and a boolean `/ViewerPreferences` entry
for `/DisplayDocTitle`. Their shipped values and pages are stored in
`dviCatalogPuts`. The last shipped value for each field becomes part of
`documentView`. Empty updates retain their own page list.
The payload is limited to 4096 UTF-8 bytes. At most 1024 declarations may ship.
For empty updates, page JSON stores one-based physical page numbers in
`dviEmptyCatalogPuts`, including duplicates. An empty list is omitted. Classic
DVI reconstructs the fixed trusted payload at the start of each corresponding
page; it does not copy manuscript PostScript or preserve original byte offsets.
Original observations confirm that this relocation preserves the measured PDF
Catalog semantics. The direct PDF profile strips the accepted special without
applying Catalog metadata.

Other dictionary entries, other objects, named actions, unknown PUT names,
dictionary operators and extra executable tokens remain unsupported. Frozen
original observations distinguish inputs accepted by the original driver from
malformed operand lists rejected during PDF conversion. Unknown PostScript is
never treated as an empty update. JavaScript and launch-action strings are also
checked as parser rejections without executing them.

The two additional preference fixtures record the SHA-256 digests of the
LaTeX and pdfLaTeX formats used for their observations in each case.
`language-override.tex` copies a language box across pages, then sets the
opening mode, switches language and requests the title. The other fixture
mixes empty and nonempty declarations and explicitly disables title display.
Both original DVI files were converted through dvips and Ghostscript.

Run the comparison with a fixed TeX tree and fresh evidence directory:

```sh
python3 Tools/verify_empty_catalog_put.py --cli /path/to/baren \
  --texmf-dist /path/to/reference/texmf-dist --keep /path/to/new-evidence
```

Add `--wasm /path/to/baren.wasm` to compare document JSON, auxiliary outputs and
unsupported diagnostics with the Native result. Physical DVI and actual
DVI-derived PDFs are separate checks. HTML metadata retention does not stand
for fresh WebKit printing or application acceptance. Existing DOCVIEW numeric
observations and limits remain unchanged.
