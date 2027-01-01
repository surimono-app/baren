# Baren

Baren is an experimental TeX and LaTeX typesetter written in Swift. It turns a manuscript into positioned pages you can inspect as JSON, view as self-contained HTML, or recompose for a different sheet size. The compiler has no external Swift package dependencies and runs natively or as WebAssembly (WASI).

[Quick start](#build-and-try-it) · [Try the browser playground](https://surimono-app.github.io/baren/) · [Build the browser playground](Web/README.md#build-and-open) · [Swift API](#use-the-swift-library) · [Architecture](Tools/ARCHITECTURE.md) · [Changelog](Tools/CHANGELOG.md)

**Compatibility is partial.** The bundled example needs no TeX installation. Baren can also read supported classes and packages from a TeX tree, but it is not a drop-in replacement for TeX Live. Unsupported operations report diagnostics.

- **Read at a different size.** [Reader layout](#reader-layout) recalculates line and page breaks for new margins and text sizes instead of zooming a fixed page.
- **Work with Japanese text.** Baren supports a subset of horizontal pLaTeX and upLaTeX. It can [write classic DVI](#command-line-features) for supported `latex`, `platex` and `uplatex` inputs with the Computer Modern font profile.

## Development candidate: 0.43.0

This is a prototype, not a new stable release. The [0.43.0 development notes](Tools/CHANGELOG.md#development-candidate-0430) describe the tested cases and known limits.

## Build and try it

From the repository root, use Swift Package Manager to build the CLI and typeset [a small document](Examples/minimal/main.tex):

```sh
swift build --build-system native -c release --product baren
.build/release/baren build Examples/minimal/main.tex -o baren-out
```

Open `baren-out/index.html` in a browser. The output directory also contains `pages.json`; the active generation is available through `baren-out/current`. Baren updates its own output directories only after all requested outputs have succeeded.

The verified development toolchain is Swift 6.4.3 on Linux. The native package and both Reader examples target macOS 15 or later. The examples that are separate Swift packages require Swift 6.0 or later. macOS application integration and Apple WebKit printing are not covered by the Linux checks.

The bundled `baren` class is useful for small, self-contained examples. To use a class or package from an installed TeX distribution, pass its `texmf-dist` directory:

```sh
.build/release/baren check Examples/reader-layout/article.tex \
  --texmf /usr/share/texlive/texmf-dist --font-profile computer-modern
```

Baren reads those class and package files as inputs to its own compiler. It does not invoke a TeX executable to compile them. Support for a package still depends on the operations it uses.

## Reader layout

A host application can continue to expose paper size, font scaling, and four independent margins. Pass a `ReaderPageLayout` through the library or use `--reader-layout` with the CLI:

```sh
.build/release/baren build Examples/minimal/main.tex \
  --reader-layout Examples/reader-layout/a6.json -o reader-output
```

The [A6 example](Examples/reader-layout/a6.json) uses 100% text scale. Try [150%](Examples/reader-layout/a6-large.json) with the same margins, or pass a JSON file like this one for a custom scale and fractional margins:

```json
{
  "paperWidthMM": 105,
  "paperHeightMM": 148,
  "marginsMM": { "top": 15, "right": 12.5, "bottom": 15, "left": 12.5 },
  "textScalePercent": 137
}
```

Paper dimensions and margins use millimeters; fractional margins are retained. Text scale is a whole percentage from 80 through 200. The compiler recomposes lines and pages at the requested scale and available text area, then updates page references through its normal compilation passes. This is not just a zoom of already composed pages.

A class may finish its margin calculations in an outer, empty begin-document hook. Reader keeps the selected `\textwidth` and `\textheight` in effect for lengths, macros and boxes computed there. It restores column origins and page goals before body text begins. A paper-size change, a margin reset combined with a conflicting outer column width, a reset with pending page material, or a later change to the fixed margins still produces a diagnostic.

If a Reader layout places glyph origins outside the physical paper, Baren returns `document.readerPaperWarnings` in Swift and Wasm and includes `readerPaperWarnings` in `pages.json`. The CLI also reports the first affected page on standard error. Each record identifies a physical page (starting at 1), role, edge and count, with the farthest origin's `runIndex` and `originIndex` (starting at 0) and physical `xSP` and `ySP`. A corner contributes to both edges. For example, narrow top and bottom margins can put running heads or page numbers off the sheet. A host can highlight the page and offer to recompile with wider margins.

This check uses the final glyph origins, including offsets and rotations. The left and top boundaries are inclusive, the right and bottom exclusive. The field is absent for ordinary compilation and when all Reader origins are inside. It cannot rule out partially clipped outlines, rules or graphics. Baren keeps the requested frame, pagination, DVI and TeX messages unchanged.

For supported native custom output routines, the Reader's text frame also anchors direct `shipout` boxes. Horizontal and vertical offset changes made after the host frame was applied remain relative movements. The compiler preserves the manuscript's offset registers and the standard output frame. Without a Reader override, direct shipout retains the TeX backend origin. The separate explicit vertical-list and clearpage empty-box paths still reject Reader direct shipout.

Omit the layout to retain the manuscript's own geometry and magnification. The host supplies one resolved logical page before booklet or N-up imposition. A fixed reader layout rejects manuscripts that change paper size during the document. Margins must leave a positive text area. The optional `compactHandout` setting shortens chapter spacing and reserves edge clearance and folio space for small handout pages.

The [reader session example](Examples/reader-session-sdk/README.md) demonstrates immutable requests, document-scoped caching, cancellation, and rejecting obsolete preview results. It is an integration example, not an installed application plugin.

## Use the Swift library

Follow the [SwiftPM example](Examples/sdk-client/README.md#try-a-pinned-revision) to start a new app at a pinned revision. The [compatibility and migration guide](Tools/COMPATIBILITY.md) covers saved pages, reference checks, CLI status, Wasm requests and versioning.

For a local checkout, add Baren as a package dependency and use the `BarenCore` product.

```swift
import BarenCore
import Foundation

let source = #"\documentclass{baren}\begin{document}Hello from Baren.\end{document}"#
let layout = ReaderPageLayout(
    paperWidthMM: 105,
    paperHeightMM: 148,
    marginsMM: .init(top: 15, right: 12, bottom: 15, left: 12),
    textScalePercent: 125
)
let output = try Baren.withTimeLimit(milliseconds: 30_000) {
    try Baren.compileProject(
        entry: "main.tex", files: ["main.tex": source], readerLayout: layout
    )
}
let html = try Baren.html(output.document)
let pages = try Baren.json(output.document)
```

`BarenCore` provides the compiler, page representation, HTML renderer, auxiliary outputs, and layout options. `BarenParagraph` provides paragraph breaking and hyphenation, and is [experimental](Tools/COMPATIBILITY.md#experimental-declarations) except for `BarenTimeLimitError`. The [standalone SDK example](Examples/sdk-client/README.md) exercises the public API from a separate package.

### Printing into a host-owned sheet

By default the HTML declares its own paper with CSS `@page`. If an embedding application already configures a single physical paper and zero print margins, it can take over the sheet size after `document.documentElement.dataset.barenStatus` becomes `"ready"`. Pass the actual paper dimensions in PDF points (72 per inch) and the print engine’s CSS pixels per point. This example prepares a 105 × 148 mm Reader document in WebKit.

```js
const count = window.BarenRenderer.prepareForHostPrint({
  widthBP: 105 * 72 / 25.4,
  heightBP: 148 * 72 / 25.4,
  pixelsPerPoint: 90 / 72
});
```

The call returns the sheet count. It rejects mixed paper sizes and checks each requested dimension rounded to sp against the effective media. The host should verify the resulting PDF page count and paper dimensions. Print scaling is specific to the host. The value above is for a 90 CSS pixel per inch print path, independent of the screen pixel ratio. Call `window.BarenRenderer.restoreDocumentPaper()` after printing to reuse the page in a browser. The operation preserves the SVG and layout, including any overfull text. Inspect `readerPaperWarnings` before printing.

In HTML generated by `Baren.html`, a script running in a separate `WKContentWorld` shares the DOM with the page. Send the settings through this synchronous request and check the result before accepting the PDF. The static prerendered output has no script listener.

```js
const pages = document.getElementById("pages");
delete pages.dataset.barenPrintResult;
pages.dataset.barenHostPrint = JSON.stringify({
  widthBP: 105 * 72 / 25.4,
  heightBP: 148 * 72 / 25.4,
  pixelsPerPoint: 90 / 72
});
pages.dispatchEvent(new Event("baren-host-print"));
const result = pages.dataset.barenPrintResult;
if (!result || result !== String(pages.children.length)) throw new Error("Print setup failed");
```

A rejected request returns `"error"` and keeps the last valid layout. Send the literal string `"restore"` in the same attribute to restore the original CSS and check for `"restored"`. Drawing another document installs its own paper rules.

## Command-line features

Run `.build/release/baren --help` for the complete syntax.

| Command | Purpose |
| --- | --- |
| `build` | Compile supported input and write HTML and page JSON; optionally print PDF or emit supported classic DVI. |
| `check` | Compile without publishing an output directory. |
| `diagnose` | Inspect expansion and report the first unsupported or invalid operation. |
| `project` | Export the resolved virtual project as JSON for another Baren host. |
| `bibtex` / `index` | Generate supported bibliography or index output. |
| `bench` | Measure repeated typesetting. See the [performance guide](Tools/PERFORMANCE.md). |
| `lookup-package` / `list-packages` | Identify the package that provides a TeX file, or list the known releases. See [missing files](#look-up-a-missing-tex-file). |
| `engines` | List available engine profiles. |
| `inspect-xdv` / `write-xdv` | Inspect or write the implemented XeTeX v7 XDV record format. |
| `shape-text` | Shape an OpenType string with HarfBuzz. Experimental options support XeTeX and LuaHBTeX positioning, mixed directions, font fallback and paragraph wrapping. |
| `shape-article` | Typeset a [short multilingual article](Tools/NATIVE_ARTICLE.md) with explicitly bound fonts. Experimental, native CLI only. |

### Choose an engine

Pass `--latex-engine` to `build`, `check`, `project`, `diagnose` or `bench`. Each name selects Baren's tested subset of that engine, not the original program.

| Your document uses | `--latex-engine` | Baren profile | Classic DVI |
| --- | --- | --- | --- |
| The bundled `baren` class, or no particular engine | omit | `standard` | no |
| LaTeX with a DVI driver | `latex` | `dvi` | yes |
| pdfLaTeX | `pdflatex` | `standard` (`pdfoutput=0`) | no |
| pdfLaTeX with direct PDF graphics or links | `pdflatex --engine-profile pdftex` | `pdftex` (`pdfoutput=1`) | no |
| pLaTeX, horizontal text | `platex` | `ptex` | yes |
| upLaTeX, horizontal text | `uplatex` | `uptex` | yes |
| XeLaTeX or LuaLaTeX | not supported | none | no |

`baren engines` prints the default profiles as JSON, with `null` for an unsupported engine. Selecting `xelatex` or `lualatex` is an error. Baren never substitutes another engine. XDV inspection and writing are separate from full XeLaTeX document compilation.

The choice applies to one command and is not remembered. To compare two choices, write each to its own directory. To go back, run the earlier command again, without the options you added.

```sh
baren build main.tex -o output-default
baren build main.tex --latex-engine pdflatex --engine-profile pdftex -o output-pdftex
```

An exported project keeps its engine and font profile, and omits the two default profiles from the JSON. Export it again after changing either. A failed build leaves the last successful output in place. To return to an older version of Baren, see [changing versions](Tools/COMPATIBILITY.md#changing-versions).

### Output and driver details

For classic DVI, use `--font-profile computer-modern --emit dvi` with `--latex-engine latex`, `platex`, or `uplatex`. The native CLI writes `current/document.dvi` alongside the page JSON and HTML.

```sh
baren build main.tex --texmf /path/to/texmf --latex-engine uplatex --font-profile computer-modern --emit dvi -o output
```

For the checked hyperref dvips package route, an annotation can reference a name absent from the shipped pages. Baren reports this in the compilation messages and sets `unresolved: true` on the corresponding link. The preview disables that hit area. Classic DVI and printed PDF keep the literal destination name and rectangle without inventing a page. Standalone specials and outline entries still require a shipped destination.

Direct PDF output follows pdfTeX, which ships the pages and warns when a link or bookmark names a destination that does not exist. Baren sets `unresolved: true` on that entry of `pdfLinks` or `pdfOutlines`, reports it in the compilation messages and leaves every other link active. The preview and printed PDF keep the text, any border and the bookmark tree, but give the marked item no action. pdfTeX would point it at the first page. A `\hyperlink` to a missing name without hyperref sets `unresolvedLink: true` on its glyph runs. Classic DVI writes no annotation for that text. `hyperref` also names a destination after the printed number of each page. If two pages print the same number, Baren keeps the destination of the first page and adds a warning, as pdfTeX does. Every other duplicate name and an invalid name still stop compilation.

When the page numbers are not simply 1, 2, 3, `hyperref` also writes PDF page labels, for example for a `book` with `\frontmatter`. Baren checks the ranges against the shipped pages and keeps them in `pdfPageLabels`, or with the shipped special on the dvips route. The `webkit_pdf.py` bridge writes them to the printed PDF. An application that prints the HTML itself gets the drawn page numbers, but no labels in the PDF file.

Generated Classic DVI PDF links and named destinations follow the same `dvips` offset and magnification as the painted page. The [physical print check](Tools/verify_dvips_navigation.py) measures both axes and link rectangles with `dvips` and Ghostscript, including default stock. Other PostScript drivers and arbitrary input PostScript do not gain support.

Horizontal pLaTeX uses JIS codes and upLaTeX uses Unicode for the supported Japanese faces. The DVI file references the original JFMs and virtual fonts. Its viewer or driver needs matching font files and maps. Vertical writing, transformed or directly linked Japanese runs, and unverified character packets produce diagnostics.

The pdfTeX primitive `\pdffilemoddate` reads a file's modification time. Portable projects retain the queried timestamps in the optional `fileTimes` map. Each input name maps to Unix `seconds` and a signed `utcOffset` in seconds. A missing file expands to the empty string. A virtual input with no timestamp reports an error. Setting `SOURCE_DATE_EPOCH` selects UTC for disk timestamps and leaves their values intact. The browser stores uploads and edits to timed inputs in UTC. Its local TeX reference service accepts UTC timestamps only.

For documents using the direct pdfTeX graphics driver, pass `--engine-profile pdftex` to both `build` and `project`. If declaring a LaTeX engine as well, use `--latex-engine pdflatex`. The Swift API uses `BarenEngineProfile.pdfTeX`. This selects `pdfoutput=1` for macro execution and loads the distribution's `pdftex.def` when requested by the graphics package. Baren records supported quarter turns in horizontal lists and boxes in its page representation. A standalone PDF still uses the print bridge. Changing output mode, raw DVI specials, vertical graphics commands, non-orthogonal matrices, scaling and general PDF primitives remain unsupported. Omitting the profile retains the existing `standard` package selection with `pdfoutput=0`.

In this profile, `\pdfximage` and `\pdfrefximage` can import a limited subset of single-page PDF 1.3 through 1.7 plots, including files produced by R's [PDF device](https://stat.ethz.ch/R-manual/R-devel/library/grDevices/html/pdf.html). The reader requires a single dense classic cross-reference table (up to 64 objects, generation zero), a zero-origin integral MediaBox on the page or its parent, and a recognized page and resource structure. Page resources can be inline or indirect. A content stream can refer to a separate integer for its length. File IDs can be pairs of 16-byte hexadecimal strings. The output setting must be PDF 1.4 or later. A newer input version produces a warning on each scan. It converts supported paths, clips, colors, opacity and [selected labels](Notices/PDFVector.md) into page drawing operations. Unsupported features such as annotations, embedded fonts, arbitrary content operators and additional pages stop the import. Supply PDF bytes via `byteFiles` in a portable project. Each input still has a 1 MiB file limit. The decoded stream limits are 2 MiB per plot and 8 MiB across distinct plots, with up to 150,000 drawing commands across those plots. Repeated placements also count toward the page driver's drawing budget.

**If a PNG is reported as invalid UTF-8:** run `diagnose` with your existing settings. If the inputs include `dvips.def` and the diagnostic points to byte `0x89` at the start of a known PNG included by `graphicx`, the driver may be reading the image as TeX source. For a document intended for direct pdfTeX graphics, select the profile explicitly:

```sh
baren diagnose main.tex --texmf /path/to/texmf --latex-engine pdflatex
baren build main.tex --texmf /path/to/texmf --latex-engine pdflatex --engine-profile pdftex -o output
baren project main.tex --texmf /path/to/texmf --latex-engine pdflatex --engine-profile pdftex > project.json
```

This does not fix malformed TeX source or override an explicit driver in the document. The [PNG profile check](Tools/verify_graphics_profile_cli.py) compares both routes using a two-pixel image.

The dvips route also reads a bounded Gnuplot EPS subset. It checks a complete terminal prolog, then converts the data into typed paths. The supported graphics-only profiles (5.0 patchlevel 3 with `Color true` and 5.2 patchlevel 6 with `Color false`) handle lines, dashes, explicit RGB, dots, crosses, stars and outline markers with center dots. Labels in a separate TeX overlay remain the responsibility of the including document. Selected color profiles from 4.6 and 5.2 also support opaque crosshatches and enhanced Helvetica or Arial labels with supported rotations. Both label names use the built-in Helvetica metrics and TeX Gyre Heros contours. Other prologs, unsupported drawing operators and conversion through epstopdf are rejected. No PostScript interpreter runs.

Plot input is limited to 256 KiB per file and 8 MiB of reads per pass, in addition to the existing project and ordinary input limits. Repeated placements cost up to 8 MiB of data per pass. The page driver allows up to 65,536 commands per plot and 1,500,000 units of drawing work across plots. The general EPS limit remains 64 KiB. None of these reads increases the TeX execution allowance.

In the explicit pdfTeX profile, Baren recognizes the default `epstopdf` / `repstopdf` request for a project EPS file. It builds the derived PDF in memory without launching any process. The supported subset uses an integer bounding box, explicit gray or RGB ink, line widths, and filled or stroked rectangles. It requires the standard `name-eps-converted-to.pdf` naming rule and a simple relative input name. A generated image inherits its source timestamp and is private to that pass. A one-image PDF form can clip that vector drawing to a smaller viewport, including a translated image inside the box. Nested forms and mixed contents are unsupported. Image matrices can scale filled rectangles independently along the two axes. Stroked rectangles require a uniform stroke scale, including under rotation and reflection. General PostScript, arbitrary PDF imports, and shell execution are unavailable. Other stream 18 requests report an error.

The optional `--emit pdf` route prints the generated HTML through Linux WebKitGTK. It requires Python 3, PyGObject, WebKitGTK introspection bindings, `pypdf` 3.17 or later, and a display server; a headless setup can use `xvfb-run`. These components are not required for HTML or page JSON output. The `shape-text` helper requires Python 3 and a locally installed HarfBuzz library. Browser and printer output can differ, so validate the rendering path you intend to ship.

By default, `shape-text` asks HarfBuzz for advances in scaled points. With
the Experimental `--xetex-positions` flag, it shapes in font design units
and converts each accumulated position and the full width to scaled points
using XeTeX's rounding. For example, to position one Latin run at 10 pt,
use `baren shape-text FONT.otf drifts --script Latn --size-sp 655360 --xetex-positions`.
The result includes `"positioning": "xetex"` under `shaping`. Supply a
single directional run and the selected font for `--direction ltr`
(the default) or `--direction rtl`.

The Experimental `--luahbtex-positions` mode uses horizontal Harf
positioning as in LuaHBTeX 1.18.0 with luaotfload 3.29. For example, run
`baren shape-text FONT.otf drifts --script Latn --size-sp 655360 --luahbtex-positions`.
Baren rounds each nominal glyph width and its adjustment independently.
The result includes `"positioning": "luahbtex"` under `shaping`. Use one
font covering the text and choose the direction, script, language and
features appropriate to that font.

Each ASCII space contributes its shaped advance without a glyph. To carry
spacing from a TeX job, use the Experimental `--glue-adjust-sp` option with
one signed adjustment per ASCII space in logical input order. For instance,
`--glue-adjust-sp=0,72745` leaves the first space alone and adds 72745 sp
to the second. Use an equals sign for a list starting with a negative
value, as in `--glue-adjust-sp=-8,25`. The values appear in
`shaping.glueAdjustSP`. Baren does not infer sentence spacing, collapse
spaces or insert discretionary breaks.

A soft hyphen (U+00AD) keeps its shaped glyph in this unbroken run.
For an independently shaped invisible character such as U+200B, the
font must cover both that character and U+0020. The output includes
the replacement space glyph and accounts for its cancelling kern.
Neither uses a value from `--glue-adjust-sp`. This follows the invisible
character set of luaotfload 3.29 with Unicode 16.0 data. A control that
is missing, reshaped or merged into another cluster is unsupported.

An empty glyph run, a missing glyph or a space that does not shape as one
independent space is unsupported. This mode uses the supplied font file
directly. It does not load Lua, run a package or implement a TeX paragraph.

For mixed directions in one string, the Experimental `--direction auto`
option requires the ICU common library and either positioning mode. For example,
`baren shape-text FONT.ttf 'سلام123٤٥' --script Arab --direction auto --xetex-positions`
keeps the digits in reading order inside the Arabic text. ICU takes the
first strong direction and uses the script direction as its fallback.
Baren shapes up to 1,024 visual runs on one line using one font, with the
same script tag when supplied. `shaping.visualRuns` lists the direction,
UTF-8 start and byte length of each run in visual order. Clusters still
index the original string, which remains intact in XDV as actual text.
For an ordered list of alternatives, repeat the Experimental
`--fallback-font PATH` option. It requires `--xetex-positions` and ICU.
For example, with a Latin primary font and an Arabic fallback, use
`baren shape-text Latin.ttf 'AVسَلَامٌ12بُVA' --direction auto --xetex-positions --fallback-font Arabic.ttf`.
Omit `--script` to let HarfBuzz guess it for each segment.

Baren tries the primary face first, then face 0 of each alternative, in
argument order. The first font with nominal glyphs for all characters in
an extended grapheme cluster wins. This keeps a base and its combining
marks together. Most default-ignorable characters, such as joiners, need
no separate glyph. Baren checks Hangul fillers, Mongolian variation
selector 4 and shorthand format controls for coverage, since HarfBuzz
10.2 can display missing glyphs for them. Clusters consisting entirely
of characters that need no glyph use the preceding font, or the following
font at the start of the line.
A line of just these characters uses the primary font.
This check does not guarantee a particular variation
sequence, ligature or emoji presentation. If no font covers a cluster,
Baren keeps it in the primary font and lists its UTF-8 byte range in
`shaping.uncoveredClusters`.

The output lists all supplied fonts in order, starting with font ID 0.
`shaping.fontRuns` gives the original UTF-8 start, byte length and font ID
of each XDV run in paint order. Each run holds its original text. Sort
these ranges by `utf8Start` to recover reading order. With several fonts,
each segment has its own rounded width. When the same font is selected
for the entire unwrapped string, it stays in one XDV run across changes
of direction.

The limits are eight alternatives, 128 MiB for all fonts together and
1,024 output runs.

### Wrapping a paragraph

The Experimental `--wrap-sp N` option fits one paragraph into lines up
to N scaled points wide (65,536 sp per point). For example, to use a
42 pt measure, a 3 pt word space and 14 pt between baselines, run

```sh
baren shape-text Latin.ttf 'Today שלום עולם 123 tomorrow' \
    --fallback-font Hebrew.ttf --xetex-positions --direction auto \
    --wrap-sp 2752512 --space-sp 196608 --baseline-skip-sp 917504
```

This mode requires `--direction auto`, `--xetex-positions`, ICU for
grapheme boundaries and FriBidi with paired bracket support. It resolves
the paragraph direction once, before fitting lines. To override the
first strong direction, use `--paragraph-direction ltr` or
`--paragraph-direction rtl`. Each line starts at x = 0. The first
baseline is y = 0 and y increases down the page.

Baren collapses consecutive ASCII spaces, tabs, CRs and LFs to a
single gap and discards leading and trailing gaps. A space following a
Unicode Prepend character such as U+06DD still makes a gap. If a space
has a following combining mark, joiner or other grapheme extension,
the whole cluster stays in its word. Other spaces, including nonbreaking
spaces, stay in the text. NEL, line and paragraph separators
are rejected. The default gap is one third of the font size, and the
default baseline skip is 1.2 times the font size, both rounded to sp.
Each word uses the same font selection rules as above. Baren places
words in input order until the next word would exceed the measure,
using each candidate line's visual order and rounded advances. An
overlong word occupies its own line without hyphenation. The helper
does not justify text, paginate, or process XeLaTeX documents.

The single output page contains positioned XDV runs in paint order.
Gaps are positions between runs. To recover the full source, use
`shaping.paragraph.text`. The paragraph also records `baseLevel`,
`widthSP`, `spaceSP`, `baselineSkipSP` and `lines`. Each line gives the
original byte range (`utf8Start`, `utf8Length`), zero-based `firstRun`
and `runCount` in the page, baseline `ySP`, actual `widthSP` and any
`overflowSP`. Cluster and run offsets are relative to the original
UTF-8 input. The paragraph must contain a word. The limits are 65,535
input bytes, 65,535 output glyphs and 1,024 font runs. To bound the work
of ordering text, the 1,024 visual run limit applies to the paragraph
before wrapping (including gaps), each candidate line and the final
lines combined. For example, in a right-to-left paragraph, digits and
spaces can alternate direction even when each word will be on its own
line. These options do not affect the document compiler.

### Typeset a short multilingual article

The Experimental `shape-article` command reads an article, breaks its
paragraphs into lines and writes XeTeX v7 XDV. Try the two-page
[river notes](Examples/native-article/river.tex) with the bundled CMU Serif.
The host needs Python 3, HarfBuzz and ICU.

```sh
.build/release/baren shape-article Examples/native-article/river.tex \
    --font cmunrm.otf Sources/BarenCore/Resources/cmunrm.otf -o river.xdv
.build/release/baren inspect-xdv river.xdv
```

The command implements a [limited article and fontspec profile](Tools/NATIVE_ARTICLE.md).
Provide the font files yourself and mark page breaks in the source.
The standard compiler, Studio and WASI commands keep their existing layout paths.

## WebAssembly

The source tree includes a WASI Preview 1 command target and a small host implementation. Install the Swift 6.4.3 WebAssembly SDK, then run:

```sh
bash Tools/build_wasm.sh
.build/release/baren project Examples/minimal/main.tex > project.json
node Tools/run_wasm.cjs project.json .build/browser/baren.wasm
```

For a project exported with a supported DVI engine and the Computer Modern font profile, `node Tools/run_wasm.cjs --dvi project.json .build/browser/baren.wasm > document.dvi` writes the binary DVI stream. In the browser, `await BarenWASI.classicDVI(module, project)` returns the same bytes as a `Uint8Array`. The default compilation still returns page data and auxiliary files.

The build script checks the Swift version and SDK identifier. `BAREN_SWIFT_SDKS_PATH` can select the SDK installation directory. A WebAssembly binary is not required for native builds and is not included in the source tree. Keep the [runtime license notices](Notices/Wasm/Sources.md) with any distributed WebAssembly executable.

### Identify a missing TeX input

When a required TeX source, package or class is absent, Swift clients can
inspect `EngineDiagnostic.missingInput`. The optional value has a normalized
project-relative `path` and a `projectOnly` flag. A leading `./` forbids
distribution lookup. The name is derived from the executed file open and
is untrusted. Never treat it as permission to read or download anything.

Use `baren check main.tex --diagnostic-json` to write compilation failures
to stderr as JSON (exit 1). In a WASI compilation request set
`"includeMissingInput": true` to receive the same optional field in the
error response. The browser helper exposes it on the thrown Error.
For example, a missing class can produce
`"missingInput": {"path":"article.cls","projectOnly":false}`.
A missing entry point, a negative existence probe, an access error, or an
input limit does not request a dependency. Existing diagnostics, diagnostic
replay and ordinary successful responses retain their formats.

### Look up a missing TeX file

`baren lookup-package article.cls` prints the same inventory information as
`try TeXPackageCatalog.standard().lookup("article.cls")` in Swift or
`await BarenWASI.lookupPackage(module, {path:"article.cls"})` in the browser.
Swift also accepts `lookup(missingInput)` directly. Keep the leading `./` for
a project-only request. Subdirectory names never fall back to a basename.
An unknown file returns an empty candidate list. Different package owners
set `ambiguous`. Multiple versions may belong to a single owner.

The built-in index identifies the LaTeX2e 2024-11-01 PL2 article class and
its three size files. It contains metadata only. A host supplies the actual
files and verifies their hashes against a trusted inventory. A lookup never
reads project files, selects a version, installs anything or grants access.
Do not infer permission to fetch files from an existence check.

For a larger local inventory, [build the LaTeX classes and AMS bundle](Tools/tex-package-bundle.md).
Its 19 generated inputs come from the pinned upstream source archive.
Generation requires pdfTeX once. Verification and Baren compilation work
offline without a TeX installation. Keep the original catalog available
for documents that already use a four-file article lock.

Use `baren list-packages`, `try TeXPackageCatalog.standard().inventory()`
or `await BarenWASI.listPackages(module)` to inspect all releases without
opening a document. The result contains `formatVersion` and `releases`
in the catalog format below. It includes every origin, file hash and direct
dependency, even for packages with overlapping file names. Files are sorted
by path. Release order is deterministic and does not select a version.
A host can use the list to show its bundled files separately from downloads.

Use `--catalog FILE.json` (CLI, up to 12 MiB) or the optional `catalog`
object in a Wasm `lookupPackage` or `listPackages` request to replace the index. Version 1
accepts at most 512 releases, 8,192 files total and 64 dependencies per
release. Each release lists an identity, files with lowercase SHA-256 digests
and exact dependencies. Identifiers and flat file names use ASCII letters,
digits and `+-._@` up to 255 bytes. Locations are host-defined logical IDs.
Origins are `user`, `bundled` and `installed`. Input order does not affect
the manifest digest. A digest alone cannot establish trust in the catalog.

```json
{"formatVersion":1,"releases":[{
  "id":{"package":"example","version":"1","origin":"user","location":"example-folder"},
  "files":[{"path":"empty.tex","sha256":"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"}],
  "dependencies":[]
}]}
```

A partial release can reserve other file names from its package in
`projectMembers`. Use catalog version 2 exactly when at least one release
has a nonempty list. Names must be unique within a release, disjoint from
`files`, and count toward the same 8,192 total. A known name adds no bytes,
permission or download candidate. A project file matching that name
prevents implicit use of bundled siblings in either load order. Use
`try catalog.projectOwners(for: "hyperref.sty")` to check an exact local
replacement before offering the user an explicit override. The member
list contributes to that release's manifest digest. Version 1 catalogs
and the digests of releases without this list remain unchanged.

For a host with its own approved package sources, compose the standard
inventory with user and installed releases. Select an exact ID only after
checking the requested path, project precedence and the user's choices.

```swift
let catalog = try TeXPackageCatalog.standard(adding: authorizedReleases)
let plan = try catalog.requiredReleases(for: chosenReleases)
```

The plan lists the requested releases and their transitive requirements in
package order. Repeated IDs are folded together. Each entry includes an ID
and a manifest digest. An ambiguous dependency requires an explicit choice
of location. All choices must agree on one release per package, including
across cycles. Choosing two releases of one package raises
`ambiguousVersion`. The plan checks versions only. Two packages may contain
the same file name. The resolver rejects an ambiguous owner when the file
is requested. A plan does not prove file availability or authorize a fetch.
Create a fresh resolver for actual reads using only the sources still
accessible to that document.

Swift hosts can supply a trusted inventory to `TeXPackageResolver`. Create
one instance per job and share it across all passes and profile retries.
The project reader and the distribution reader must throw on access denial,
I/O failures and resource limits. Return `nil` only for absence.

```swift
let resolver = try TeXPackageResolver(
    catalog: catalog, preferred: chosenReleases, entryByteCount: mainBytes,
    project: readAuthorizedProjectFile,
    distribution: readAuthorizedPackageFile)
let input = try resolver.read("article.cls")
```

Pass the larger of the main file's original and decoded byte counts as
`entryByteCount` on both fresh and locked jobs. This reserves space once
against the 8 MiB ordinary input budget. PNG data has a separate 8 MiB
budget. A host that already accounts for the main file independently can
omit this argument. Supply the main file once through the host. Do not read
it again as a package dependency. The file limit remains 1 MiB.

A project member claims its package. The resolver will not silently complete
it with files from another source. The one exception is an unmodified copy.
If every project file read from a package has the SHA-256 recorded for one
release, that release can supply the remaining members. The files may be read
in either order, but a release that has already supplied a file is never
replaced: a later project copy must match it. This also satisfies an exact
dependency on that release. One edited file, a file from another release or a
`projectMembers` name without a digest stops the job as soon as the package
needs another source. The lock lists the project copies and the release
separately.
A host can pass an explicit per-file
`projectOverrides` set after a user chooses a local substitution. Otherwise
a selected release must provide the entire requested set. Absent a user
selection, the first available tier is used (user location, bundle, then
installed). Conflicting owners, unresolved version ties, missing or modified
members and incompatible dependencies stop resolution. Only files requested
by the engine are opened. The compiler separately accounts for the entry
point and all inputs against its shared job limits.

After a successful job, `try resolver.snapshot()` returns a versioned,
Codable `TeXPackageLock` for the host to display and optionally save with
that document. It records file hashes, sources, explicit local substitutions,
negative probes and selected releases including transitive requirements.
It contains no file data. A host must check the size and provenance of
serialized data before decoding it. Schema version 1 rejects unknown
versions and uses the same file, probe and release count limits as the
resolver.

```swift
let locked = try TeXPackageResolver(
    catalog: currentCatalog, locked: savedLock, entryByteCount: mainBytes,
    project: readAuthorizedProjectFile,
    distribution: readAuthorizedPackageFile)
let inputsStillMatch = try locked.revalidate(savedLock)
```

Always make a fresh resolver with current grants. Restoring a lock never
grants access. Missing or changed releases, modified inputs, new project
conflicts and new effective queries need an explicit decision. Revalidate
the entire trusted record before reusing output. If any check fails, discard
the cached result. Also check source bytes, clock, settings, compiler and
authorization independently. Use a fresh unpinned resolver with the user's
current choices to preview an update. Replace the document's lock only on
confirmation after success. Removing a lock changes the host selection policy
without deleting files or releases.

### Reproduce a compiler stop

Use `baren project main.tex --replay-stop > stop.json` with the same engine, font,
distribution and pass options as the failing build. A captured failure writes the
original diagnostic to stderr and exits with status 1. Check that the file is
nonempty before running `node Tools/run_wasm.cjs --full stop.json baren.wasm`.
Compare both diagnostics after removing the CLI prefixes. Use the same clock
settings for time-dependent documents. The guest applies the same optional
time limit to a new run. A timeout on either side leaves the stop unverified.
Keep these files private because they contain the source bytes read by the compiler.

The request records successful and missing lookups across passes, including
explicit `./` queries. Unopened attachments remain in the original project.
The same file, job and transport limits apply. Failed reads, unstable inputs
and unrepresentable traces do not produce a request. The guest computes its
own diagnostic and rejects a changed lookup set or a newly successful build.
This check covers only the observed stop. Use a normal project export for a
full document and auxiliary comparison.

## Browser editor

The English browser editor supports source editing, project import/export, reader layout controls, live page previews, auxiliary files, and printing. Build its self-contained HTML after compiling the WebAssembly target:

```sh
python3 Tools/build_playground.py --wasm .build/browser/baren.wasm
```

Open `.build/browser/Baren-Playground.html` in a browser with WebAssembly, workers, and gzip `DecompressionStream` support. Compilation runs in the browser worker. The HTML includes its fonts, examples, license notices, original font archives, and a byte-verified corresponding-source ZIP. It can also be built without `--wasm`; use **Open Wasm** to select a compiled module later.

Japanese examples deliberately retain their original manuscript text. The optional local reference mode uses an explicitly enabled local TeX server. See the [browser editor guide](Web/README.md) for dependencies and source-manifest maintenance.

## Tests and resource generation

The Python checks and generators require Python 3.10 or later. The Node.js checks use its built-in test runner. Native Swift builds do not require either tool.

```sh
swift test --build-system native
python3 -m unittest discover -s Tools
node --test Tools/test_prerender.mjs Web/test_wasi.cjs
swift test --build-system native --package-path Examples/reader-session-sdk -j 1
```

Most Swift tests use bundled fixtures. Some independent reference comparisons require TeX Live and `pdftex`. The Swift tests search absolute `PATH` entries, followed by `/Library/TeX/texbin` on macOS and `/usr/bin`. They pass this search path to the Python helpers they launch. Run standalone helpers with TeX on your own `PATH`.

To select the tree for the LaTeX kernel and glyph mapping tests, set `BAREN_REFERENCE_TEXMF_DIST` to the `texmf-dist` directory. Otherwise the tests query `kpsewhich` alongside `pdftex`, with a fallback to `/usr/share/texlive/texmf-dist` for the system installation. The glyph mapping test still requires the pinned file hash. Tests skip when their stated prerequisites are absent. The WASI host test also skips its real-compiler case until a module is supplied. A skipped reference comparison is not a compatibility pass.

The optional `verify_expl_x_variants.py`, `verify_expl_f_variants.py`, `verify_expl_immediate_output.py`, and `verify_pdf_glyph_unicode.py` tools compare a supplied native executable and optional WebAssembly module against frozen original-engine observations. Run each tool in `Tools` with `--help` for its arguments. They require the specific TeX sources recorded by their fixtures; the glyph comparison also checks the reference executable and format hashes and requires `pypdf`. A different TeX installation may require a separately reviewed set of reference observations.

On memory-constrained build hosts, start with `-j 1`. Swift 6.4.3 can also reduce compiler memory with the following optional test invocation:

```sh
swift test --build-system native -j 1 -Xswiftc -gnone
```

The [Tools guide](Tools/README.md) describes the included generators and comparison helpers. Generated font and Unicode resources are already included; rebuilding them is optional and requires the specified upstream inputs. Preserve fixed reference expectations when changing the compiler. Add a small reproducer and compare against the relevant upstream behavior for new compatibility work.

Japanese and other multilingual text in fixtures is intentional test input. Original third-party legal texts are retained in their original language.

## License

Unless otherwise noted, original Baren code is licensed under the [MIT License](LICENSE). Ported LaTeX definitions, font software, Unicode data, and other third-party components retain their respective licenses. The MIT license does not replace those notices.

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and the `Notices` directory before redistributing source, compiled executables, embedded fonts, or generated documents. In particular, the complete EC original distribution is deliberately retained as an archive and embedded in HTML outputs that use the corresponding fonts.
