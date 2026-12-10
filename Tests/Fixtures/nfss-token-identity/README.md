# NFSS request token identity

Packages compare NFSS request macros with `\ifx`. The letters in `\f@family`
therefore retain their category codes when a family is requested or selected.
A typewriter punctuation dispatcher must choose the original typewriter slots
when the requested family has the same meaning as `\ttdefault`.

The fixtures cover direct and nested family requests, expanded family defaults,
letter versus other-category tokens, local restoration, family hooks, the
ordinary defaults restored by `\normalfont`, encoding updates, and physical
face selection. An unexpanded family control may be defined before
`\selectfont` loads the physical face.

`punctuation-dispatch.tex` uses the category-sensitive family test used by code
listing packages. Its characters remain in `cmtt9`; the test does not replace
missing companion fonts with unrelated glyphs. General series/shape merging,
new TS1 fonts, arbitrary font substitutions, and complete listing-package
support are outside this fixture family's scope.

The original accepts `negative/unsupported-companion.tex`, which explicitly
requests a TS1 typewriter symbol. Baren continues to reject that separate
unsupported font request. Both Native and Wasm must retain the complete same
diagnostic after the recorded CLI entry-path relocation.

`expected.json` contains frozen original LaTeX traces, source and metric hashes,
and the original DVI glyph and rule records. Run `Tools/verify_nfss_token_identity.py`
with the pinned reference profile, a Native CLI, and optionally the corresponding
Wasm module. The verifier requires exact DVI geometry and complete Native/Wasm
document and auxiliary equality.
