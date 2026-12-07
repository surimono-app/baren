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
The numeric operands accept at most six significant decimal input digits.
Nonzero binary32 values must have an absolute magnitude from 0.0001 to 999,999;
values that underflow to zero retain that observed zero. Within this domain,
operands use the observed six-significant-digit PDF representation.
Longer input precision and smaller nonzero values are explicit boundaries:
independent original-driver observations found different decimal parsing and
exponent-format rounding there. The original observations remain unchanged
when a case is classified as unsupported. Leading-dot values, decimal parsing
midpoints, normal/subnormal tiny values and underflow are compared separately.
The public metadata contains those canonical PDF operands; the PDF bridge
retains the accepted operands without changing its global writer policy.

A raw PostScript DOCVIEW in pdfTeX's direct PDF profile has no Catalog effect;
Baren applies the special only for its explicit `latex`/DVI profile.

Original-valid cases retain explicit implementation boundaries for the numeric
domain above, duplicate fields, Page without View, View without Page, and a
destination outside the shipped page range. Unknown PostScript, actions, external files, dictionaries,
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
