# UTF-8 input and OT1/TS1 reference specimens

The original reference inputs use `article.cls` and Computer Modern. Expected traces for `accents`, `dispatch`, `redefinition`, `raw`, `writes`, and `composites` were captured from pdfTeX 1.40.26 in TeX Live 2025/dev/Debian. The `writes` expectations decode pdfTeX's `^^hh` log notation to UTF-8 bytes without Unicode normalization.

The Swift tests run equivalent bodies with a small supplied class so that external TeX is not required. That class uses Baren's page rules and the original `size10.clo` small-size setting. Testing this small class is distinct from comparing complete pages produced by the unmodified `article.cls`.

`ts1-dvi.tex` exercises four font faces at twelve design sizes. Its reference expectations concern 48 TS1 font definitions and glyph positions interpreted with the original TFMs, including rejection of a deliberately damaged checksum. Do not substitute another font when evaluating these measurements.

Source and licensing details for the embedded input definitions are in [LaTeX-UTF8-input.md](../../../Notices/LaTeX-UTF8-input.md).

`controls`, `control-overrides`, and `controls-raw-before-class` preserve the low control-character categories observed with the same original format. They cover its UTF-8 defaults, explicit assignments made before class selection, local restoration, and `UseRawInputEncoding` before and after class selection. The bare-engine input convention is checked separately and is not changed to the external LaTeX convention.
