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
