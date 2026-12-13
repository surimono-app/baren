# Literal name fragments and delimited arguments

The eight complete articles cover runtime aliases for the name terminator,
active-character rebinding, names assembled across frames, empty and repeated
parameters, lookup without definition, embedded spaces, category-sensitive
separators, nested groups and overlapping delimiter prefixes. The four
negative articles exercise an outer macro defined after the caller, a
paragraph in a short argument, an unexpandable token and a runaway scan.

The original pdfTeX run supplies the trace, rejection and physical page
expectations. Each accepted page is rebuilt with the pinned engines. The
driver checks native and Wasm output, including auxiliary files, and decodes
the exported file separately in DVI mode. A changed input, original page,
font metric, engine or format fails the check. Performance measurements are
separate from these correctness checks.

Run with the same fixed distribution as the other macro suites.

```sh
for mode in pdflatex latex
do
  python3 Tools/verify_control_name_fragments.py --cli "$CLI" --wasm "$WASM" \
      --texmf-dist "$TEXMF_DIST" --latex-engine "$mode"
done
```
