# Original EC distribution and Baren display fonts

Baren uses 172 unchanged original EC TFM files for T1 text. The six Roman sets have 14 design sizes each, including bold italic. The four sans and four typewriter sets each use 11 designs. Their stock size declarations select the 8 pt source scaled to size for 5, 6, 7 and 8 pt text. In accordance with the upstream redistribution terms, `ec-original.zip` contains the complete original distribution, including all 121 files listed in its `00files.txt`. The archive is unchanged.

- Upstream: <https://ctan.org/pkg/ec>
- Download: <https://mirrors.ctan.org/fonts/ec.zip>
- Resolved mirror: <https://ftp.jaist.ac.jp/pub/CTAN/fonts/ec.zip>
- Retrieved: 2026-12-04
- SHA-256: `364ea6dc4c05ca49833c31f8bb510bd7cd94142e8e934c59df48a950695c9ed4`
- Original license: `ec/src/copyrite.txt` inside the archive and [EC-Fonts-License.txt](../../Sources/BarenCore/Resources/EC-Fonts-License.txt).

The original authors are Norbert Schwarz and Jörg Knappen. The derived WOFF2 fonts follow the black-pixel boundaries obtained by running the unchanged METAFONT programs in `ljfour` mode at 600 dpi. They are distributed under separate names beginning with `BarenEC`; the boundaries are not smoothed by guessing the original curves. Font metadata retains source, copyright, and license references. Baren maintains the display derivatives and is the contact for changes.

`Sources/BarenCore/Resources/EC-Original.zip` is a complete copy of the same archive. Self-contained HTML that uses EC or Text Companion fonts embeds this archive and provides a download through its **Font sources** section. That screen-only section is excluded from printing and does not change page content or coordinates.

The original TFM identity and the print accuracy of outlines derived from 600 dpi pixels are separate properties. The generators are [build_ec_text.py](../../Tools/build_ec_text.py) and [build_companion_assets.py](../../Tools/build_companion_assets.py); their source manifests are retained in the parent notices directory. Do not remove either original archive when redistributing these resources.
