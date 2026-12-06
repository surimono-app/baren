# Math-alphabet bindings

These unchanged inputs and their observations are pinned to pdfTeX 1.40.26, LaTeX 2024-11-01 patch level 2 and l3kernel 2025-01-18. The source hashes, input hashes, original exits and trace lines are in `expected.json`. `paintedFonts` is extracted from the original DVI, independently of Baren.

The inputs distinguish an independent math alphabet from an alphabet bound to a shared symbol font. They cover ordinary and robust wrapper replacement, repeated symbol bindings, transitions between the two forms, changes after a preamble box has already used an alphabet, resetting the bold version, and keeping another alphabet's shared font unchanged. An ordinary existing command is accepted by `DeclareSymbolFontAlphabet` under the original private-name check but rejected by `DeclareMathAlphabet`.

The `euscript-mathrsfs-load.tex` input loads the unchanged `euscript` package with its `mathscr` option followed by `mathrsfs`. Its body contains ordinary text. Passing this input establishes the package declaration path, not RSFS glyph rendering or full manuscript compatibility.

Applying `SetMathAlphabet` directly to an alphabet bound to a shared symbol font is an explicit unsupported boundary. These inputs do not establish every NFSS recovery callback, private kernel representation or grouped declaration behavior.

`Tools/verify_math_alphabet_bindings.py` repeats the original observations, compares complete physical DVI fields, and optionally checks native/Wasm document and auxiliary equality. Swift tests additionally compare the original DVI font names, including the case that prints two alphabets using different families.
