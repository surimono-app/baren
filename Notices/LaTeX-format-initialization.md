# LaTeX definition checks and format initialization

`Sources/BarenCore/EngineFormatInitialization.swift` is a modified version of ordinary macros in the LaTeX Project's `latex.ltx`, originating in `ltdefns.dtx`, `lterror.dtx`, `ltspace.dtx`, and `ltfiles.dtx`. The definitions are embedded in Baren's kernel under a Baren-specific Swift filename, distinct from the original files.

- Original work: LaTeX2e, The LaTeX Project.
- Copyright: Copyright (C) 1993–2025 The LaTeX Project and any individual authors listed elsewhere in the original file.
- Original file: `tex/latex/base/latex.ltx`.
- Pinned SHA-256: `8420904f06764a8cc2ec81e13215c22fec8e599c269160dcc02ad84507851f32`.
- Ported initial definitions: `@qend`, `@qrelax`, `@ifdefinable`, `@@ifdefinable`, `@rc@ifdefinable`, `@eha`, `@ehb`, `@notdefinable`, `restorecr`, and `normalsfcodes`.
- License: LaTeX Project Public License 1.3c or later; see [LPPL-1.3c.tex](LPPL-1.3c.tex).
- Complete original source: [LaTeX2e release-2024-11-01-PL2](https://github.com/latex3/latex2e/tree/release-2024-11-01-PL2/base).

The port preserves the public definitions and expansion order while embedding them in Swift source. The document-start logic in `EngineExecution.swift` implements the original initialization sequence in Swift: it saves the current meaning of `frenchspacing` or `nonfrenchspacing` only when `normalsfcodes` has the same meaning as `@empty`.

Baren maintains the modified definitions and is the contact for changes and bug reports. Baren's MIT license does not replace the license of these original portions.
