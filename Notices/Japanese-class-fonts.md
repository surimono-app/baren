# Display fonts for Japanese classes

Baren subsets glyphs from Harano Aji Mincho Regular and Harano Aji Gothic Medium to display composed horizontal Japanese pages. The derivatives remove the Harano Aji reserved names and are distributed as `BarenJPMincho` and `BarenJPGothic`. Original copyright statements and SIL Open Font License 1.1 are retained in [HaranoAji-OFL.txt](HaranoAji-OFL.txt). The same derivatives are used when embedded in printed PDFs.

The Gothic reference path follows the horizontal upTeX virtual font `upjisg-h.vf`, its physical font name `upgbm-h`, and the `HaranoAjiGothic-Medium.otf` mapping in TeX Live's `uptex-haranoaji.map`. The compared Mincho and Gothic JFMs are byte-identical within each horizontal or vertical pair. For the 6,875 displayed characters, their virtual-font positioning shifts also agree. Baren shares those shifts and metrics while selecting outlines by font name.

| Gothic input or output | SHA-256 |
| --- | --- |
| `upjisg-h.vf` | `f9908f137c1a99a79f4b9495b789df5ccc8319b58814f0dd4f590a4dec246431` |
| `HaranoAjiGothic-Medium.otf` | `9afd65b60f8dcba631d11046178b751c18e6db2f9b42405eb2e41addcd1d582c` |
| Character coverage and pre-glyph shifts | `172faf66d9af07558bd3a3a59e0fe715b12adc9a6b04c3bd12738e9cf43f8389` |
| `BarenJPGothic.woff2` | `16f6e51cd724bbd7015838cd0334ef8be1eafb860013466a2a368642d97b0179` |

To regenerate the Gothic subset, use `Tools/build_japanese_display.py --face gothic --vf <upjisg-h.vf> --otf <HaranoAjiGothic-Medium.otf> --coverage <temporary-file>` and compare the coverage file with `Sources/BarenCore/JapaneseTables/display.dat`.

Latin headings in `jsarticle` use Computer Modern Sans Serif metrics at 8, 9, 10, 12, and 17 pt and corresponding AMS Type 1 outlines. The input hashes are in [CM-TFM.sha256](CM-TFM.sha256) and [AMS-Type1-sources.sha256](AMS-Type1-sources.sha256). The generator is `Tools/build_cm_glyph_assets.py`; the outline license is [AMS-Fonts-OFL.txt](../Sources/BarenCore/Resources/AMS-Fonts-OFL.txt).

Horizontal pLaTeX uses JFM and VF inputs `min5` through `min10`, `goth5` through `goth10`, `jis`, and `jisg` from ptex-fonts. Physical names `rml` and `gbm` map to Harano Aji Mincho Regular and Gothic Medium through `ptex-haranoaji.map`. The virtual fonts use a physical scale of 1008957/1048576. Source hashes are in [ptex-font-sources.sha256](ptex-font-sources.sha256); the original terms are in [ptex-fonts-LICENSE.txt](../Sources/BarenCore/JapaneseTables/ptex-fonts-LICENSE.txt).

The bold italic `cmbxti10` and bold sans serif `cmssbx10` selected by IPSJ classes use TeX Live TFMs and AMS Type 1 outlines. Their input hashes are included in the same Computer Modern and AMS manifests.
