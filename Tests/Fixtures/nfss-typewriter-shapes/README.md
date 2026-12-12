# Typewriter body shape adjustments

These inputs exercise bounded OT1/cmtt body font requests after a package has
wrapped the NFSS shape loader. The supported requests retain the order of
`fontseries` and `fontshape`, apply the original deferred shape merge, execute
the loader's local group and callbacks, and then acquire the physical font.
The finite shape set is `n` and `it`, with `up` resolving to `n`. The existing
silent `bx/n` substitution is extended to the original `bx/it` to `m/it`
substitution without replacing the requested series with its physical target.

The positive cases cover first acquisition and cache hits, ordered requests,
live literal defaults, group restoration, exact size spellings, direct shape
redeclaration, saved aliases, size changes before selection, and cancellation
of a pending request by `normalfont`. The negative cases retain explicit
diagnostics for other shapes, changed merge programs, arbitrary default
expansion, changed families after a pending request, unsupported global
assignments, and callbacks that hide a changed global font cache in a local
scope. These boundaries are not treated as successful document output.

`expected.json` records unchanged original inputs and traces from the pinned
pdfTeX executable, LaTeX format, package tree and font metrics. The verifier
also compares each supported complete document against the original DVI with
zero-sp position and structural equality, checks classic DVI reexport for the
`latex` entry, and compares complete Native/Wasm documents and auxiliary data
when a Wasm candidate is supplied. This family does not grant whole-manuscript
or Phase A acceptance.

The earlier `nfss-typewriter-series/negative/typewriter-shape.tex` input and its
frozen original observation remain unchanged. It becomes a positive case in
that family's verifier because its italic-then-bold request is now covered by
the bounded adapter.
