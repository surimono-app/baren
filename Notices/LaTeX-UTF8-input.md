# LaTeX UTF-8 input definitions

`Sources/BarenCore/EngineUTF8Input.swift` is a Baren derivative of the UTF-8 expansion macros and Unicode declarations in LaTeX base's `utf8.def`, `omsenc.dfu`, `ot1enc.dfu`, `t1enc.dfu`, and `ts1enc.dfu` (2022/06/07 v1.3c), generated from `utf8ienc.dtx`. `Tools/build_utf8_input_format.py` generates the Swift data and records source SHA-256 values in the generated file's header.

The upstream copyright statement is Copyright (C) 1993–2025 The LaTeX Project and any individual authors listed elsewhere in the original file. Ported definitions retain the LaTeX Project Public License 1.3c or later. The license text is retained in [LPPL-1.3c.tex](LPPL-1.3c.tex). Complete original sources are available in the [LaTeX base distribution](https://ctan.org/pkg/latex-base) and the [referenced release](https://github.com/latex3/latex2e/tree/release-2024-11-01-PL2/base).

The Baren derivative omits file-search portions and embeds the OMS, OT1, T1, and TS1 declarations present in the initial format. UTF-8 bytes are expanded as active characters by TeX macros without Unicode normalization. The original `IeC`, protected expansion, and `DeclareUnicodeCharacter` redefinition behavior are retained. Japanese engine input rules are separate. Baren maintains this derivative and is the contact for changes and bug reports.

The external-class input boundary also installs the low control-character categories from `latex.ltx` (2024-11-01, UTF-8 format initialization), preserving explicit caller assignments. `UseRawInputEncoding` retains that source's control-character category changes as well as its high-byte changes. The bare engine and the built-in `baren` class keep their Unicode scalar input convention.
