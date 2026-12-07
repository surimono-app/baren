# Finite DOCVIEW compatibility cases

These small manuscripts exercise the document-open settings emitted by the
hyperref dvips driver. The expected values in `expected.json` were observed
from the original pdfTeX DVI, converted by dvips and Ghostscript, then read from
the resulting PDF Catalog and OpenAction. The reference engine, format, input
files, and additional system dvips prologs are identified in that file.

The supported cases cover field order, compact slash names, repeated shipped
declarations, omitted fields retaining an earlier declaration, page 2, nullable
view operands, finite fractional coordinates, box copy and discard, unboxing,
and a text box in math. The declared destination uses PDF default user space.
The numeric operands are normalized to the observed PostScript binary32 real
and its six-or-nine-significant-digit PDF representation. High-precision input,
leading-dot values at the token limit, and underflow are compared separately.
The public metadata contains those canonical PDF operands; the PDF bridge
retains all nine significant digits without changing its global writer policy.

A raw PostScript DOCVIEW in pdfTeX's direct PDF profile has no Catalog effect;
Baren applies the special only for its explicit `latex`/DVI profile.

Four original-valid cases retain explicit implementation boundaries: duplicate
fields, Page without View, View without Page, and a destination outside the
shipped page range. Unknown PostScript, actions, external files, dictionaries,
procedures, other pdfmarks, first-page driver programs and observable shipout
layers are not admitted by this parser.

Run the independent comparison with a fixed TeX tree and a native CLI:

```sh
python3 Tools/verify_document_view.py --cli /path/to/baren \
  --texmf-dist /path/to/reference/texmf-dist --keep /path/to/new-evidence
```

Add `--wasm /path/to/baren.wasm` to compare document JSON, auxiliary outputs and
explicit unsupported diagnostics. The physical DVI comparison and actual PDFs
from Baren DVI are checked separately from PDF post-processing. Successful
post-processing does not stand for a fresh WebKit print or application test.
