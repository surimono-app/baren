# Third-party notices

Unless otherwise noted, original Baren code is licensed under the MIT License. Ported LaTeX definitions, font software, Unicode data, and other third-party components retain their respective licenses. The MIT license does not replace those notices.

The files below preserve upstream copyright statements, license texts, source identifiers, and the changes made for Baren. Original third-party legal texts remain in their original language. This index does not grant additional rights or replace the component licenses.

| Component | License and notice |
| --- | --- |
| Ported LaTeX2e and LaTeX3 definitions | LPPL 1.3c or later. See [command and format definitions](Notices/LaTeX-command-format.md), [math](Notices/LaTeX-kernel-math.md), [floats and footnotes](Notices/LaTeX-float-format.md), [UTF-8 input](Notices/LaTeX-UTF8-input.md), [format initialization](Notices/LaTeX-format-initialization.md), and [color initialization](Notices/LaTeX-color-initialization.md). |
| Two-column strip and final column output | LPPL 1.3c or later. See [source and changes](Notices/Column-strips.md). |
| Output patterns adapted from balance, manyfoot and lineno | LPPL 1.3c or later for the adaptations. See the original terms and changes for [balanced columns](Notices/Balanced-columns.md), [footnote series](Notices/Footnote-series.md) and [line numbers](Notices/Line-number-output.md). |
| PGF dvips setup declarations | LPPL 1.3c, selected from the original dual license. See [PGF sources and transformation](Notices/PGF-standard-prologs.md). |
| Hyperref driver declarations | LPPL 1.3c or later. See [source, credits and changes](Notices/Hyperref-driver.md). |
| Original LaTeX3 backend test fixture | LPPL 1.3c or later. The [backend source notice](Notices/LaTeX3/README.md) identifies the unchanged fixture and complete original source snapshot. |
| Original LaTeX base font definition example | LPPL 1.3c or later, with the original LaTeX base distribution condition. See [LaTeX base sources](Notices/LaTeX-base/README.md). |
| Original PSNFSS font definition example | The original PSNFSS terms and complete distribution are retained. See [PSNFSS source notice](Notices/PSNFSS-Times/Original-PSNFSS.md). |
| pLaTeX-derived definitions | Upstream BSD terms and copyright notices in [pLaTeX-footnotes.txt](Notices/pLaTeX-footnotes.txt). |
| jsclasses-derived font-size patterns | BSD 2-clause. The [source and modification notice](Notices/LaTeX-command-format.md) identifies the fixed upstream definitions; their [original license](Notices/jsclasses-BSD-2-Clause.txt) is retained. |
| Computer Modern and AMS metrics and outlines | Original metric naming and identity conditions, and the applicable AMS font license. See [CM-math-metrics.md](Notices/CM-math-metrics.md) and [AMS-Fonts-OFL.txt](Sources/BarenCore/Resources/AMS-Fonts-OFL.txt). |
| Computer Modern Unicode fonts and Baren ASCII metrics | SIL Open Font License 1.1. See [font provenance](Notices/README.md), [CMU-Fonts-OFL.txt](Sources/BarenCore/Resources/CMU-Fonts-OFL.txt), and [Debian component copyright notices](Notices/CMU-Debian-copyright.txt). |
| EC and Text Companion fonts and derived display assets | Original EC terms, with renamed Baren derivatives and the complete original distribution. See [EC/README.md](Notices/EC/README.md). |
| Derived NewTX and TeX Gyre numeric font tables | LPPL 1.3 and GUST Font License. See [metric sources and changes](Notices/NewTX.md). |
| T1 Palatino metrics and TeX Gyre Pagella display derivatives | Original PSNFSS and GUST Font License terms. See [Palatino sources and changes](Notices/PSNFSS-Palatino/README.md). |
| PSNFSS Courier and Helvetica metrics, and TeX Gyre Cursor and Heros display derivatives | Original PSNFSS, GUST Font License and LPPL terms. See [Courier sources and changes](Notices/PSNFSS-Courier/README.md) and [Helvetica sources and changes](Notices/PSNFSS-Helvetica/README.md). |
| PSNFSS Times and Courier text symbols | Original PSNFSS terms and GUST Font License. See [TS1 sources and changes](Notices/PSNFSS-Companion.md). |
| Display faces for the `phvb` and `ptmb` selectors | GUST Font License and LPPL 1.3c. See [DvipsEncoding sources and terms](Notices/Dvips.md). |
| BBM metrics and display derivatives | The original permission to use, modify and distribute. See the [BBM terms](Sources/BarenCore/Resources/BarenBBM-License.txt) and [source hashes](Notices/BBM-sources.sha256). |
| Font Awesome 5 and TX text circles | Measurements and independent drawings only. No original font or package file is included. See [Font Awesome 5](Notices/FontAwesome5.md) and [TX fonts](Notices/TX-text-ring.md). |
| Baren Figure Outlines derived from TeX Gyre Heros and Termes | GUST Font License. See [figure sources, changes and regeneration](Notices/PDFVector.md). |
| Latin Modern fonts and example definitions, and TeX Gyre Termes display derivatives | GUST Font License. See [Latin Modern changes](Notices/Latin-Modern/Baren-changes.txt), [Latin Modern license](Notices/Latin-Modern/GUST-FONT-LICENSE.TXT), and [PSNFSS Times license](Notices/PSNFSS-Times/GUST-FONT-LICENSE.txt). |
| Harano Aji display subsets | SIL Open Font License 1.1, distributed under the BarenJPMincho and BarenJPGothic names. See [Japanese-class-fonts.md](Notices/Japanese-class-fonts.md). |
| Japanese metric, mapping, and class data | Applicable ptex-fonts, uptex-fonts, jlreq, and jsclasses notices are retained with their resources and examples. See [Japanese font provenance](Notices/Japanese-class-fonts.md), [upLaTeX kinsoku data](Notices/upLaTeX-kinsoku.txt), and [jsclasses license](Examples/japanese-chapters/LICENSE-jsclasses.txt). |
| English and Italian hyphenation patterns | The upstream terms and copyright headers are retained in [hyphen.tex](Sources/BarenParagraph/Resources/hyphen.tex), [hyph-it.tex](Sources/BarenParagraph/Resources/hyph-it.tex), and [TeX-hyphenation.txt](Notices/TeX-hyphenation.txt). |
| Unicode character categories, case, normalization and collation data | Unicode License V3. See [Unicode/README.md](Notices/Unicode/README.md). |
| Original BibTeX standard styles | The original copying and naming conditions are retained. See [BibTeX-styles.txt](Notices/BibTeX-styles.txt). |
| Swift and WASI runtime components in compiled WebAssembly | The applicable upstream licenses and notices are in [Notices/Wasm](Notices/Wasm/Sources.md). These runtime components are not relicensed under Baren's MIT license. |

The optional native shaping commands use the host's Python 3 and
HarfBuzz. The article profile and automatic direction also use ICU.
Paragraph wrapping in `shape-text` additionally uses FriBidi.
The commands leave these libraries on the host. Check the license of
each supplied font before embedding it in an output document.

Generated output can embed fonts and their notices. Retain the accompanying notices and complete original archives when redistributing those assets. In particular, both copies of the EC original ZIP are intentional and must not be treated as disposable build artifacts.
