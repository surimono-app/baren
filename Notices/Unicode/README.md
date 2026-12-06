# Unicode string case data

Baren's `UnicodeCaseTables.swift` is generated from Unicode 16.0.0 data used by the referenced expl3 distribution. The accompanying [Unicode License V3](Unicode-License.txt) must remain with this derived data. Runtime conversion does not use Swift's or the operating system's Unicode case tables.

| Original data | SHA-256 |
| --- | --- |
| [UnicodeData.txt](https://www.unicode.org/Public/16.0.0/ucd/UnicodeData.txt) | `ff58e5823bd095166564a006e47d111130813dcf8bf234ef79fa51a870edb48f` |
| [SpecialCasing.txt](https://www.unicode.org/Public/16.0.0/ucd/SpecialCasing.txt) | `8d5de354eef79f2395a54c9c7dcebbaf3d30fc962d0f85611ea97aa973a0c451` |
| [CaseFolding.txt](https://www.unicode.org/Public/16.0.0/ucd/CaseFolding.txt) | `6f1f9c588eb4a5c718d9e8f93b782685e5c7fec872cf05e8e6878053599e09bb` |

Regenerate or check the tables from the repository root. The generator rejects input files whose hashes differ from these fixed values.

```sh
python3 Tools/generate_unicode_case_tables.py \
  --unicode-data /usr/share/texlive/texmf-dist/tex/generic/unicode-data

python3 Tools/generate_unicode_case_tables.py \
  --unicode-data /usr/share/texlive/texmf-dist/tex/generic/unicode-data --check
```

The generator combines UnicodeData's simple upper/lower mappings with unconditional multi-character SpecialCasing mappings. To match the referenced expl3 implementation, string casefold starts with simple lowercase mappings and replaces entries using CaseFolding C/F records. Conditional language or context mappings and T records are not applied. This is compatibility behavior for that expl3 version, not a claim of conformance to general Unicode casefold behavior; Cherokee defaults can differ from the usual Unicode result.

The reference versions are LaTeX 2024-11-01 patch level 2 and expl3 2025-01-18. The fixtures compare all three conversion forms for 2,417 candidate Basic Multilingual Plane code points against bytes captured from the real LaTeX implementation. Language-dependent text casing, non-ASCII pTeX/upTeX conversion, and malformed UTF-8 are outside this scope. The referenced pdfTeX/expl3 combination stops on four-byte UTF-8 with an undefined command, so Baren explicitly diagnoses non-BMP input for this operation.
