# Explicit NFSS loader macro contract

These inputs compare ordinary TeX changes to `\try@load@fontshape` with the
pinned LaTeX format. Each successful input calls the changed loader explicitly,
loads a real job-local `.fd` file, and restores the public loader before page
output. Prefixes, suffixes, saved aliases, nested calls, caller-group restoration,
`\aftergroup`, current request fields and the family-loaded marker remain
observable in the trace. The final page also has an exact DVI comparison.

`expected.json` records original-engine observations, input hashes, original
source/format/executable hashes and the actual font metric hashes. Run
`Tools/verify_nfss_loader_macro.py` with the identified Native and Wasm pair to
compare those traces, document/auxiliary output and DVI positions/structure.

The `negative/modified-page-loader.tex` input is valid in LaTeX. Baren must
still diagnose its changed loader during standard page output. This fixture
family does **not** accept implicit font acquisition from `\selectfont`, the
textual size cache, delayed series/shape merging, substitution callbacks, or
automatic font acquisition during page output. Preserving that boundary keeps
unimplemented callbacks from being silently omitted.
