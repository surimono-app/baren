# Compatibility and migration

Baren is still a development build. This document sets the policy for the
1.x series. Check the version of the running executable and record its commit
when reporting results from an unreleased build.

## Which version should I check?

| Boundary | Version to use | Action when upgrading |
| --- | --- | --- |
| Swift package and native CLI | Release version or pinned commit | Build both libraries with the application and rerun its fixtures. |
| WASI command | Request `protocolVersion`, currently 1 | Prefer an explicit numeric 1. Keep old requests that omit the field. |
| Saved pages and HTML data | `version` and `units`, currently 1 and `sp` | Validate both before interpreting a coordinate. |
| Package catalogs and saved locks | `formatVersion`. A catalog uses 2 if any release has nonempty `projectMembers`, otherwise 1. A `TeXPackageLock` uses 1. | Reject other versions. A later 1.x still reads these. Keep the original until the new version accepts it. |
| Studio | Distribution containing the host, renderer, assets and Wasm | Upgrade the complete set together. |
| Project and auxiliary files | Producer, input revision, settings and dependencies | Keep the original project. Regenerate outputs if their meaning is uncertain. |

These version numbers are independent. A release that changes the package
version can continue to write page format 1 and accept request protocol 1.

## What 1.x is intended to keep

This scope takes effect with the 1.0.0 release. Until then a development
build can still change it.

