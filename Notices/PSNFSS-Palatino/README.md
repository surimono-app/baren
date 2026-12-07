# T1 Palatino metrics and Pagella display derivatives

Baren retains the original eight PSNFSS `ppl*8t.tfm` files for the T1 text family. Their dimensions, ligatures, kerns, checksums and design sizes determine layout and DVI output. `t1ppl.fd` selects regular, italic, mechanically slanted and small-cap shapes in medium and bold weights. The upstream `bx` substitutions select the corresponding `b` shape. OT1, TS1 and Palatino math families are outside this interface.

The bundled HTML outlines are explicitly named **BarenPagella** derivatives of **TeX Gyre Pagella 2.501**, published by GUST. The original PSNFSS virtual-font programs assemble these outlines, including the 0.8 small-cap scale and 0.167 mechanical slant. Pagella is a development of URW Palladio L; its outlines are not asserted to be identical to an original Adobe or URW Palatino font. No host font is silently substituted. Original VF missing-glyph slots remain missing and are diagnosed by the supported T1 input paths even when Pagella has a corresponding glyph.

The unchanged upstream OpenType archive, README, manifest and GUST Font License are retained here. `sources.json` records their URLs, byte counts and SHA-256 digests, including each extracted font. The supplied README and manifest both identify version 2.501. Newer documents at the live GUST page are not used to identify this older archive.

The GUST Font License applies to the renamed display derivatives. The Baren contributors maintain those derivatives. The original TFM and VF data retain their PSNFSS terms. The complete PSNFSS distribution remains in `../PSNFSS-Times/psnfss-original.zip`, under its original LPPL 1.2-or-later conditions. This directory does not redistribute the separately GPL-licensed URW Type 1 files. Baren's root MIT license does not replace these upstream licenses.

## Rebuild

Extract the four OpenType files from `qpl2_501otf.zip` into a separate directory. With the recorded PSNFSS TeX tree, FontTools and `vftovp` available, run:

```sh
python3 Tools/build_psnfss_palatino.py --texmf-dist /path/to/texmf-dist --pagella /path/to/pagella
python3 Tools/build_psnfss_palatino.py --texmf-dist /path/to/texmf-dist --pagella /path/to/pagella --check
python3 Tools/generate_packed_resources.py --check
```

`../MANIFEST-BarenPSNFSSPalatino.sha256` fixes every input FD, TFM, VF, encoding, map and outline file used by the generator. `--check` verifies those exact input hashes and all rebuilt output bytes. Normal Swift builds use the generated assets and never download fonts or invoke TeX.

The generated font names, logical-slot mappings, Unicode aliases, SVG paths and OpenType variants are in `BarenPSNFSSPalatinoDisplay.json`. The HTML notice is `BarenPSNFSSPalatino-License.txt`; it is embedded when a document uses this catalog. Original TeX names remain in Page IR solely to identify the exact metrics and encoding.
