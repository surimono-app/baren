# Original PSNFSS font definition

`Examples/psnfss-times/ot1ptm.fd` is a PSNFSS font definition distributed with TeX Live. The example retains the upstream content with TeX Live line endings. The complete PSNFSS distribution is retained in `psnfss-original.zip`, including its manifest and original licensing statements. The original LPPL 1.2-or-later terms remain in force; the root MIT license does not replace them.

Original distribution:

https://ctan.math.illinois.edu/macros/latex/required/psnfss.zip

The archive SHA-256 is `c289f1e38254201e4d16a2782814cb4d41c5ce8beed5cd193164493c72adbe71`.

The font definition is supplied within the upstream `lw35nfss.zip` component. The original uses CRLF line endings; TeX Live uses LF line endings with identical text. Keep the complete distribution and its notices when redistributing this example. The selected file retains its original name.

## Virtual math metrics

Baren uses four unmodified PSNFSS 9.3 metrics from the same distribution.
The files in `Sources/BarenCore/Resources/` are byte copies of the following
members of `psnfss/lw35nfss.zip` in the archive identified above. Retain
the original archive and notices. See [PSNFSS](https://ctan.org/pkg/psnfss)
and [mathptmx](https://ctan.org/pkg/mathptmx).

| Member below `lw35nfss/fonts/tfm/adobe/times/` | NFSS math role |
| --- | --- |
| zptmcm7t.tfm | OT1 operators |
| zptmcm7m.tfm | OML letters |
| zptmcm7y.tfm | OMS symbols |
| zptmcm7v.tfm | OMX large symbols |

The digests in `Notices/MANIFEST-CoreResources.json` also match the original
LaTeX measurements in `Tests/Fixtures/mathptmx-reference/reference.json`.
These TFM files contain numeric information about virtual slots. A display
backend needs the corresponding VF programs and actual physical glyphs.

## Local virtual math display data

The optional local conversion uses the same TFM and VF files, eight actual
Type 1 sources, the 8r encoding and nine physical mappings. The reference
inputs are identified in `math-display.json`. Use a separate output path
and fontTools 4.69.1. The tool never installs a font.

```sh
python3 Tools/build_psnfss_math_display.py /path/to/texmf-dist \
  --pdftex-map /path/to/pdftex.map --output /local/path/mathptmx.json
```

Supply the effective map with the exact nine bindings listed by the tool,
including rsfs10. With the pinned reference tree, omit the map option to
use its captured subset. The map is data only. It cannot configure paths
or run commands. A basic TeX installation may lack RSFS or its mapping.

The expected file has 506183 bytes and SHA-256
`cfd59309772dc81445039ba621a50fb6f92de5d82cc2037cd59427601cc37856`.
The 508 supported slots use the original virtual advances. The six upstream
warning packets have no display glyph. This repository does not include
the converted catalog. Keep it local. Check the applicable original
licenses for all physical fonts, including URW, AMS and RSFS, before
sharing the catalog or any document embedding its fonts.

## Rendering with an explicit catalog

Pass `--psnfss-math-catalog /local/path/mathptmx.json` to `baren build`,
`python3 Tools/render_pages.py` or `node Tools/prerender.mjs`. For Swift,
create `PSNFSSMathDisplayCatalog(data:)` and call
`Baren.html(document, psnfssMath: catalog)`. The two static rendering tools
take the same local conversion as the native exporter. The Node tool
rebuilds fonts from trusted local sources even for previously generated
HTML, so pass the catalog again. A host can display a Wasm PageDocument
without giving the compiler a path to this file.

Use `BAREN_TEST_PSNFSS_MATH_CATALOG` for the optional Swift and Node tests.
The Python builder tests use `BAREN_TEST_PSNFSS_MATH_TEXMF` pointing to the
reference tree.
