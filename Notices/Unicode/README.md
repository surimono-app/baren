# Unicode data

## String case data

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

## Canonical normalization

The experimental XeTeX line reader uses Unicode 15.1.0 data under
the [Unicode License V3](Unicode-License.txt). The case tables above
remain on Unicode 16.0.0. The XeTeX reference from TeX Live r70630
normalizes each line with TECkit 2.5.12. Its mappings match the
15.1.0 data for the composition, decomposition and combining class
tests. Using 16.0.0 would introduce 20 new canonical decompositions
and 12 new nonzero combining classes.

The generated Swift table contains 2,061 decompositions and 388
ranges for 922 scalars with nonzero combining class. There are 941
ordinary composition pairs. Hangul syllables are handled separately.
The runtime uses the same code and tables on Native and Wasm.

### XeTeX input rules

The reader handles a physical line before tokenization. The reference
treats a leading combining mark differently from standard Unicode
normalization. It keeps the first decomposed scalar in place. In
composition mode that mark can combine across an intervening mark
of a lower class. The four extra pairs for this case are unreachable
in standard NFC. For example, U+0315 followed by U+0300 keeps its
order at the start of a line. After an ordinary letter the marks
are reordered.

During line normalization the reference also removes U+FFFF before
ordering marks and trimming trailing spaces. The reader counts these
removals separately. With normalization off, U+FFFF remains in the
text. In either case it consumes input budget.

### Encoding names

This internal reader accepts the following ASCII names, ignoring case.

* `auto` detects the encoding when the file opens. It cannot be selected
  again on an open file.
* `utf8`, `utf16le`, `utf16be`, `utf16` (host byte order) and `bytes`
  select built-in decoding.
* `utf-8`, `latin1` and `iso-8859-1` select the supported mappings.

Other names raise `unsupportedEncoding` and leave the reader unchanged.
The reference accepts additional names such as `ISO8859-1` and
`windows-1252`. For an unknown name such as `baren-unlisted` it warns and
reads raw bytes. Baren has no such fallback in this reader.

### Decoding errors and cancellation

The spelling of the encoding affects how the reader handles malformed
input. A count of zero substitutions does not establish that the input
was valid UTF-8.

* Built-in `utf8` reads a stray continuation byte (80 through BF in hex)
  as the character with that value, without substitution or warning.
* Each substitution in built-in `utf8` counts as one warning. An incomplete
  sequence leaves the first non-continuation byte available. A complete
  four-byte sequence above U+10FFFF produces one U+FFFD. A lead byte from
  F8 through FF by itself consumes just that byte and produces one U+FFFD.
* Mapped `utf-8` replaces each maximal subpart of an ill-formed sequence
  with U+FFFD without a built-in warning. UTF-16 also substitutes
  without warning for a lone low surrogate or a high surrogate followed
  by an ordinary unit. A literal U+FFFD is never counted as a
  substitution.
* The reader rejects complete overlong forms and encoded surrogate values
  in built-in `utf8`, consecutive high surrogates in UTF-16, and incomplete
  UTF-16 units. A final high surrogate requires another unit. The byte
  offset of a truncated unit is its expected start, which can be the end
  of the file. A failed read leaves the line available for a retry.

These rejections define the limits of Baren's decoder. They do not
predict an error in XeTeX. For example, the reference decodes the
overlong sequence `C1 81` as U+0041 in built-in `utf8`, while Baren
rejects it. Both decoders substitute U+FFFD for an incomplete lead
byte at the end of a file. In mapped `utf-8` both replace `C1 81`
with two U+FFFD characters.

The checkpoint callback is for cancellation and deadlines. Sorting can
make the number of calls depend on the standard library. The caller must
not use that count to charge interpreter steps or access the reader
during its own read.

### Regeneration and conformance

Place the first two files in the same directory. The generator checks
their hashes before transforming the Unicode data into Swift tables.
The third file is only needed for the standalone UAX #15 test.

