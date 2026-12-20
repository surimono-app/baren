# Hyperref driver declarations

Baren recognizes a fixed subset of the DVI and direct PDF declarations
produced by the [Hyperref Bundle](https://github.com/latex3/hyperref),
v7.01l (2024-11-05). The complete source is available from
[CTAN](https://ctan.org/pkg/hyperref). These are the reference files in the
test distribution, with SHA-256 checksums.

- `hpdftex.def` from `hyperref.dtx`, option `pdftex`, `c5d4e2194b20ce6e01f9032fe69d82687491c6073d9a69a0c086e25922109fcf`.
- `hdvips.def` from `hyperref.dtx`, option `dvips`, `1935d501dee9b1f804feb76402c2502838392e075d7b12f3b63442e2b38ae14b`.
- `pdfmark.def` from `hyperref.dtx`, `6bfdb0517f83d1803f9f35b9fd0889dab48c0dfe3d0f071728c8a98e56256950`.

The fixed PostScript declarations in the driver and regression inputs
are sequences emitted by the original macros. Baren preserves those bytes
as constants and parses a finite set of position operations, outline entries
and page label ranges, along with internal link annotations and their line
endpoints. Baren implements the numerical calculations and
navigation checks independently in Swift. These files
are part of Baren. They do not replace or install the upstream package.

Copyright 1995–2001 Sebastian Rahtz, with portions written by David Carlisle
and Heiko Oberdiek, 2001–2015 Heiko Oberdiek, 2016–2019 Oberdiek Package
Support Group, 2019–2024 LaTeX Project.

The upstream work is maintained by the LaTeX Project and distributed under
the LaTeX Project Public License, version 1.3 or later. See the
[included LPPL 1.3c](LPPL-1.3c.tex). The Baren adaptations of these declarations
are distributed under LPPL 1.3c or later and maintained by the Baren project.

## XMP metadata

The six dvips packet records are based on DVI output observed with
[hyperxmp](https://ctan.org/pkg/hyperxmp) v5.13 (2024-03-17), copyright
2011–2023 Scott Pakin. The SHA-256 digest of the reference hyperxmp.sty is
24fdc66d629c408d88dd699467446b621a8a726c561d86d580670931f702c86d.
The original package and source are available from CTAN under the
[LPPL 1.3c or later](https://www.latex-project.org/lppl/lppl-1-3c/).
Baren maintains the adapted driver records under the same license.
Baren emits the packet bytes as a hexadecimal string and does not install
or distribute the original package.
