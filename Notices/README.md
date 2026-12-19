# Font provenance and reference inputs

`Sources/BarenCore/Resources/cmunrm.otf` is an unchanged Computer Modern Unicode Roman distribution file. Its original copyright statement and complete SIL Open Font License 1.1 are retained in `CMU-Fonts-OFL.txt` beside it. The upstream project is <https://cm-unicode.sourceforge.io/>.

`cmunbx.ttf` and `cmunsl.ttf` are unchanged Computer Modern Unicode Serif Bold and Serif Slanted files from Debian `fonts-cmu` 0.7.0-5. `barenbold.tfm` and `barenslanted.tfm` derive their advances from the printable ASCII glyphs of those fonts. The fonts and derived metrics retain the OFL. [CMU-Debian-copyright.txt](CMU-Debian-copyright.txt) records the original component-specific copyright statements; the separate Debian packaging terms do not change the font license.

| File | SHA-256 |
| --- | --- |
| `cmunbx.ttf` | `82d500c7092f44de9de332b8ffdc16a6e7ce5b042832b7aa0203a6cea8f4f263` |
| `cmunsl.ttf` | `9332eadf9b800f1a68ccb11de518e3dfea9a6b99c2df7054156e21c924365f94` |

`barenroman.tfm` is a Baren-specific metric file derived from the printable ASCII advances of the bundled OTF. Its specimen height and depth values are fixed; it is not an original Computer Modern TFM. [Tools/build_metrics.py](../Tools/build_metrics.py) contains the generator. Generated HTML includes the OFL for the embedded fonts.

Most small reference manuscripts and supporting classes in this repository were written for Baren. Original third-party files are identified by their retained headers and notices. Reference comparisons that require distribution files such as `article.cls` read them from a separately installed TeX tree.

The fixed PGF dvips setup declarations, original source hashes, retained
LPPL 1.3c terms, and bounded export behavior are documented in
[PGF-standard-prologs.md](PGF-standard-prologs.md).

## EC and Text Companion

`BarenCompanionMetrics.bin` and `BarenCompanionDisplay.json` derive from the EC font metrics and METAFONT output by Norbert Schwarz and Jörg Knappen. Derived display fonts use names beginning with `BarenCompanion`. Baren maintains these derivatives and is the contact for changes. Font metadata records their source, and generated HTML includes the EC terms.

See the [upstream package](https://ctan.org/pkg/ec), [retained license](../Sources/BarenCore/Resources/EC-Fonts-License.txt), and [display generator](../Tools/build_companion_assets.py).

The 172 unchanged EC TFM files for T1 Roman, sans and typewriter text and `BarenECDisplay.json` are covered by the [EC notice](EC/README.md), which includes the complete original distribution. `BarenEC` display outlines follow black-pixel boundaries from the unchanged METAFONT sources at `ljfour`, 600 dpi. Original TFM measurements are not substituted with another font's metrics. The source hashes are listed in [EC-text-TFM.sha256](EC-text-TFM.sha256) and [EC-text-display-sources.sha256](EC-text-display-sources.sha256).

## Other font families

The upright medium [BBM fonts](https://ctan.org/tex-archive/fonts/cm/bbm)
by Gilles F. Robert provide the original TFM metrics for the eight designs
from bbm5 through bbm17. BarenBBMDisplay.json contains separately named
WOFF2 derivatives traced from the 600 dpi METAFONT bitmaps. See the
[distribution terms](../Sources/BarenCore/Resources/BarenBBM-License.txt)
and [source hashes](BBM-sources.sha256). To check both metrics and display
data, run a python3 environment with fonttools[woff] and the noninteractive
METAFONT executable on PATH as mf, then run
`python3 Tools/build_bbm.py --texmf /path/to/texmf-dist --check`.
Baren does not bundle the bbm LaTeX macros or font definition file.

Euler Roman `eurm5/7/10` and `eurb5/7/10` use unchanged AMS TFMs and the corresponding original Type 1 files. Their display derivatives use the name `BarenForms`. Original copyright and SIL OFL 1.1 are retained in `AMS-Fonts-OFL.txt`. Source hashes are listed in [Euler-Roman-TFM.sha256](Euler-Roman-TFM.sha256) and [AMS-Type1-sources.sha256](AMS-Type1-sources.sha256).

Harano Aji derivatives, Japanese source data, and regeneration instructions are described in [Japanese-class-fonts.md](Japanese-class-fonts.md).

Latin Modern 2.005 supplies the original TFM measurements, Type 1 outlines, and encoding vectors used by the `BarenLM` display derivatives. Its GUST Font License, source information, and regeneration details are retained in [Latin-Modern/Baren-changes.txt](Latin-Modern/Baren-changes.txt).

The PSNFSS Times and Courier TS1 companion metrics and display outlines are documented in [the TS1 source and rebuild notes](PSNFSS-Companion.md).

The old physical selectors `phvb` and `ptmb` use caller-supplied metrics and separately named TeX Gyre display derivatives. See [DvipsEncoding sources and rebuild steps](Dvips.md).

The twelve OT1 and T1 PSNFSS Courier faces use original metrics and virtual-font programs with separately named BarenCursor display fonts derived from TeX Gyre Cursor 2.609. See [sources, terms and rebuild steps](PSNFSS-Courier/README.md).

The twelve OT1 and T1 PSNFSS Helvetica faces use original metrics and virtual-font programs with separately named BarenHeros display fonts derived from TeX Gyre Heros 2.609. See [sources, terms and rebuild steps](PSNFSS-Helvetica/README.md).

The eight T1 PSNFSS Palatino text faces retain their original `ppl*8t` TFM measurements and VF placement. Their display outlines come from TeX Gyre Pagella 2.501 and use derivative names beginning with `BarenPagella`. They are not represented as identical to the original Adobe or URW Palatino outlines. The original archive, matching versioned license documents, source hashes, and regeneration instructions are retained in [PSNFSS-Palatino/README.md](PSNFSS-Palatino/README.md).

Horizontal positioning data derived from the JFM and VF files of jlreq 2024-10-04 retains the BSD 2-Clause license. The upstream maintainer is Noriyuki Abe. See [jlreq-font-sources.sha256](jlreq-font-sources.sha256) and [jlreq-LICENSE.txt](jlreq-LICENSE.txt).