| Original data | SHA-256 |
| --- | --- |
| [UnicodeData.txt](https://www.unicode.org/Public/15.1.0/ucd/UnicodeData.txt) | `2fc713e6a31a87c4850a37fe2caffa4218180fadb5de86b43a143ddb4581fb86` |
| [CompositionExclusions.txt](https://www.unicode.org/Public/15.1.0/ucd/CompositionExclusions.txt) | `59d2d9e3dfdf0a999cf9dae11d594f053631222679a2f5710315ea07f7fe82af` |
| [NormalizationTest.txt](https://www.unicode.org/Public/15.1.0/ucd/NormalizationTest.txt) | `871238e37e3be0696ec2bd0891119a041b052da1a84485eda05a5438724b223e` |

Run the following from the repository root, substituting your UCD
directory. Omit `--check` to regenerate the table.

```sh
ucd=/path/to/ucd
python3 Tools/generate_xe_normalization.py "$ucd" --check
swift test --filter XeTeXInputTests
```

The package tests pin the counts and SHA-256 of the generated UInt32
tables. The standalone test exercises the standard Unicode rules using
all five columns in each of 19,074 rows and the 1,095,035 remaining
Unicode scalars. It compares UTF-8 bytes, including for canonically
equivalent strings. The line reader tests above cover the XeTeX
behavior separately.

```sh
work=$(mktemp -d)
swiftc -parse-as-library -Osize -whole-module-optimization \
  Sources/BarenCore/XeCanonicalTables.swift \
  Sources/BarenCore/XeCanonical.swift Tools/test_xe_normalization.swift \
  -o "$work/check"
"$work/check" < "$ucd/NormalizationTest.txt"
```

## Bibliography keys

The Debian 13 reference uses Biber 2.20 and Perl 5.40.1. Its BibTeX
input stage applies Unicode::Normalize 1.32 (UCD 15.0.0) before
Unicode::Collate 1.31 uses the older DUCET 13.0.0 weights. These two
versions are independent. UCD 15.0.0 and Baren's 15.1.0 data agree on
all 2,061 canonical decompositions and 922 nonzero combining classes.
The bibliography profile orders the whole leading run of marks, without
the separate XeTeX line rule. It uses NFD and retains the combining
classes for collation. Compatibility characters stay distinct at this step.

| Original data | SHA-256 |
| --- | --- |
| [UnicodeData.txt](https://www.unicode.org/Public/15.0.0/ucd/UnicodeData.txt) | `806e9aed65037197f1ec85e12be6e8cd870fc5608b4de0fffd990f689f376a73` |
| [NormalizationTest.txt](https://www.unicode.org/Public/15.0.0/ucd/NormalizationTest.txt) | `fb9ac8cc154a80cad6caac9897af55a4e75176af6f4e2bb6edc2bf8b1d57f326` |

The [Unicode License V3](Unicode-License.txt) covers the derived data.
To check both profiles from the repository root, set `ucd150` and `ucd151`
to the respective Unicode 15.0.0 and 15.1.0 data directories.

```sh
work=$(mktemp -d)
swiftc -O Tools/test_xe_normalization.swift Sources/BarenCore/XeCanonical.swift \
    Sources/BarenCore/XeCanonicalTables.swift -o "$work/check"
"$work/check" --bibliography "$ucd150/UnicodeData.txt" < "$ucd150/NormalizationTest.txt"
"$work/check" < "$ucd151/NormalizationTest.txt"
```

## XeTeX character codes

The experimental input reader uses the initial character assignments
of the TeX Live 2026 XeTeX and XeLaTeX formats. The common data in
`XeCharacterTables.swift` comes from Unicode 17.0.0 under the
[Unicode License V3](Unicode-License.txt).

| File | SHA-256 |
| --- | --- |
| [UnicodeData.txt](https://www.unicode.org/Public/17.0.0/ucd/UnicodeData.txt) | `2e1efc1dcb59c575eedf5ccae60f95229f706ee6d031835247d843c11d96470c` |
| [LineBreak.txt](https://www.unicode.org/Public/17.0.0/ucd/LineBreak.txt) | `e6a18fa91f8f6a6f8e534b1d3f128c21ada45bfe152eb6b1bcc5e15fd8ac92e6` |
| [EastAsianWidth.txt](https://www.unicode.org/Public/17.0.0/ucd/EastAsianWidth.txt) | `ea7ce50f3444a050333448dffef1cadd9325af55cbb764b4a2280faf52170a33` |

The generator encodes runs of categories and single-character case
exceptions. Letters and marks form control words. Only upper-case letters
start with a space factor of 999 outside ASCII. Closing and final
punctuation have a space factor of zero. The formats apply their own
assignments for ASCII and the soft hyphen. These rules follow the
[Unicode data loader](https://github.com/latex3/unicode-data/blob/main/load-unicode-data.tex)
and the initialized formats. Input normalization and expl3 string
conversion retain the separate data versions documented above.

The third array supplies the initial character classes from the
[plain XeTeX class loader](https://github.com/latex3/unicode-data/blob/main/load-unicode-xetex-classes.tex).
It maps ID and CJ to 1. For East Asian width F, H or W it also maps
OP to 2, CL/NS/EX/IS to 3 and CM to 256. Other entries start at zero.
The XeLaTeX format starts with class zero throughout. Adjacent overrides
with the same value form a single range. A job can have up to 4,096
such ranges at once, with values 0 through 4,096 inclusive. The reader
rejects surrogate code points as character operands even where the
reference engine permits numeric access to these slots.

To check the table, place the three pinned files in a directory and run

```sh
ucd=/path/to/ucd-17.0.0
python3 Tools/generate_xe_character_codes.py "$ucd" --check
swift test --filter XeTeXCharacterFormatTests
```

Omit `--check` to regenerate the file. The tests check the counts and
digests of all three arrays in generator order using big-endian UInt32 words.

## Non-ignorable bibliography keys

The bibliography key builder uses the [Unicode Collation Algorithm, revision 43](https://www.unicode.org/reports/tr10/tr10-43.html)
with the version of the default collation element table (DUCET) used by
Unicode::Collate 1.31 in the Biber 2.20 reference environment. This table
version is independent of the normalization version above. The generated
`CollationData.swift` contains compressed ranges, expansions and contractions
derived from all 33,068 rows. `BibliographyWeights.swift` uses assigned
ranges for the implicit values in table 16. The [Unicode License V3](Unicode-License.txt)
applies to these data. The test archive is an external input.

| File | SHA-256 |
| --- | --- |
| [allkeys.txt](https://www.unicode.org/Public/UCA/13.0.0/allkeys.txt) | `a3255d45b7af97f4dc14fb8364d7573b434425e5c58cacf00d16901ce081c78d` |
| [UnicodeData.txt](https://www.unicode.org/Public/13.0.0/ucd/UnicodeData.txt) | `bdbffbbfc8ad4d3a6d01b5891510458f3d36f7170422af4ea2bed3211a73e8bb` |
| [PropList.txt](https://www.unicode.org/Public/13.0.0/ucd/PropList.txt) | `485b5a3ed25dbf1f94dfa5a9b69d8b4550ffd0c33045ccc55ccfd7c80b2a40cf` |
| [CollationTest.zip](https://www.unicode.org/Public/UCA/13.0.0/CollationTest.zip) | `0b1b264eccf413a41b211fbfa549ce2ad26c8954268a34e302fcd4d0dba79207` |

To verify the generated table and the first three levels of every
non-ignorable key, check the input digests above and run in Bash

```sh
(
set -eo pipefail
data=/path/to/uca-13.0.0
python3 Tools/generate_bibliography_collation.py "$data/allkeys.txt" --check
core=Sources/BarenCore
tmp=$(mktemp -d)
trap 'rm -f "$tmp/check" && rmdir "$tmp"' EXIT
swiftc -parse-as-library -O Tools/test_bibliography_weights.swift \
    "$core/XeCanonical.swift" "$core/XeCanonicalTables.swift" \
    "$core/Bibliography/CollationData.swift" "$core/Bibliography/BibliographyKey.swift" \
    "$core/Bibliography/BibliographyWeights.swift" "$core/Bibliography/BibliographyCollation.swift" \
    "$core/PackedResources.swift" "$core/Bibliography/BibliographyJapanese.swift" \
    -o "$tmp/check"
unzip -p "$data/CollationTest.zip" CollationTest/CollationTest_NON_IGNORABLE.txt | "$tmp/check"
python3 -B Tools/bibliography_profiles.py "$data/allkeys.txt" | "$tmp/check" --keys | shasum -a 256
python3 -B Tools/bibliography_profiles.py --japanese | "$tmp/check" --keys | shasum -a 256
)
swift test --filter BibliographyWeightTests
```

The verifier checks 207,239 strings. Another 30 rows start with a
surrogate, which Swift strings cannot represent. It verifies the numeric
lookup of that prefix separately and appends the key of the suffix.
The Swift tests also exercise case order, a fourth level for implicit
elements, resource limits and cancellation. The table does not implement
shifted alternate handling or change classic BibTeX sorting.

### Spanish and Swedish

`BibliographyCollation.swift` implements the Spanish and Swedish **standard**
orderings for canonically decomposed text. The rule sources are the standard
collations of the [CLDR 36](https://github.com/unicode-org/cldr/tree/release-36/common/collation)
data. The [Unicode License V3](Unicode-License.txt) applies. The Swift code
assigns DUCET 13.0 weights and includes equivalent spellings verified against
Unicode::Collate::Locale 1.31. The Spanish profile orders ñ after n and does
not contract ch or ll. In Swedish, v and w share a primary, as in this
version of the Biber reference. A host configured for reformed Swedish
may order them differently.

| File | SHA-256 |
| --- | --- |
| [es.xml](https://raw.githubusercontent.com/unicode-org/cldr/release-36/common/collation/es.xml) | `ab7b5b8066379ed64830805a231eac31f306c949f30d4ab39c665ab86b9b89cf` |
| [sv.xml](https://raw.githubusercontent.com/unicode-org/cldr/release-36/common/collation/sv.xml) | `337f33cda747e4488fb01dc31400abbabb11b03f80540d83035a183763a1c427` |

Run `swift test --filter BibliographyLocaleTests` for the locale-specific
cases. The standalone DUCET verifier always uses the base ordering.

The `--keys` command above checks a different input stream. It reads a
language, a case option (`+` for upper first or `-` for lower first) and a
sequence of hexadecimal scalar values. The input generator combines all
33,068 DUCET entries with contractions, intervening marks, names and a
repeat series for U+0F73. The one-character baseline also occurs in DUCET.
For each of the three profiles and both case options there are 34,175
lines, 34,174 distinct. Expected SHA-256 values for the 205,050 lines are

| Stream | SHA-256 |
| --- | --- |
| Input | `a1cbd2b3fca8805f91d44bf07c4b0d8c41bc4577a20c3d814469d9d220ec4cae` |
| Keys | `9bc5bbbab488ae187483fefbb66ee4501bb7a51cdf79abe881da18b9bfa02e81` |

Reference settings were Perl 5.40.1, Unicode::Normalize 1.32 NFD,
Unicode::Collate::Locale 1.31, languages `en`, `es`, `sv`, normalization
`prenormalized`, variable `non-ignorable`, level 4 and `upper_before_lower`
off then on. For each `getSortKey` result, read big-endian 16-bit words.
Emit each level as lower-case unpadded hex words separated by a space,
use a single `|` between levels and terminate each key with LF. These
inputs are prepared fields. Citation parsing and Biber's TeX preprocessing
are outside the key comparison.

### Japanese

The Japanese profile (`ja`) applies contextual kana ordering for length
and iteration marks. Its rule reference is the kana section of
[CLDR 36 ja.xml](https://raw.githubusercontent.com/unicode-org/cldr/release-36/common/collation/ja.xml)
under the [Unicode License V3](Unicode-License.txt), SHA-256
`a43b2ca5956e2ce84b20d943af9b5ce07563ec8a3beb4176b2b3d386fa11ab04`.
The weights follow the Biber reference above. For example, that profile
gives U+FF3C the weight of U+0027 and U+FFE3 the weight of U+0020.
These are comparison weights only. The input text stays intact.

For Han, the profile ranks the 6,355 assigned characters in rows 16–84 of
the existing [JIS X 0208 mapping](../../Sources/BarenCore/JapaneseTables/jis.dat)
in row order, skipping unassigned cells. The embedded copy is listed in
[the resource manifest](../MANIFEST-CoreResources.json). Other characters
retain their base weights. No pronunciation is inferred. Pass a separate
reading as the leading field when the bibliography supplies one.

The second `--keys` pipeline exercises 65,017 inputs in both case orders.
It includes the BMP unified ideographs, compatibility forms, voiced marks,
halfwidth katakana, long vowels, iteration and mismatched scripts. Use
`swift test --filter BibliographyJapaneseTests` for focused tests.

| Stream | SHA-256 |
| --- | --- |
| Japanese input | `8bb1007f4ea801cf897768ece6ced51f180cd4f7f3a05d9fe8b0b08653bdcd43` |
| Japanese keys | `43338128c9150f79f7eab1eac5e47e12dd8f7c554a845add4df61384dfb3ca37` |
