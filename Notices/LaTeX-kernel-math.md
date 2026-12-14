# LaTeX mathematical format definitions

The math group allocator and its alias in `EngineMathFormat.swift` adapt `ltalloc.dtx` using the existing kernel register allocator. The macro observes the current engine limit at allocation time.

The mathematical symbol codes, selected standard macros, and font assignments in `EngineMathFormat.swift` follow LaTeX base's `fontmath.ltx` and `latex.ltx`. The original definitions are by The LaTeX Project, Frank Mittelbach, Rainer Schöpf, and other original contributors. Baren reorganizes these definitions as Swift format initialization that creates token lists AMS packages can save, inspect, and redefine. It does not distribute replacement files under the original LaTeX filenames.

The supplementary binary and relation slots in `MathSymbols.swift` adapt the `fontmath.ltx` declarations from `fontdef.dtx`. The robust `\stackrel` macro is adapted from `ltmath.dtx`. Baren stores it as TeX tokens so later definitions and aliases remain observable.

The `eqnarray`, `displaylines`, `displ@y`, line-ending, and equation-number macros derive from `ltmath.dtx`; font-substitution declarations and encoding-specific lists derive from `ltfssbas.dtx`; composite-character declarations derive from `ltoutenc.dtx`. These ported definitions retain the same license.

The old-style font switch and math alphabet grouping controls adapt `ltfntcmd.dtx` and `ltfssdcl.dtx` (`\@fontswitch`, `\math@bgroup`, `\math@egroup`, and initial group selection). The controls remain redefinable and the family selection is stored in Swift.

Baren adapts the fixed delimiter commands and math atom wrappers from `fontmath.ltx` and `latex.ltx`. The protected floor, ceiling, brace, angle, vertical bar and backslash definitions in `EngineMathFormat.swift` share the small and large glyph codes with `MathCM.swift`. `EngineMathDeclarations.swift` adapts `DeclareMathAccent` and the robust accent binding from the generated `latex.ltx` (`ltfssdcl.dtx`). The Swift math setup models the format's `\mathversion` invalidation, `\glb@settings`, and the live `\every@math@size` hook. AMS packages used in integration tests are read unmodified from the external tree.

LaTeX base is distributed under the LaTeX Project Public License 1.3c or later. Baren maintains these modifications and is the contact for changes and bug reports. Tests that execute original classes or packages use a separately installed TeX Live tree.

- [Complete LaTeX base distribution](https://ctan.org/pkg/latex-base)
- [Referenced release](https://github.com/latex3/latex2e/tree/release-2024-11-01-PL2/base)
- [LPPL 1.3c](https://www.latex-project.org/lppl/lppl-1-3c/) and [retained license text](LPPL-1.3c.tex)
