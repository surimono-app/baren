# PSNFSS Helvetica and BarenHeros

Baren ships the original Helvetica TFM files for OT1 and T1. The regular,
slanted, small-cap, bold, bold slanted and bold small-cap designs in each
encoding use the original VF programs. The generator assembles paths from
TeX Gyre Heros 2.609. The display font names begin with `BarenHeros`.
The outlines may differ from those of other PostScript implementations.
No installed font or runtime TeX tool selects a replacement.

## Sources and changes

- The [original Heros archive](https://www.gust.org.pl/projects/e-foundry/tex-gyre/heros/tg_heros-TDS_distr-2_609-31_03_2026.zip) is included here intact. Its `doc/fonts/tex-gyre` folder contains the Heros README and manifest. `sources.json` records the archive and the four OpenType files. The upstream authors are Bogusław Jackowski and Janusz M. Nowacki.
- The Baren contributors maintain the separately named display derivatives, including VF transforms and the SVG and OpenType encodings. The [GUST Font License](../PSNFSS-Times/GUST-FONT-LICENSE.txt) and [LPPL](../LPPL-1.3c.tex) apply. HTML using the display catalog carries [the notice](../../Sources/BarenCore/Resources/BarenPSNFSSHelvetica-License.txt).
- The [original PSNFSS distribution](../PSNFSS-Times/psnfss-original.zip) includes the logical and physical TFM files and VF programs inside `lw35nfss.zip`. They retain the [PSNFSS terms](../PSNFSS-Times/README-PSNFSS.txt). The FD files in TeX Live use LF line endings. Baren's MIT license does not replace the upstream licenses.

## Reproduction

Extract the archive locally. Set `HEROS` to its
`fonts/opentype/public/tex-gyre` directory, `TEXMF_DIST` to the PSNFSS
TeX tree and install FontTools 4.69.1 and TeX Live's `vftovp`.
From the repository root run

```sh
python3 Tools/build_psnfss_helvetica.py --texmf-dist "$TEXMF_DIST" --heros "$HEROS" --check
python3 Tools/generate_packed_resources.py --check
python3 Tools/test_helvetica_assets.py
```

The first check rebuilds the assets, compares every byte and checks all
input digests in [the manifest](../MANIFEST-BarenPSNFSSHelvetica.sha256).
Omit `--check` to regenerate assets intentionally. Normal builds use the
committed data without accessing the network.
