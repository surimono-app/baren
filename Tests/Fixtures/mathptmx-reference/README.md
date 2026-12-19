# Original math-font reference measurements

This fixture records reference LaTeX behavior for CM, PSNFSS mathptmx, and
mathptmx with slanted Greek. It is not a renderer feature test. Source, pinned
dependency hashes, semantic traces and DVI geometry hashes are recorded here;
this fixture directory contains no DVI, TFM, VF, outlines, or TeX
distribution bytes. The compiler separately embeds the four PSNFSS math
metrics described in Notices/PSNFSS-Times/Original-PSNFSS.md.

A readback requires retained evidence from the recorded original configuration
and the matching local TEXMF assets. Each named fixture is copied unchanged into
a pristine `<case>/reference/main.tex` and typeset there using the designated
pdfTeX LaTeX DVI format, with `-no-shell-escape -interaction=nonstopmode
-halt-on-error`, `SOURCE_DATE_EPOCH=1735689600`, `FORCE_SOURCE_DATE=1`
and `TZ=UTC`.
Keep standard output as `stdout` and original output as `main.dvi`. The tool
does not launch TeX itself. It verifies a retained run; it does not prove the
reviewer reran the original program. The executable/format digests and run
settings are declared provenance. This invocation does not rehash that
executable or format, so its report explicitly sets
`referenceBindingsVerified: false`. It does compare all selected TEXMF
pins (including metric pins for fonts not seen in the shipped DVI). The
pin list is not a list of every file opened by TeX. An arbitrary TeX
installation is not expected to reproduce the captured bytes.

Run `python3 Tools/verify_math_font_reference.py --retained /path/to/evidence
--texmf-dist /path/to/texmf-dist`. In addition to the unchanged source hash and
the original DVI hash, the tool checks exact semantic trace, virtual font names
and sizes, font-specific slots, advances, DVI-relative scaled-point positions,
rules, and paint order. The expected numeric DVI geometry was independently
extracted from DVItype's original trace. A missing or changed source, metric or
reference output fails rather than searching for a substitute.

These exact original files contain the fixed inert LaTeX dvips header
declaration. The numerical profile admits only that DVI special and does not
execute it. In particular it refuses an empty special, which the general DVI
importer otherwise records as a zero-sized rule in paint order. That negative
is a synthetic control, not a behavior observed in the original fixtures.

The tool does not expand virtual font packets, select physical outline
substitutes, render pages, or supply font licensing rights. Its report always
sets `rendererVerified: false`. The verification runs independently of the
compiler's font selection.
