# Finite roman NFSS acquisition

These inputs isolate direct OT1/cmr/m/n and OT1/cmr/bx/n font acquisition after document initialization. The current public loader executes inside its real acquisition group. A cache hit reuses the existing font without adding a loader invocation. Textual size keys remain distinct, while a physical font retains its shared hyphen character.

The finite scope includes the original roman `gen*` declarations, direct physical names, nearest declared sizes, local and global side effects, `aftergroup`, preamble cache hits, and later shape declarations. Generated names retain the textual size before the TeX filename scan. That scan supplies the `.tfm` extension itself, so a generated `cmr9.00` selects the physical `cmr9` instance while its NFSS request key remains distinct.

Literal `\fontseries{m}` and `\fontseries{bx}` requests retain their deferred token program. The current series changes only when selection executes the original merge and normalization helpers. Each selection with pending requests invokes the current loader in the `maybe@load@fontshape` group, including an already acquired font. A later cache miss performs the separate acquisition callback. The fixtures observe multiple requests, cache hits, group restoration, saved series, normalization scratch macros, and the fixed token-register identity.

Successful cases restore the public loader before standard page output. Series-default declarations such as `bfseries`/`mdseries`, shape adjustment, nonliteral deferred requests, substitutions, changed extraction/family programs, and changed page-output loaders remain explicit boundaries. Directly defining an NFSS request field in the bold cases isolates acquisition; it does not claim support for the separate `bfseries` adjustment stage or the complete listings manuscript.

`expected.json` contains observations from the pinned reference executable, immutable profile, and logical format path. The verifier checks the full traces, original DVI positions and structure, Native/Wasm documents and auxiliary data, and complete boundary diagnostics.
