# LaTeX3 color initialization

The format variables and constants in `Sources/BarenCore/EngineExplColor.swift` derive from `expl3-code.tex`, generated from `l3color.dtx` in l3kernel 2025-01-18. Copyright belongs to The LaTeX Project. Ported definitions retain the LaTeX Project Public License 1.3c or later. Baren maintains the modified version.

The port restores integer register allocations from the fixed format: `l__color_internal_int` and `g__color_model_int` bind to `count121` and `count122` for pdfLaTeX, or `count117` and `count118` for pLaTeX and upLaTeX. The bundled color-initialization fixtures record the original constant and property values and limited execution of the original `l3backend-dvips.def` input.

The complete original kernel source is available at [l3kernel 2025-01-18](https://github.com/latex3/latex3/tree/2025-01-18/l3kernel). The unchanged backend fixture and its complete original source snapshot are described in [LaTeX3/README.md](LaTeX3/README.md). The license text is [LPPL-1.3c.tex](LPPL-1.3c.tex).

This port does not implement every color-model conversion or complete Separation, DeviceN, ICCBased, or CIELAB rendering. Unsupported DVI specials and PostScript operations report diagnostics.
