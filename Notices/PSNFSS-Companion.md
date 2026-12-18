# PSNFSS TS1 text symbols

The ten logical TFM files for Times and Courier remain byte-for-byte
identical to the [PSNFSS distribution](PSNFSS-Times/psnfss-original.zip)
in `lw35nfss.zip`. The same archive contains their VF programs and the
physical TFM files. See the [PSNFSS terms](PSNFSS-Times/README-PSNFSS.txt).

Baren uses the existing [TeX Gyre Termes 2.004](PSNFSS-Times/README-TeX-Gyre-Termes.txt)
and [TeX Gyre Cursor 2.609](PSNFSS-Courier/README.md) sources and their
[GUST Font License](PSNFSS-Times/GUST-FONT-LICENSE.txt). The Baren contributors
maintain the renamed display fonts, glyph paths and Unicode mappings. The
[notice](../Sources/BarenCore/Resources/BarenPSNFSSCompanion-License.txt)
travels with the display catalog. Original PostScript outlines may differ.
The root MIT license does not replace the upstream licenses.

## Rebuild

The [input hashes](MANIFEST-BarenPSNFSSCompanion.sha256) identify each
font program, FD, metric, map, encoding and OpenType input. Use the TeX
Live PSNFSS tree and matching `vftovp`, FontTools 4.69.1, the Termes OTFs
recorded in [the Times manifest](MANIFEST-BarenPSNFSSTimes.sha256) and the
Cursor OTFs from [the original archive](PSNFSS-Courier/tg_cursor-TDS_distr-2_609-31_03_2026.zip).
From the repository root run

```sh
python3 Tools/build_psnfss_companion.py --texmf-dist "$TEXMF_DIST" --termes "$TERMES" --cursor "$CURSOR" --check
python3 Tools/generate_packed_resources.py --check
python3 Tools/test_psnfss_companion_assets.py
```

Omit `--check` for intentional regeneration. The display catalog selects
38 TS1 slots from each face and uses the Unicode values in
`Sources/BarenCore/TextCompanion.swift`. The generator checks the original
VF and TFM binding before restricting the display inventory. Some other
slots have outlines but require a different family under the stock LaTeX
encoding subset. The original text encoding can also provide its own
symbol before TS1 is consulted.
