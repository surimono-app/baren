# NFSS and hyperref reference inputs

These inputs have fixed expected traces captured from LaTeX 2024-11-01 patch level 2, expl3 2025-01-18, and pdfTeX 1.40.26. They cover encoding state and string conversion in the standard profile; they do not establish complete PDFmark or link-annotation support.

| Input | Behavior | Trace lines |
| --- | --- | ---: |
| `encoding.tex` | Requested and current values, defaults, character-command dispatch, redeclaration, group restoration, and fallback expansion. | 27 |
| `selection.tex` | Size updates even without a size change, followed by encoding updates. | 10 |
| `selection-hook.tex` | Persistent and next-use hook order, size updates, encoding updates, and one-time consumption. | 5 |
| `skewchar.tex` | Loaded mathematical families and sizes, unset families, integer assignments, and expressions. | 7 |
| `fallback-edef.tex` | Expansion of uncached default commands with arguments inside `edef`. | 6 |
| `metadata.tex` | Metadata and accent/symbol conversion to UTF-16BE through the original hyperref input. | 7 |

Each `.expected.json` contains frozen reference observations. Do not replace these values with implementation output to make a test pass. `metadata.tex` is a preamble fragment that loads the original package with `RequirePackage`; it is not a complete linked-document fixture.
