# Fixed PGF driver setup declarations

`Sources/BarenCore/PGFStandardPrologs.swift` and the payloads in
`PGF-standard-prologs.json` retain twenty PostScript setup declarations emitted
by the original PGF 3.1.10 dvips driver. Their source copyright statements are:

- Copyright 2019 by Till Tantau.
- CMYK and grayscale shadings adaptation copyright 2019 by David Purton.
- PS-3 shadings, image and opacity masks (fadings), transparency groups and
  blend modes copyright 2020 by Alexander Grahn.

PGF offers its code under the GNU General Public License version 2 or the
LaTeX Project Public License version 1.3c. These retained declarations are
distributed under **LPPL 1.3c**, whose complete text is available in
[LPPL-1.3c.tex](LPPL-1.3c.tex). Baren's MIT license does not replace this license.
Baren maintains the Swift adaptation and is the contact for its changes.

## Original sources and transformation

The complete original work is available from the
[PGF 3.1.10 source release](https://github.com/pgf-tikz/pgf/tree/3.1.10) and
[source archive](https://github.com/pgf-tikz/pgf/archive/refs/tags/3.1.10.zip).
The versioned [license selection notice](https://github.com/pgf-tikz/pgf/blob/3.1.10/doc/generic/pgf/licenses/LICENSE)
applies to these code files:

- `tex/generic/pgf/systemlayer/pgfsys-dvips.def`;
- `tex/generic/pgf/systemlayer/pgfsys-common-postscript.def`;
- `tex/generic/pgf/utilities/pgfutil-latex.def`.

The JSON notice records the exact SHA-256 of each unchanged source file and
of each emitted declaration. The original LaTeX/PGF execution expands these
sources into DVI `!` specials. Baren retains those resulting ASCII payloads
verbatim in a Swift array, assigns stable integer identifiers, and compares
the complete special payload without whitespace or token normalization.
The Swift table and JSON file are Baren-specific derivatives; they do not
replace any file under an original PGF filename.

## Supported behavior

The bounded standard-output layer executes the original box and color-group
structure. Ordinary assignments, immediate writes and next-use hook effects
retain their scope and execution order. A layer may contain empty boxes and
the exact setup declaration nodes. Painted text, rules, paths, delayed I/O,
unsupported metadata and persistent layout changes remain explicit errors.

A setup declaration is retained only when its node reaches the shipped box.
Discarded boxes and unplaced leaders contribute no declaration; copied boxes
retain their copies. Foreground hooks execute before background hooks, while
their shipped declarations follow background, then foreground order. The
document preserves that order across pages, including duplicates, with a
maximum of 1,024 declarations.

Classic DVI export writes the retained declarations on its first page because
dvips collects `!` specials into the document prolog. This preserves the
declaration payloads and document order, not their original DVI byte offsets
or page locations. The native renderer does not execute PostScript. Retaining
the driver setup does not add rendering support for shadings, transparency,
arbitrary PostScript, or arbitrary painted shipout overlays.
