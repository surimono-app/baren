# Roman body series declarations

These fixtures exercise `bfseries` and `mdseries` in non-Japanese OT1 roman body text after a package wraps the public NFSS loader. They independently observe the global default and family default meanings, update hooks, declaration hooks, delayed series requests, font pickup and group boundaries.

The fixed original is the immutable LaTeX profile identified by `expected.json`. Its macro meanings, trace order, physical DVI positions and drawing structure remain the oracle. The `latex` entry also reexports actual DVI; both compiler entries compare the entire Native/Wasm document and auxiliary output. A successful finite fixture does not certify a complete manuscript or general NFSS support.

## Deferred default controls

A declaration asks for `fontseries` with a family-default control token. That token remains in `delayed@f@adjustment` through the declaration hook. A hook may therefore change the eventual series, append another request, or cancel the pending request through `normalfont`. Eagerly expanding the default to `bx` would lose these effects.

The original default-update helpers use `ifx` meaning equality. The initial `bfdefault` is a long macro containing `b` followed by `@empty`, while the roman family default is `bx`. Changing that global default to a plain macro containing `b` is a meaningful update even though its expanded text is unchanged. An unsupported physical `b/n` request remains a rejection; it is never rendered as `bx/n`.

## Boundaries

The finite adapter does not implement general family switching, shape merging, substitution, the `DeclareFontSeriesDefault` API or every preamble initialization stage. Existing callback-free selection paths remain separate. If newly exposed default/helper meanings or hook code would have an effect outside the finite adapter, that input must stop explicitly rather than skip the effect.

The original input and original observations of legacy roman acquisition cases remain unchanged. Two legacy boundaries, direct `bfseries` and `bfseries` after a pending literal request, become supported only after comparison with those same frozen traces and physical DVI output.
