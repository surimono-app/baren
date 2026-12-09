# Computer Modern TeX font metrics

Baren bundles unchanged TFM files from Donald E. Knuth's Computer Modern distribution, obtained from TeX Live's `fonts/tfm/public/cm` directory. These include roman and math italic designs at 5, 6, 7, 8, 9, 10, and 12 pt, math symbols at 5, 6, 7, 8, 9, and 10 pt, and the 10 pt math extension font `cmex10`. Their original character encoding, dimensions, next-larger tables, and extensible glyph recipes are retained.

The original author requires the original metrics and encoding to be preserved when using the standard Computer Modern font names. The bundled files are in `Sources/BarenCore/Resources`; their hashes are recorded in [CM-TFM.sha256](CM-TFM.sha256).

- [Donald E. Knuth, The Future of TeX and METAFONT](https://tug.org/TUGboat/Articles/tb11-4/tb30knut.pdf)
- [Original Computer Modern distribution](https://ctan.org/pkg/cm)

The same source supplies `cmcsc10`, italic designs `cmti7/8/9/10/12`, and roman, bold, and slanted designs selected from the standard `ot1cmr.fd` size declarations. These TFM files remain byte-identical to the TeX Live originals.

Bold mathematical italic and symbol designs `cmmib` and `cmbsy` at 5 through 10 pt, AMS symbols `msam` and `msbm`, and Euler Fraktur `eufm` and `eufb` at 5, 7, and 10 pt use unchanged AMS Fonts 3.0 metrics. Small math extension designs `cmex7/8/9` also use original AMS metrics and their design-specific Type 1 outlines. Monospaced `cmtt8/9/10/12`, italic typewriter `cmitt10`, and slanted typewriter `cmsltt10` use Knuth's TFM metrics and AMS Fonts 3.0 Type 1 outlines. The italic and slanted typewriter faces retain the original monospaced encoding, including arrows, straight quotation marks, braces, backslash, caret, and tilde.

The original font inputs are recorded in [AMS-math-TFM.sha256](AMS-math-TFM.sha256) and [AMS-Type1-sources.sha256](AMS-Type1-sources.sha256). The display derivatives retain the original copyright and [SIL Open Font License 1.1](../Sources/BarenCore/Resources/AMS-Fonts-OFL.txt) applicable to those outlines. The upstream distribution is [AMS Fonts](https://www.ams.org/publications/authors/tex/amsfonts).
