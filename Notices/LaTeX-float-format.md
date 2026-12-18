# LaTeX float, heading, and footnote definitions

The TeX float and caption macros in `EngineFloats.swift`, and the post-heading hooks and format-date comparisons in `EngineStandardClasses.swift`, are Baren ports of definitions in LaTeX base's `latex.ltx`. Their original sources include `ltfloat.dtx`, `ltoutput.dtx` (including `\suppressfloats`), `ltboxes.dtx`, `ltsect.dtx`, and `ltclass.dtx`. Baren's float definitions call its Swift page builder. The adapted `\@float` and `\@dbflt` dispatchers preserve the class hook around `\@xfloat`; native markers track spanning selection and width handoff. Baren maintains these modifications and is the contact for changes and bug reports.

Baren adapts the column admission tests and remaining float counts from `ltoutput.dtx` in `FloatAdmission.swift` and `PlacedColumnFloats.swift`. These helpers track the boxes and registers in each column while the page builder controls delivery to the output routine.

`FloatPagePlan.swift` adapts the selection and packing of float-only pages from `ltoutput.dtx`. It preserves the class order of deferred floats and uses the active single- or double-column skips when the page is selected.

The class-specific `\@setnobreak` and `\outer@nobreak` behavior is adapted from `ltfloat.dtx`. Baren closes any paragraph started by the final action before leaving the simulated float box group. The adapted `\@endfloatbox` callback packs the natural vertical box before `\end@float` submits it. Class wrappers can inspect the stock `\@floatpenalty` and read the packed single-column register dimensions. Only that single-column register permits `\unvcopy` of its retained list into another vertical box. Moving or replacing the box before submission is not supported. Two-column, spanning and built-in-class floats expose no such register. The adapted `\@largefloatcheck` is a live callback before admission. The normal clamp and warning apply to ordinary class-owned boxes. Oversize pending floats remain unsupported; packing checks the height before the callback. Previously ignored class overrides now run: copied kernel bodies that close groups directly or access unrepresented registers may therefore stop with an explicit diagnostic. The stock reset continues to use the ordinary font and minipage setup.

For class-owned single-column output, Baren also adapts the inline spacing protocol from `ltspace.dtx`. The opener saves the outer spacing through `\@bsphack`, and a class can restore it with `\@Esphack` after its adjustment. A class may append the packed register to its current list and consume the original box in an explicit output routine. Baren checks the queue order and register return rather than also applying stock placement.

The upstream copyright statement is Copyright (C) 1993–2025 The LaTeX Project and any individual authors listed elsewhere in the original file. Definitions ported from these sources retain the LaTeX Project Public License 1.3c or later.

- [Complete LaTeX base distribution](https://ctan.org/pkg/latex-base)
- [Referenced LaTeX2e release](https://github.com/latex3/latex2e/tree/release-2024-11-01-PL2/base)
- [LPPL 1.3c](https://www.latex-project.org/lppl/lppl-1-3c/) and [retained license text](LPPL-1.3c.tex)

The standard footnote, superscript, and box-interface macros in `EngineFootnotes.swift` also contain ports from LaTeX base. The local `minipage` insertion text is adapted from `ltboxes.dtx` and its alphabetic mark from `ltfloat.dtx`. Japanese-format footnotes derive from pLaTeX and retain its BSD 3-Clause terms. Their original copyright and license statements are in [pLaTeX-footnotes.txt](pLaTeX-footnotes.txt).

The deferred here-float helper in `EngineCustomClearPageFloats.swift` adapts
`\@resethfps` from `ltoutput.dtx`. It retains LaTeX's local placement count,
global box-register update and warning for h-only and !h-only requests.
Class-owned output runs the macro. The native placement path verifies that
the live helper still has its kernel meaning before applying the transition.
