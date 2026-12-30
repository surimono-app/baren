# Sort bibliography entries without compiling a document

From the repository root run

```sh
swift run --package-path Examples/bibliography-client BibliographyClient
```

The example puts two different editions next to each other. Their readings
use different representations of the same voiced kana. Both are retained.

```text
forest  あきの森
forest-2  あきの森
lake  みずうみの鳥
coast  海辺の植生
```

## Pass the fields to compare

```swift
import BarenCore

let rows = [["Öberg", "Maps"], ["Adler", "Trees"], ["Adler", "Birds"]]
let indices = try BibliographyOrder.sortedIndices(of: rows, language: .swedish)
// [2, 1, 0]
```

The experimental API returns indices. Use them to look up the original IDs,
display names or other data held by your application. Pass each field as plain
Unicode text. Provide an explicit empty string for an empty field. A missing
column is an error. Resolve name particles, readings, TeX accents and style
rules before calling. Choose a script or reading explicitly for each entry.
For numeric order, provide fixed-width digit strings for nonnegative integers.

The first field is compared at every requested level before the second field.
One language and case order apply across all fields. Equal rows retain
input order. There is no implicit tie-break by spelling.
For example, the two editions above remain in the order of the source list.

| Language | Reference ordering |
| --- | --- |
| `.english`, `.german`, `.french` | en-US, de-DE, fr-FR using the default table |
| `.spanish` | es-ES with ñ after n |
| `.swedish` | sv-SE with v and w sharing primary weights and å, ä, ö after z |
| `.japanese` | ja-JP with kana ordering and JIS X 0208 ranks for the mapped Han characters |

The reference is Biber 2.20 with Unicode::Collate::Locale 1.31. The
[tables and verification commands](../../Notices/Unicode/README.md#non-ignorable-bibliography-keys)
specify the precise versions. Host locale settings do not affect the result.
The default `caseOrder` is `.upperFirst`. Choose `.lowerFirst` for lower
case first. The `.ignoreCase` option uses primary and secondary weights
only, like Biber's `sortcase=false`. It also drops other distinctions at
levels three and four, including hiragana versus katakana.

## Limits and scope

A call accepts up to 8,192 rows, each with the same 1–16 fields. Limits
across all fields are 1 MiB of UTF-8 and 1,048,576 expanded collation
elements. Per field the limits are 16,384 decomposed scalars and 65,536
elements. A separate work limit bounds scans of combining marks. Invalid
dimensions and resource exhaustion throw `BarenError`. Indices start at
zero, while error messages count rows and fields from one. Task cancellation
and `Baren.withTimeLimit` apply to both building keys and comparing rows.
A failure yields no partial ordering.

This is a text ordering operation. It does not interpret BCF files, run
Biber, generate BBL output or alter the existing BibTeX and upBibTeX styles.
