# Exact binary PostScript RGB

These fixtures cover the eight colors that use only literal `0` and `1`
channels in `ps: R G B setrgbcolor`. Baren also accepts unsigned decimal
channels such as `.25`, `0.5` and `1.0`. Each has zero or one digit before
the point and one to sixteen after it. The decimal value must be in [0, 1].
The paint record keeps the binary32 value when the eight-bit projection
would lose precision.

ASCII space, tab, carriage return, line feed and form feed separate tokens.
The complete payload is limited to 128 UTF-8 bytes. Signs, exponents,
comments, extra operands and additional operators remain unsupported.
The separate `ps::` PGF grammar is unchanged.

Under the `latex` profile, raw RGB changes the physical ink without changing
dvips' logical color stack. A later color push, pop or set restores the
appropriate logical ink, including a repeated set of the same color. Each
page begins with the logical color preserved by dvips' prescan. Saved boxes
retain color events until they are actually painted; copies execute them
again, and discarded boxes have no effect.

The standard `pdflatex` profile keeps a typed but inactive event, matching
original direct PDF behavior for this finite grammar. It does not silently
accept malformed raw commands. The pTeX/upTeX profiles,
graphics-rotation combinations, arbitrary `gsave/grestore`, and raw RGB
inside an active PGF drawing section retain explicit diagnostics. Raw RGB
inside a suspended translation-only PGF text box is restored by `pgfr`;
that original-driver comparison is in `pgf-text-box/rgb-in-text.tex`.

The four fixed inputs cover all eight colors, rules, repeated logical color
setting, saved/copied/consumed/discarded boxes, page resets and direct-PDF
no-effect behavior. Their original observations are frozen in `expected.json`.
The palette independently verifies black, white, cyan, magenta and yellow
as well as red, green and blue. Existing raw-black expectations are unchanged.

`Tools/verify_postscript_rgb.py` compares original DVI geometry in integer
scaled points, original PDF glyph/rule ink, normalized DVI re-export,
HTML's embedded document and the renderer's SVG positions, ink and paint
order. `--wasm` also checks the complete document and auxiliary state
against Native. No tolerance is added to geometry or to the eight colors.
PDF ink is independent of the DVI collector's finite raw-state model.

The original runtime, profile, font, format and driver recipe is the same
as the [raw-black fixture](../postscript-black/README.md). In particular,
the profile must be mounted read-only at `/tmp/baren-reference/039/profile`
to reproduce its pinned format bytes. Use that README's `bwrap` command,
substituting `Tools/verify_postscript_rgb.py`, with `--cli`, `--texmf-dist`,
`--driver-dist`, optional `--wasm` and `--keep` as appropriate. A checkout or
binary under `/tmp` must also be bound back into the fresh namespace.

These cases do not establish fractional RGB accuracy, arbitrary driver
support, direct-PDF PGF rendering or new browser-printed PDF equivalence.
