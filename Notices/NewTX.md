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
