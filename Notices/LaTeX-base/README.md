# Original LaTeX base sources

`Examples/reader-code/ot1cmtt.fd` is an unmodified LaTeX base font definition file. Its header requires distribution with the LaTeX base system. The complete upstream source snapshot is retained in `latex2e-original-2024-11-01-PL2.zip`, including the `base` directory, its manifest, and original licensing statements.

The snapshot is the upstream `release-2024-11-01-PL2` tag from:

https://github.com/latex3/latex2e/archive/refs/tags/release-2024-11-01-PL2.zip

The archive SHA-256 is `51a62e5a4f088d8f6ff83a0343ce8e575446493b27a3e6eecd92820d582197d3`.

The font definition is generated from `base/cmfonts.fdd`, version 2024/11/19 v2.5n. Running `pdftex -ini -interaction=nonstopmode -halt-on-error unpack.ins` in the unmodified upstream `base` directory regenerates the selected `ot1cmtt.fd` with the same 2,909 bytes and SHA-256 `614deabbbd3914169a17c9b0ad8d0885fef679db0d7ffe0ebb0ff2d30798cca4`. The archive supplies the complete original source snapshot; generated formats and documentation PDFs are not implied.

The original LaTeX copyright statements and LPPL 1.3c-or-later terms remain in force. Baren's MIT license does not replace them. The selected example definition retains its original name and bytes.

This source snapshot also supplies the `ltlabels.dtx` generic auxiliary-record reader and the `ltoutput.dtx`, `ltshipout.dtx` and `ltboxes.dtx` definitions used by Baren's bounded standard-output state adapter. The affected implementation files, retained semantics and modifications are identified in [LaTeX-command-format.md](../LaTeX-command-format.md).
