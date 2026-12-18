# NewTX and TeX Gyre metrics

Baren uses a modified set of metric tables for TeX documents that select
NewTX with the TeX Gyre text companions. The tables are maintained by the
Baren contributors. Please report defects in this conversion to Baren.
The original authors do not maintain this derivative.

## Original distributions

The source packages are available from the [TeX Live 2024 final
archive](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/archive/).
Use the package and documentation archives listed below. These archives
contain the original files. No local TeX installation is required.

| Source | Version and license | Archives |
| --- | --- | --- |
| [NewTX](https://ctan.org/pkg/newtx) by Michael Sharpe | 1.756, revision 73393, [LPPL 1.3](https://ctan.org/license/lppl1.3) | [newtx.tar.xz](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/archive/newtx.tar.xz) and [newtx.doc.tar.xz](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/archive/newtx.doc.tar.xz) |
| [TeX Gyre](https://ctan.org/pkg/tex-gyre) Heros and Termes, extensions by B. Jackowski and J. M. Nowacki for the TeX users groups | 2.501, revision 68624, [GUST Font License](PSNFSS-Times/GUST-FONT-LICENSE.txt) under [LPPL 1.3c](LPPL-1.3c.tex) or later | [tex-gyre.tar.xz](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/archive/tex-gyre.tar.xz) and [tex-gyre.doc.tar.xz](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/archive/tex-gyre.doc.tar.xz) |

## Changes and reproduction

[NewTX-metrics.json](NewTX-metrics.json) identifies each input by path and
SHA-256. `BarenNewTXMetrics.bin` is an application-specific table derived
under the corresponding licenses above. Each entry retains a DVI lookup
name, checksum, design size and numeric tables. The generator removes the
TFM file and header length fields, descriptive header words and padding.
It adds a common notice, per-record lengths and ASCII keys. Baren reconstructs
the two-word numeric header when reading a record. The packed Swift form is
a lossless Base64 encoding of the aggregate. The TeX names remain references
to the original external fonts. These data contain no outline, font program,
package code or sample document.

Extract both runtime archives into the same empty directory, preserving the
`fonts` subtree. From the repository root, use Python 3.11 or newer.

```sh
python3 Tools/build_newtx_metrics.py /path/to/texmf --check
python3 Tools/generate_packed_resources.py --check
```

To regenerate the metric file, omit `--check` on the first command. Check any
change in the original source manifest, length and digest before regenerating
the packed resources. A source mismatch is an error.

## Optional local display data

The metric archive does not carry glyphs. To prepare a local display
catalog, add [txfonts.tar.xz](https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2024/tlnet-final/archive/txfonts.tar.xz)
(revision 15878) to the same extracted tree. Its map and `txsyc.pfb`
are needed by the `ntxsyc` virtual font. See [TX fonts](https://ctan.org/pkg/txfonts)
for the original package. [NewTX-display.json](NewTX-display.json) pins
the additional paths and SHA-256 values. The builder reads those files and
the 28 metric inputs, including four T1 text faces. It does not download or install anything.

```sh
python3 Tools/build_newtx_display.py /path/to/texmf --output /path/to/newtx-local.json
```

Choose a new output path outside the source tree. With fontTools 4.69.1
the 28-face catalog is 3,861,655 bytes with SHA-256
`16abd3b07ded490b9af9abbad05fa4a0cd0b44ed1b47043580e050ad31945ddb`.
A mismatch stops generation. Exporters also accept the previous 24-face
catalog (3,136,599 bytes, SHA-256
`b27011d8cfa9896ebddf21bef96951240d15e43581f7bc33f3f8b8801b2b802b`)
for its original faces. Regenerate it to use T1 Regular, Bold, Italic and
BoldItalic with tabular lining figures.

The builder checks the physical font and encoding named by the
map. For each supported single-glyph VF packet it resolves the font, slot
and horizontal movement in 12.20 units. It converts Type 1 geometry to SVG
paths and locally named OpenType variants for selectable text.

Pass the verified file explicitly to each exporter. A PageDocument alone
cannot request a file. Static export reads the document and rebuilds
the glyphs from trusted assets, ignoring scripts in the input HTML.

```sh
baren build main.tex --font-profile computer-modern --newtx-catalog /path/to/newtx-local.json -o build
python3 Tools/render_pages.py build/pages.json -o preview.html --newtx-catalog /path/to/newtx-local.json
node Tools/prerender.mjs preview.html -o static.html --newtx-catalog /path/to/newtx-local.json
```

Swift callers can use `NewTXDisplayCatalog(data:)` and
`Baren.html(document, newTX: catalog)`. The catalog enables display only.
It supplies neither a LaTeX installation nor new commands to the compiler.

To compare the exported glyphs and static HTML from Swift and Python,
use a native CLI and Node.js. The check also verifies that failed exports
preserve the last successful build. It uses a temporary directory.

```sh
python3 Tools/verify_newtx_export.py --cli /path/to/baren --newtx-catalog /path/to/newtx-local.json
```

**Keep this catalog local.** The source fonts carry separate notices, including
GUST, GPL and other terms. The generated catalog and HTML using it contain
font data. Check the original package and individual font notices before
sharing generated documents or bundling assets in an application. The
catalog is not part of Baren's source distribution or its MIT license.