| Boundary | Kept within 1.x |
| --- | --- |
| Swift source | Public declarations of `BarenCore` that are not [experimental](#experimental-declarations), including function references, parameter labels and stored raw values. Binary compatibility is not included. |
| Defaults | `maxPasses` 5, `BarenFontProfile.bundled`, `BarenEngineProfile.standard`, `BarenBitmapOrigin.metafont`, no Reader layout, no generated bibliography or index, no time limit. |
| CLI | Command and option names, JSON results, result on stdout, problems on stderr, exit status 0 or 1. An optional helper can return its own error status. The JSON of `inspect-xdv` and `write-xdv` is [experimental](#experimental-declarations). |
| Build directory | `index.html`, `pages.json`, `current/auxiliary.json`, and `document.pdf` or `current/document.dvi` when requested. `current` selects one complete build. |
| Page JSON | Version 1 in `sp`. Existing fields keep their names, types and meaning, except those of [experimental declarations](#experimental-declarations). New optional fields and new `fontFace` names can appear. A new name in another field with fixed values, such as `documentView.pageMode`, or a new drawing instruction needs a new version. |
| Project JSON | A file with only `entry`, `files` and `origins` stays readable. With every setting omitted, the defaults above apply. `latexEngine` selects its own profile when `engineProfile` is omitted, and `indexStyle` turns on index generation. |
| Diagnostics | `EngineDiagnostic` with `point`, `reason` and `inputStack`, and the separate `missingInput` value. An expired time limit throws `BarenTimeLimitError`. `--diagnostic-json` writes `ok`, `error` and an optional `missingInput`. |
| WASI | Request protocol 1, its [operations and payloads](../Web/README.md#wasi-request-compatibility), and rejection of an unknown operation or version. The JavaScript functions `BarenWASI.createHost`, `run`, `compileProject`, `classicDVI`, `inspectExpansion`, `lookupPackage` and `listPackages`. New operations can be added. |
| Host printing | `dataset.barenStatus` with `loading`, `ready` and `error`, `BarenRenderer.prepareForHostPrint`, `BarenRenderer.restoreDocumentPaper`, and the `baren-host-print` event with [its request and reply attributes](../README.md#printing-into-a-host-owned-sheet). |

The following are outside this scope.

- Declarations with `package` access, testable imports and the source layout.
  Baren declares no SPI. An SPI added by a host to its own copy belongs to
  that host.
- Diagnostic wording, `bench` figures, progress messages, lines meant for
  people such as `1 page(s), 1 input(s)`, and the markup and styles inside
  the generated HTML. `BarenRenderer.draw` belongs to the renderer of the
  same version.
- The contents of `replayStop`. Use them with the version that wrote them.
- Files whose names start with a dot in a build directory.
- Identical line breaks for a document affected by a correction. The change
  is recorded in the [changelog](CHANGELOG.md).
- XeLaTeX and LuaLaTeX documents, vertical Japanese text and other features
  listed as unsupported.

### Experimental declarations

These public declarations can change in a minor release. The
[changelog](CHANGELOG.md) records each change. Their documentation comments
contain `Experimental`. The mark on a type covers its members.

- [`MathFormula`](../Examples/math-client/README.md), for standalone
  math lists with Computer Modern metrics.
- [`BibliographyOrder`](../Examples/bibliography-client/README.md), for
  stable ordering of prepared Unicode bibliography fields.
- `XDVInspection` and its [Figure DVI](#figure-dvi) writer. The reader
  accepts a subset of the XeTeX records.
- The Experimental `--xetex-positions` mode of `shape-text`, its optional
  `--direction auto` setting and the corresponding `shaping.positioning`
  and `shaping.visualRuns` fields. The default mode keeps its existing fields.
- The Experimental `--luahbtex-positions` mode of `shape-text`, including
  `--direction auto`, `--glue-adjust-sp`, the `luahbtex` value of
  `shaping.positioning` and the optional `shaping.glueAdjustSP` field.
- The Experimental `--fallback-font` option of `shape-text`, including its
  multiple XDV runs and the `shaping.fontRuns` and
  `shaping.uncoveredClusters` fields.
- The Experimental paragraph options of `shape-text` (`--wrap-sp`,
  `--space-sp`, `--baseline-skip-sp` and `--paragraph-direction`), their
  multiple positioned lines and the `shaping.paragraph` field.
- The Experimental native [`shape-article` command](NATIVE_ARTICLE.md),
  its article syntax, font options, JSON summary and XDV layout.
- `NewTXDisplayCatalog`, `PSNFSSMathDisplayCatalog`, `PSNFSSTimesPrintCatalog`
  and the `Baren.html` functions that take one. Each accepts only the catalog
  formats and contents that this version supports. A new version can require
  you to generate the file again.
- The data that `classicDVI()` needs to write a saved page again: `DVIBoxRange`,
  `DVICatalogPut`, `DVIEmptySpecial`, `DVIHyperrefDestination`,
  `DVIHyperrefSpecial`, and the fields `dviBoxRanges`, `dviCatalogPuts`,
  `dviEmptyCatalogPuts`, `dviEmptySpecial`, `dviHeaderFiles`, `dviHyperref`,
  `dviHyperrefDefaultA4`, `dviHyperrefDestinations`, `dviMetadataPage` and
  `dviPGFPrologs`. `dviHyperrefLinks` is not experimental.
- The library `BarenParagraph`, except `BarenTimeLimitError`.

[PublicInterfaceTests.swift](../Tests/BarenCoreTests/PublicInterfaceTests.swift)
checks the main Swift entry points, defaults and JSON fields without internal
access. It does not list every public declaration, and it belongs to the same
package, so it cannot notice a declaration reduced to `package` access.
Compare the symbol graphs before a release for that.
[test_command_interface.py](test_command_interface.py) checks the CLI and a
native build of the WASI command. [test_wasi.cjs](../Web/test_wasi.cjs) checks
an actual module when one is supplied, and [test_prerender.mjs](test_prerender.mjs)
covers host printing. To run the command checks, use

```sh
swift build --build-system native -c release --product baren
swift build --build-system native -c release --product baren-wasm
BAREN_NATIVE_CLI=.build/release/baren BAREN_NATIVE_WASM=.build/release/baren-wasm \
  python3 -m unittest discover -s Tools -p test_command_interface.py
```

### XDV driver resources

The experimental `XDVInspection` API uses positioned records. To preserve
XeTeX's `pdf:image matrix` records for xdvipdfmx, declare the resources
available to the driver. For example, a two-page PDF and a single PNG use

```swift
let records = try XDVInspection.inspect(xdvData)
let bytes = try records.encodedXDV(
    for: .xdvipdfmx,
    images: [.init("charts/data.pdf", pageCount: 2), .init("key.png", pageCount: 1)]
)
```

The host must verify the resources, their page counts and access rights.
The writer does no file I/O. Use a trusted input and a confined driver
with the same resources. Names alone cannot authenticate files or restrict
what an external driver reads, including fonts.

- Names use relative UTF-8 paths. Each component can contain letters,
  digits, non-ASCII bytes, internal spaces and the punctuation `+ - . _`.
  A component cannot begin with a space, period or hyphen, or end in a
  space or period. The writer removes one optional `./` from a special
  for the lookup and matches the remaining bytes exactly. Duplicate
  paths are rejected. Keep names as a list to avoid collapsing distinct
  byte sequences in a Swift dictionary keyed by String.
- Allow up to 4,096 names, 1 MiB in total, 1,024 bytes per path and 255
  per component. A PDF may declare 1 to 32,767 pages. Page zero selects
  the default. Positive page numbers start at one. PNG and JPEG (`.jpg`
  or `.jpeg`) use page zero and have no page box.
- The writer preserves the original six matrix components, selected
  PDF page and box, coordinates and paint order. It rejects singular
  matrices, missing declarations, unknown image options and records over
  2,048 bytes. The existing `encodedXDV()` and `write-xdv` commands keep
  their original restrictions.

### Positioned XDV links

The experimental xdvipdfmx writer also accepts these ASCII records.

- `pdf:ann width 20pt height 9pt depth 0pt` followed by a literal link
  dictionary such as `<</Subtype/Link/A<</S/GoTo/D(section.2)>>>>`.
  Include width, height and depth in that order, even when depth is zero.
  Use `pt` or `bp`, up to five fractional digits, at most 16,383 per
  dimension and at least 0.01 for width and height.
- `pdf:dest (section.2) [@thispage /XYZ @xpos @ypos null]` defines a
  target. Fit and FitB, the H variants with @ypos and the V variants with
  @xpos are supported. A target can occur after the link. The writer
  rejects missing and duplicate destinations.
- `/A<</S/URI/URI(https://example.org/paper)>>` uses the existing DVI
  URI rules for HTTP, HTTPS and simple mailto links. Targets and URIs
  are literal printable ASCII, up to 1,024 bytes, without spaces,
  parentheses or backslashes. The writer accepts a single action,
  optional /Type /Annot, /F 4, RGB color, highlight mode and a border
  with zero corner radii and width up to 32.
- Open a range with `pdf:bann` and the same link dictionary, then close
  it with `pdf:eann`. In the driver's default link mode the stack splits
  a link across lines. Glyphs and images contribute to the hit area.
  Rules or spacing alone cannot make a link. Empty, nested and unclosed
  ranges are rejected, as are explicit `pdf:ann` records inside a range.
  A range crossing a page boundary must begin inside at least one pushed frame.
- For those pages `XDVInspection` now includes `linkStack` alongside
  `order`, one step per paint operation. Each step gives the lowest
  stack depth since the previous operation and the new depth. Inspection
  accepts up to 512 levels. The xdvipdfmx writer rejects steps deeper
  than the driver's limit of 256.
  Preserve both lists when editing. If you delete a range, remove
  `linkStack` from every page that no longer contains or continues a
  range link. Reinspect the original bytes if an older record lacks this
  information. Ordinary pages omit the field.
- Allow up to 8,192 link and destination records combined, including
  range boundaries, each at most 4,096 bytes. Indirect objects and
  extra actions are unsupported. Driver output still requires trusted
  input. The writer does no network or file lookup.

### Figure DVI

The experimental `encodedFigureDVI(images:)` API passes a font-free figure
document to a dvipdfmx workflow. It writes DVI v2 from the same XDV
inspection that provides the image matrices, rules and links.

```swift
let drawing = try XDVInspection.inspect(xdvData)
let dvi = try drawing.encodedFigureDVI(images: [.init("plot.pdf", pageCount: 2)])
```

- The resource declarations, driver confinement, limits and link metadata
  requirements above apply to both outputs. Only dvipdfmx is supported for
  these DVI specials. A generic viewer may ignore images and links.
- Even unused native font declarations and empty glyph runs require XDV.
  The writer rejects the entire document if a page cannot be represented.
- This leaves `PageDocument.classicDVI()` and the CLI unchanged.
  `XDVInspection.inspect` continues to read XDV v7 only.

## Swift clients

Start with the [SwiftPM example](../Examples/sdk-client/README.md).
Use `Baren.compileProject` when references or generated files matter. Keep
its document and auxiliary result together. Use `Baren.compile` for a page
document alone. Use `BarenParagraph` independently for line breaking and
hyphenation. It is [experimental](#experimental-declarations).

The compatibility surface includes the public declarations described above,
their protocol conformances, parameter labels, defaults, and supported
behavior. The package is distributed as source. Rebuild all
consumers when changing versions. See Swift's
[library evolution guidance](https://www.swift.org/blog/library-evolution/).
Package access, testable imports and host-specific SPI are for coordinated
builds. Pin the exact revision if your adapter needs them.

A minor release can add a case to an enum marked `@nonexhaustive`. These are
`BarenEngineProfile`, `BarenFontProfile`, `BarenBitmapOrigin`, `LaTeXEngine`,
`AuxiliaryOutput.Status`, `AuxiliaryToolStep.Tool` and `.Action`,
`CompilationEvent`, `ExpansionInspection.Status`, `ExpansionReply`,
`TeXPackageResolutionError`, `TeXPackageCatalog.Origin`,
`DocumentView.PageMode` and `DocumentView.Destination.Kind`. End a `switch`
over one of them with `@unknown default`. Swift 6 mode requires it and Swift 5
mode warns. A compiler that does not know the attribute does not check this.
A new case of any other enum that is not experimental waits for a major release.
A page file that contains a new case also gets a new format version.

### Moving to 1.0

Version 1.0.0 removes declarations that only exposed internal steps of the
typesetter, and changes `BarenFontFace`. The field names of page JSON are
unchanged.

| Before | From 1.0.0 |
| --- | --- |
| `TeXEngine.evaluate`, to read the text and its positions | `Baren.compile`, then `pages` and their `runs` |
| `TeXEngine.evaluate`, to look into a failure | `TeXEngine.inspect` |
| `EngineResult.pdfInfo` | `PageDocument.pdfInfo` |
| `BarenCore.TeXFontMetrics`, `TeXGlue`, `TeXGluePart` | Import `BarenParagraph` |
| `Baren.compileMeasured` | Measure the call, or run `baren bench` |
| `run.fontFace?.rawValue`, to read the name | The same |
| `if case .computerModern(let name)? = run.fontFace`, or another case with a value | Compare `run.fontFace?.rawValue` with the names that you support. For the TFM name, read `run.texFont` |
| `BarenFontFace(rawValue: name)`, to check a name | Keep your own list of names |
| An exhaustive `switch` over a marked enum | Add `@unknown default` |
| `String(describing: error) == "Compilation time limit exceeded"` | `error is BarenTimeLimitError` |

`BarenFontFace` is now a struct with a string. Comparisons such as
`run.fontFace == .bold` still work. Its `rawValue` can be a general name such
as `bold` or the name of a font from any family. `init(rawValue:)` always
succeeds and does not check that this version can draw the face.

These types have no public replacement: `EngineEvent` and the others used only
by `TeXEngine.evaluate`, `JapaneseFontMetrics`,
`DvipsTextFace`, `PSNFSSTimesFace`, `PSNFSSPalatinoFace`, `PSNFSSCourierFace` and
`PSNFSSHelveticaFace`. For the earlier `DisplayMath` and `MathBox`
prototypes, use the experimental `MathFormula` list and layout for
standalone formulas. Use a document for macros and font declarations.

## Saving and reopening pages

Keep the source files and any required fonts, images, class files and package
versions. Saved pages describe the result at a particular layout. Recompile
the project to change the Reader paper, margins or text scale.

```swift
import Foundation
import BarenCore

func readPages(_ bytes: Data) throws -> PageDocument {
    let pages = try JSONDecoder().decode(PageDocument.self, from: bytes)
    guard pages.version == 1, pages.units == "sp" else {
        throw BarenError("Unsupported saved page format")
    }
    return pages
}
```

Only use this example with a trusted, size-limited file. The header check
identifies the format. A successful decode alone can discard unknown keys.
Use the exported operations for their additional checks. `Baren.json`,
`Baren.html` and `classicDVI()` reject unknown versions and units. Preserve
the original bytes if another consumer might need fields your version
cannot read. JSON object order and whitespace carry no meaning. Keep integer
coordinates in scaled points, with 65,536 sp per TeX point. Preserve paint
order, source locations, link destinations, page metadata and raster resources.

An optional field can be added to an existing format when an old reader
can safely ignore it and a new reader can interpret older files without it.
For example, Reader settings that omit `textScalePercent` use 100 and those
that omit `compactHandout` use false. A new unit, a different interpretation
of existing geometry, a new name in a field with fixed values other than
`fontFace`, or a new drawing instruction needs a new version of the page
format. Reject an unsupported format. Never relabel it as version 1. To migrate a saved
document, use the following steps.

1. Open the old file with its original reader and keep an untouched copy.
2. Compile the same source, dependencies and settings with the new package.
   Write the result to a new location.
3. Compare page breaks, glyphs, rules, links, warnings and auxiliary files.
   Keep using the known reader if any difference remains unexplained.

## Changing versions

Pin one version or commit, as in the [SwiftPM example](../Examples/sdk-client/README.md#try-a-pinned-revision).
Keep the previous checkout or `Package.resolved` until you accept the new one.

1. Export the project with the current build and its usual options, using
   `baren project main.tex > project.json`. Keep the original sources too.
2. Build the new version in a separate checkout. Write its results to a new
   directory and compare them as described above.
3. To go back, restore the earlier revision and `Package.resolved`, then
   rebuild. Compile the original sources again with the earlier options.

Discard in-memory caches in both directions. An older build ignores a page or
project field it does not know, together with its value. For a field it knows,
it rejects an unknown engine, profile or `documentView` name while reading
the file. It keeps an unknown `fontFace` name or `kind` in `paintOrder`, and
rejects it when it draws the page or writes DVI. Most unknown `fontFace` names
make a version in which `BarenFontFace` is an enum reject the whole page file.
Other values, such as `maxPasses` (1 through 8), are checked when compilation
starts. Recompile from the sources instead of converting newer output.

## When is a result ready?

- `CompilationEvent` notifications describe work in progress. A virtual write
  can be replaced by a later pass or followed by an error.
- Check `auxiliary.status` and `auxiliary.unresolved`. A job with status
  `singlePass` required no further tracked replay. A `stable` pass wrote
  the same tracked contents. Either result can still need a missing reference
  or other user action. Check `document.dviHyperrefLinks` for entries with
  `unresolved == true` as well. That check covers the DVI driver path.
  For direct PDF output, check `pdfLinks` on each page and
  `document.pdfOutlines` for the same mark. A text link without hyperref sets
  `unresolvedLink` on its glyph runs. Each kind also adds a warning to
  `document.messages`. Earlier versions rejected these documents instead.
  A marked item keeps its text and geometry but has no action in the
  preview, printed PDF or Classic DVI.
  On the DVI driver path, Classic DVI and the printed PDF still contain a
  link annotation with its rectangle and the missing destination name, but
  the annotation leads nowhere.
  The renderer rejects a mark that disagrees with the shipped destinations.
  A link can fail independently of a label.
- `document.pdfPageLabels` holds the page labels of direct PDF output. They
  name pages in a PDF viewer and never change a page number on the sheet.
  An earlier build ignores the field, so a PDF printed with it numbers
  the pages 1, 2, 3. Classic DVI rejects a document with this field.
  Decoding rejects a malformed row and ignores a field it does not know. The
  renderer and `webkit_pdf.py` read pages of their own version and reject
  such a field. Export and the renderer also check the order of the rows
  and the page count, and reject labels that are mixed with instructions
  of the dvips route.
  Swift reads an explicit null as a document without labels. The renderer
  and `webkit_pdf.py` reject it.
- On the dvips route, spell a label prefix with ASCII characters and octal
  escapes, as `hyperref` does. A raw byte above 127 stops the document.
- Direct PDF output can repeat the page destinations of `hyperref`, such as
  `page.1`. `document.pages` then has only the first anchor of the name, and
  `document.messages` has the warning. Anchor names stay unique. A page hook
  that writes any name other than the one hyperref built for the page still
  stops on a repeat. If the manuscript redefines the internal macros and
  makes the same name, Baren cannot tell the two apart and only warns.
  For a usual page name the warning is the pdfTeX text without its line
  breaks. The shortened form of a long name and the log context are not
  reproduced.
- With `passLimit` or `cycle`, inspect the messages, `unstableFiles` and
  any `cycleLength`. Label the preview as provisional until resolved.
- Check `document.messages` and `readerPaperWarnings` before printing. Reader
  uses a whole percentage from 80 through 200 and separate fractional
  millimetre margins. A warning about a glyph origin outside the paper
  requires a check of the affected page.
- After cancellation, an error, a newer edit or a permission change, discard
  superseded work. Print or export only a verified result for the current job.

Keep one `BarenCompilationCache` per open document. Scope it to the user's
current permissions and replace it when access is revoked. It can reuse a
completed output after rechecking observed inputs. An edit can require full
recompilation. File bytes, resolution, the absence of optional files,
font metrics, layout settings and observed time values can all matter. Keep
file access in the host's allowed scope. For a portable input preserve
`files`, `byteFiles`, origins and distribution membership. Pass exact bytes
for non-UTF-8 input. Keep the byte and text dictionaries disjoint.
The compiler cache is an in-memory value. Never use it to authorize file
access, and rebuild it after a permission change.

Cancellation and deadlines are cooperative. `Baren.withTimeLimit` takes a
positive millisecond count or nil. A nested limit cannot extend an enclosing
deadline. Continue to enforce the application's own memory, time and file
access policies. A timeout is a failed operation and throws
`BarenTimeLimitError`. This is neither a `BarenError` nor an
`EngineDiagnostic`. A limit of zero or less throws a different error.
Task cancellation throws Swift's `CancellationError`.

## Commands and browser integration

The [CLI guide](../README.md#command-line-features) lists the commands. For
`build` and `check`, zero indicates that the requested command completed.
A compiler or argument error exits with 1 and reports the problem on stderr.
Treat any nonzero exit as failure. A completed build can still have unresolved
references. Inspect the matching `current/auxiliary.json` before publishing.
Resolve `current` once when reading multiple outputs from the same build.
The previous successful build can remain on disk after a failed command.

`diagnose` returns 1 for an incomplete inspection or reported diagnostics.
`project --replay-stop` can write a diagnostic request to stdout while
returning failure. Optional external helpers can return their own error
codes. Use structured results where available. Diagnostic wording, benchmark
times and progress messages are intended for people.

For Wasm, check the response's `ok` and the payload for the chosen operation.
See [WASI request compatibility](../Web/README.md#wasi-request-compatibility).
The command ignores request fields it does not know. A misspelled optional
setting can therefore silently fall back to its default.
Older modules could treat an unknown operation as ordinary typesetting.
An updated host should check its request before invoking a module and reject
a reply of the wrong kind. Call the corresponding helper for DVI and
expansion inspection. The editable Studio import accepts typesetting projects.

## Versioning and release checks

Baren follows [Semantic Versioning 2.0.0](https://semver.org/) from 1.0.0.

| Change | Release policy |
| --- | --- |
| Compatible correction to supported behavior, except as noted below | Patch. Document visible changes to layout or diagnostics. |
| Correction that changes a line break or a page break | Minor. Name the affected documents in the changelog. |
| Accepting a previously rejected input with a warning, even as a bug fix | Minor. Describe the input, the warning and the result in the changelog. |
| Compatible feature, a new case of a `@nonexhaustive` enum, or a change to an experimental declaration | Minor. Record it in the changelog. |
| Deprecation | Minor. Mark it with `@available(*, deprecated, message:)` and give a migration example. Only a major release removes it, after at least one minor release with the mark. |
| A higher minimum version of Swift or macOS | Minor. State it at the start of the changelog entry, with the last version for the older system. |
| For anything not experimental: removal, incompatible defaults, changed parameter types, a new case of an enum without the mark, or dropping a supported format | Major. Document a migration and how to retain the last compatible tool. |

A patch release therefore keeps the line and page breaks of a document that
already compiled. Pin the version if a printed work must stay identical.
A patch release also never changes a rejection into acceptance with a warning.

No public Swift declaration, command or option is deprecated at present.

The package manifest declares macOS 15 and Swift tools 5.9. The tools version
declares the minimum required Swift compiler and selects the manifest format.
It does not establish the oldest tested compiler. The README names the
[verified toolchain](../README.md#build-and-try-it).

Before release, compare both Swift symbol graphs and build external clients
against the old and new packages. Check function references as well as calls.
Reopen old page data, test unknown headers, and exercise the native CLI,
the actual Wasm module and its JavaScript host. Compare output on the same
inputs with cold and warm caches. Keep the source revision, settings,
toolchain and observed results. Test the application adapter and its resource
bundle with that same candidate. Never replace the contents of a published
version.
