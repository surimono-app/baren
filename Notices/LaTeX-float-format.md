# LaTeX float, heading, and footnote definitions

The TeX float and caption macros in `EngineFloats.swift`, and the post-heading hooks and format-date comparisons in `EngineStandardClasses.swift`, are Baren ports of definitions in LaTeX base's `latex.ltx`. Their original sources include `ltfloat.dtx`, `ltoutput.dtx` (including `\suppressfloats`), `ltboxes.dtx`, `ltsect.dtx`, and `ltclass.dtx`. Baren's float definitions call its Swift page builder. The adapted \@float and \@dbflt dispatchers preserve the class hook around \@xfloat; native markers track spanning selection and width handoff. Baren maintains these modifications and is the contact for changes and bug reports.

The class-specific `\@setnobreak` and `\outer@nobreak` behavior is adapted from `ltfloat.dtx`. Baren closes any paragraph started by the final action before leaving the simulated float box group. The stock reset continues to use the ordinary font and minipage setup.

The upstream copyright statement is Copyright (C) 1993–2025 The LaTeX Project and any individual authors listed elsewhere in the original file. Definitions ported from these sources retain the LaTeX Project Public License 1.3c or later.

- [Complete LaTeX base distribution](https://ctan.org/pkg/latex-base)
- [Referenced LaTeX2e release](https://github.com/latex3/latex2e/tree/release-2024-11-01-PL2/base)
- [LPPL 1.3c](https://www.latex-project.org/lppl/lppl-1-3c/) and [retained license text](LPPL-1.3c.tex)

The standard footnote, superscript, and box-interface macros in `EngineFootnotes.swift` also contain ports from LaTeX base. The local `minipage` insertion text is adapted from `ltboxes.dtx` and its alphabetic mark from `ltfloat.dtx`. Japanese-format footnotes derive from pLaTeX and retain its BSD 3-Clause terms. Their original copyright and license statements are in [pLaTeX-footnotes.txt](pLaTeX-footnotes.txt).
