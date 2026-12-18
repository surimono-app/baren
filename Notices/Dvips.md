# Explicit dvips bold selectors

The old physical names `phvb` and `ptmb` use DvipsEncoding. Their character
codes, TFMs, ligatures and virtual fonts differ from the PSNFSS OT1 and T1
families. Use the original `.tfm` files as project inputs or provide a TeX
tree via `--texmf`. A different valid metric can be inspected but is not
eligible to print. The compiled document does not contain the input TFM.
The layout and classic DVI use the original font name and size.

Baren supplies a renamed display catalog for printable ASCII and the
ligatures produced by those original metrics. It uses TeX Gyre Heros Bold
and Termes Bold outlines at the positions from the original VF instructions.
The display outlines may differ from the fonts installed on a printer.
Text accents that require an OT1 face remain unsupported on these selectors.

## Source files and terms

The [input manifest](MANIFEST-BarenDvips.sha256) pins each TeX Live
input, both virtual fonts and both source outlines. The original TFM, VF,
encoding and font map files are build inputs and are not shipped here.
See the [TeX Live archive](https://mirror.ctan.org/systems/texlive/tlnet/archive/)
for the `helvetic`, `times`, `dvips` and `psnfss` packages.

The original unmodified TDS distributions, including the manifests and source
fonts, are available from GUST. Use version 2.609 of both.

- [Heros](https://www.gust.org.pl/projects/e-foundry/tex-gyre/heros/tg_heros-TDS_distr-2_609-31_03_2026.zip) has SHA-256 `1bf430dbb818c86d86881dadf9139790f8dd763f6d002e6a152f9c65b7bcb602`.
- [Termes](https://www.gust.org.pl/projects/e-foundry/tex-gyre/termes/tg_termes-TDS_distr-2_609-31_03_2026.zip) has SHA-256 `18595f8ff18bd6228305826a8145d9c9d754a47f4686b7a010b35faa007ccfdd`.

Bogusław Jackowski and Janusz M. Nowacki are the upstream authors.
The Baren contributors maintain the separately named BarenDvipsHeros and
BarenDvipsTermes derivatives, including their encoding and SVG paths. The
[GUST Font License](PSNFSS-Times/GUST-FONT-LICENSE.txt) and
[LPPL 1.3c](LPPL-1.3c.tex) apply. HTML using these faces includes
[the notice](../Sources/BarenCore/Resources/BarenDvips-License.txt).

## Reproduction

Point `OUTLINES` at a directory containing `texgyreheros-bold.otf` and
`texgyretermes-bold.otf` from the two archives. Install FontTools 4.69.1
and TeX Live's `vftovp`. Run from the repository root.

```sh
python3 Tools/build_dvips_display.py --texmf-dist "$TEXMF_DIST" --outlines "$OUTLINES" --check
python3 Tools/test_dvips_display.py
BAREN_REFERENCE_TEXMF_DIST="$TEXMF_DIST" swift test --filter DvipsTextTests
```

The first check compares the full rebuilt display catalog, manifest and
DVI dimensions byte for byte. The generated Swift table gives the numerical
width, height and depth of supported glyphs at 16 pt for DVI and link
rectangles after JSON round trips. It contains no kerning, ligature or
line layout data. Layout requires the external metric file. Omit `--check` only when intentionally regenerating both.
