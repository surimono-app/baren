# Baren

Baren is an experimental TeX and LaTeX typesetter written in Swift. It compiles supported manuscripts into positioned page data and self-contained HTML, with a command-line interface, a Swift library, and a WebAssembly command target.

**This is a prototype with partial TeX and LaTeX compatibility.** A successful build of Baren does not imply that an arbitrary document class or package will compile. Unsupported operations report diagnostics. The test suite contains small, fixed inputs that define the implemented behavior; it is not a claim of compatibility with the complete TeX ecosystem.

## Development candidate: 0.43.0

This branch extends the sealed 0.42 prototype. Command-definition key properties delegate to the original expandable or protected, local or global helpers and preserve the distinction between declaration time and assignment time. Its release validation is tracked separately from the published 0.42 distribution.


T1 Palatino text now supports the eight PSNFSS `ppl` faces and the original `bx` to `b` substitutions at requested font sizes. The original TFM metrics and supported VF slots determine character placement. Self-contained HTML uses separately named outlines derived from TeX Gyre Pagella 2.501; these are not claimed to be the original Adobe or URW outlines. Missing original VF slots, OT1/TS1 Palatino, arbitrary physical fonts and unverified mathematical families remain explicit boundaries. Text declarations call the current public font selector and ring-accent helper, including saved aliases and local replacements.

The standard page-output adapter executes the current `@outputpage` wrapper, shipout hooks, delayed body writes and page-counter actions in their verified order and scopes. It applies the supported kernel paragraph, list, language and active-character resets, restores local state before aftergroup callbacks, and preserves the observed global list-state restoration. Packages may retain the original action or append state-only code. Capturing one expansion of `clearpage` no longer creates self-recursion after a package wraps that command, and document termination invokes the current command. The physical-page adapter does not reproduce the full original kernel macro bodies. Its guarded shipout and page-frame helpers cannot replace, suppress, or repeat a selected physical page. Unsupported painting hooks and unmodeled assignment continuations report diagnostics. The unchanged `wrapfig` load-only input is covered by the current paragraph-restoration path. This does not establish general `wrapfig` layout support. Hook ordering is reused until its code or rules change, and diagnostics respect the transcript budget.

The output adapter executes the current `@arrayparboxrestore` and `stepcounter{page}` definitions inside their original output groups. A page action must perform exactly one global increment by one; omitted, repeated, local, or different increments remain explicit boundaries. Guarded dimensions, glue registers, and omitted wrapper helpers retain both their values and their control-sequence meanings. A replacement that would alter the next page's layout is diagnosed even when its current numeric value is unchanged.

Nonpainting foreground and background hooks preserve the original four box groups and four color groups, their mode and group observations, immediate effects, aftergroup callbacks, and next-use behavior. The temporary shipout box uses the original reserved slot and does not consume a public box allocation. Twenty fixed PGF 3.1.10 setup declarations are accepted only as exact original payloads. They remain box material until shipped, so discarded boxes and unplaced leaders contribute nothing, while copied boxes retain declaration order and duplicates. Classic DVI emits these document prologs on its first page; it does not reproduce each original special's byte offset or page placement. Unknown PostScript, painting overlays, shading, and transparency remain outside this interface.

Before omitting the original output routine's font-reset stages, the adapter checks the current size-command bodies, font helpers and observable hook effects. This also catches callbacks installed while a class is loading. The verified stock-page cases preserve local count-only font hooks whose changes cannot affect the output; hooks that can change a page counter, running head or another callback remain explicit boundaries. Pending size updates are checked for baseline overflow, while unused baseline fields do not themselves cause rejection. Next-use font hooks, font-hook ordering rules, unrecognized helper replacements and unsupported live font sizes receive diagnostics. Explicit changes to a per-size NFSS font cache also receive a diagnostic before output; both the live-size reset and the normal-size reset are checked. Ordinary cache reuse, bare name lookups, local restoration and reader scaling remain supported. These checks do not establish general compatibility with custom font-selection programs.

Internal vertical boxes retain direct saved-position and delayed stream-operation nodes through copying, unboxing and vertical splitting. Such nodes do not change box dimensions or the surrounding previous depth, and unused boxes do not execute their operations. `unhcopy` and `unhbox` can start a packed paragraph, including from empty or void boxes. They run `everypar` before reading the source register and preserve breakable material, font state and delayed operations. Post-line `vadjust` material is supported inside these paragraphs, including nested and multiple adjustments and adjustments following hyphenated words. Outer single-column paragraphs also migrate penalties and plain vertical glue after their actual containing lines. See [the adjustment fixtures](Tests/Fixtures/outer-paragraph-adjustments/README.md) for the supported cases. Restricted horizontal boxes, other outer adjustment material and unimplemented standard special-output penalties receive explicit diagnostics.

Custom records actually written to the document's main or included-part auxiliary file participate in the existing bounded recompilation loop. The compiler detects stable contents, cycles and the pass limit, including a cycle in which a later pass stops writing a record. Unshipped writes, unrelated output files and unused built-in labels do not by themselves enable extra passes. The generic LaTeX `@newl@bel` reader retains namespaced global definitions, unexpanded payloads, duplicate warnings and its preamble-only restriction.

The unchanged single-note and three-page two-sided `marginnote` fixtures now converge and match the original DVI drawing at exact integer coordinates. Their `newmarginnote` records also match the original DVI/PDF runs byte for byte; auxiliary format boilerplate is outside that record comparison. This verifies those inputs, not arbitrary margin-note options, surrounding packages or output routines. Original PDF-mode observations do not establish fresh Baren PDF rendering or text-extraction acceptance for these additions or the new Palatino display catalog.

The additional expl3 character-category helpers and ordinary glue initialization wrappers preserve current helper lookup, saved primitive meanings, grouping, assignment callbacks and reserved register values. These additions do not change the existing token-allocation or execution limits for large package initializations.

Ordinary macro replacements can share a constant body, one scanned argument, or a single argument with fixed tokens before and after it. The last case uses one input frame over three existing slices. Scanners, ligature formation and delimiter matching see the same continuous token sequence, with source positions, categories and protection flags preserved. Repeated parameters and other composite replacements retain their materialized path. Argument validation and execution, allocation, frame, deadline and cancellation limits remain enabled. The allocation counter measures its existing token-input charges, not total memory or runtime.

The literal append pattern `\expandafter\def\expandafter\target\expandafter{\target <tail>}` can copy an eligible stored body without dispatching all of its tokens again. It uses current primitive and target meanings, the ordinary tail scanner and assignment rules. Observable prefixes, assignment callbacks and other ineligible contexts retain the ordinary path. Repeated appends still copy and validate growing arrays; this optimization does not make them linear.

The live three-argument macro shape `\storedtoks{#1}\edef#3{\the\storedtoks}` can assign an eligible token list and definition without replaying generated copies of the payload. It checks the current macro body, register and primitive meanings, preserves token categories, source positions and literal parameter characters, and retains the original path for observable prefixes, assignment callbacks and other excluded contexts. The [token-list-definition fixtures](Tests/Fixtures/token-list-definition/README.md) cover the finite semantic interface. The execution, allocation, frame and cancellation limits remain unchanged; this optimization does not establish completion of resource-limited PGF manuscripts or a general runtime speedup.

An otherwise empty `clearpage` now executes a supported custom output callback, including delegation to the saved kernel routine. The callback observes the original output group, box, penalty and page state. Prior delayed writes, saved positions, color declarations and supported PGF object declarations move into its box and take effect only when that material is shipped. Fixed inputs include loading unchanged `lineno`; they do not establish line-numbered paragraph support. Nonempty native pages and returned material use the separate interfaces described below. Float ownership and unmodeled helper replacements retain explicit diagnostics.

The supported page builder exposes `pagegoal`, `pagetotal` and `pageshrink` at contribution and output boundaries. Direct goal/shrink assignments survive groups as in TeX; output callbacks observe the captured builder state, while physical packing continues to use the actual node glue. Paragraph-start glue is retained at its original contribution time. A paragraph command in outer vertical mode contributes the preceding skips even when it produces no line. A final kern waits for the next node. The [spacing tests](Tests/Fixtures/page-contribution-timing/README.md) check both register reads and the page breaks they control. The [page-state fixtures](Tests/Fixtures/page-state-primitives/README.md) define the finite assignments, aliases, timing, resets and rejection cases in the standard and explicit DVI profiles. Inside the existing single-column explicit output context, `shipout` can place an already packed box or copy at the backend origin without adding class heads or incrementing the live page counter. Copied and consumed boxes retain their delayed operations. Arbitrary outer shipout, nonempty shipout hooks, changed backend origins and Reader overrides for this direct path remain explicit boundaries.

For the native single-column LaTeX class profile, a changed `@makefcolumn` or `@tryfcolumn` can also execute when the clear-page tail is actually empty. An initial `everyvbox` callback runs there even before either helper changes, including in a document that produces no physical pages. The original kernel token list receives a real box 255; helper code can distinguish a void register from an empty vbox, save or copy real box material, and preserve deferred writes until physical output. The [native empty-clearpage fixtures](Tests/Fixtures/native-empty-clearpage/README.md) compare these effects with the original engine. A separate [deferred-float path](Tests/Fixtures/deferred-float-output/README.md) transfers the original top, bottom and deferred single-column vboxes to live registers. Its selection and packing loops can split a queue over several pages. A custom helper can save, replace or rotate the packed column before physical output. Nonempty single-column pages use the separate returned-column path described below. The built-in compact `baren` class retains its native flush for a genuinely empty single-column page: stored, unshipped boxes and an unused vbox hook do not create a LaTeX column box. Pending page nodes, actual physical output with a vbox callback, and native two-sided `cleardoublepage` callbacks remain explicit boundaries.

The [deferred destination cases](Tests/Fixtures/deferred-float-destinations/README.md) check the position and page of a label after the float has been selected. A saved box can supply a destination when it actually ships. Discarding the box leaves no invisible link target. Copying the same target onto the page twice is rejected. Arbitrary output programs and the raw hyperref PostScript protocol remain separate boundaries.

A nonempty native single-column page retains its actual line boxes, natural glue, kerns, penalties, marks and deferred operations. A changed `@makecol` or `@combinefloats`, or an output-entry assignment callback, receives a real box255 in the same compilation job. The returned box replaces the selected body, and the output group remains alive through shipout hooks, delayed writes and page-counter actions. Its height and depth determine the body baseline and plain folio position. A helper-local maximum depth remains visible during shipout, while following columns use the restored value; global assignments persist. Each copied write is shipped with its own box; discarded body writes do not run. Material after the original page cut is saved before replacement, including color-only prefixes. Direct outer hboxes retain their original dimensions and raw horizontal material. The [native-column fixtures](Tests/Fixtures/native-column-handoff/README.md) compare complete traces, physical pages, drawing order and exact DVI positions, together with Native/Wasm document and auxiliary equality. Float and footnote ownership, returned depths at or below TeX’s -1000pt ignore-depth sentinel, shifted outer boxes and lines, unsupported vertical specials and persistent layout changes outside this finite interface remain explicit boundaries. Built-in compact pages and two-column output retain their existing paths and helper checks.

Stored hboxes, vboxes and vtops contributed among native paragraphs now retain their original node kind, child list and per-occurrence dimensions through output. A later register assignment cannot change an earlier contribution. `lastbox` and `vsplit` inspect the original children; copying or discarding the output preserves delayed-write ownership. Empty boxes remain distinct from void registers, rules remain rule nodes, and natural page carry preserves the original material. The [typed outer-box fixtures](Tests/Fixtures/native-outer-box/README.md) define this finite scope and its exact original-DVI comparisons.

Packed vboxes and vtops preserve `moveright` and `moveleft` as placement offsets on their child boxes. Width calculation, nested packing, copying, consumption and vertical splitting retain those offsets. Removing the last box clears its placement without changing its intrinsic dimensions. Delayed writes and color changes stay with each occurrence. The [packed horizontal-shift fixtures](Tests/Fixtures/packed-horizontal-shift/README.md) define the supported grammar, exact original DVI geometry and explicit outer-list boundaries.

A custom native output routine can return boxes, fixed-width rules, glue, kerns, penalties, marks and supported nonpainting operations to the outer contribution list. Returned material precedes the already composed suffix and any unprocessed earlier return. Original line and box nodes carry their pending operations through the handoff, so the suffix is not typeset again and each write runs only at its physical shipout. Reentry uses the page-output loop and preserves the existing dead-cycle, material and deadline limits. The [returned-output fixtures](Tests/Fixtures/native-returned-output/README.md) cover source boxes, copies, glue and penalty breaks, composed suffixes, marks, color and saved positions. Float and footnote ownership, unrepresented destinations, running-width rules and unimplemented outer-list inspections remain explicit feature boundaries.

Custom page styles in the native single-column external-class profile can execute their actual header and footer programs in the live output group. Each physical page resolves the current odd/even field definitions, packs the fields with the kernel's header and footer line settings, and ships deferred operations in header, body, footer order. The [running-page fixtures](Tests/Fixtures/running-page-material/README.md) cover ordinary boxes, page counters, field redefinitions, immediate and delayed writes, and a one-page empty override. Persistent box or layout changes, changed NFSS acquisition, output reentry and group observations outside the represented wrapper remain explicit boundaries; this interface does not establish arbitrary output-routine or page-style compatibility.

The e-TeX integer `lastnodetype` observes the supported internal and outer vertical lists using their original node kinds. Box copying, consumption, unboxing and dimension edits preserve the observed kind; previous-depth records and register assignments do not become nodes. Expansion inside a write observes TeX's temporary empty list. Horizontal lists, math lists and the custom output page builder retain explicit diagnostics. The [fixed node-observation cases](Tests/Fixtures/last-node-type/README.md) define this finite interface; it is not a general inspection API for arbitrary TeX material.

[Uniform graphics scaling](Tests/Fixtures/graphics-scale/README.md) supports positive decimal `\scalebox` and proportional `\resizebox` operations from the live dvips driver in `latex` and default `pdflatex`. The package determines the box dimensions. Each copy scales its own glyphs, rules, paths, clips and destinations around the physical box origin, including nested quarter turns. The resolver checks matching reciprocal operations and rejects unequal axes, mirroring, arithmetic overflow and physical font sizes outside the TFM range. Reader scaling applies to the resolved integer page.

Finite `graphics` and `graphicx` rotations from the live DVI driver preserve the live macros' box dimensions and origins for exact multiples of 90 degrees. Typed driver nodes follow saved-box copying, discarding and nesting; the final page retains glyph orientation and transforms rule corners, vector paths, clips and navigation anchors. HTML/SVG and classic DVI preserve the glyph direction. Fixed original-engine fixtures cover standard, centered and explicit origins and compare exact DVI geometry. General angles and crossing driver scopes are diagnosed. The returned-column adapter executes the tested `lscape` body transformations with `latex`, default `pdflatex` and opt-in `pdflatex` + `pdftex`. Default `pdflatex` accepts the typed rotation pair emitted by its selected `dvips.def` graphics driver. Raw rotation specials and explicit dvips requests still require `latex`. It composes the folio after rotating the column. For a separate landscape manuscript, all three profiles match the original DVI body and folio positions in the tested Reader frames. This comparison uses integer page coordinates and does not establish PDF-coordinate equality. A float-only landscape page also runs the live float helper before rotation. The [rotation fixture notes](Tests/Fixtures/graphics-rotation/README.md) retain the separate verification boundary, including an observed one-device-dot PDF position difference and the WebKit print gate.

The explicit DVI profile preserves finite DOCVIEW settings through shipped boxes, page JSON, HTML, classic DVI and PDF post-processing. Supported settings are `UseNone`, `UseOutlines`, `UseThumbs`, and numbered-page `Fit`, `FitH`, `FitV` or `XYZ` destinations. Copied and discarded boxes, shipout order, nullable operands and PostScript real-number rounding follow fixed original-engine observations. Numeric input permits six significant decimal digits and nonzero binary32 magnitudes from 0.0001 to 999,999; smaller nonzero values and longer precision receive diagnostics because the reference driver has additional rounding behavior there. Underflow to zero remains supported. DVI output reconstructs the accepted typed declaration. Unknown PostScript, actions, nonempty Catalog dictionaries and unsupported field combinations receive diagnostics. The direct PDF profile follows the original behavior of ignoring supported raw PostScript declarations. Catalog/OpenAction checks on actual DVI-derived and post-processed PDFs are separate from fresh WebKit printing and application acceptance.

Inside a suspended PGF text box, the dvips driver can clear the stroke and fill procedures with `ps: /pgfsc{}def/pgffc{}def`. This leaves the text ink unchanged. Nested pictures inherit the cleared procedures until `pgfr` restores the saved ones. The [text-box checks](Tests/BarenCoreTests/PGFTextBoxTests.swift) cover copies, discarded boxes, both color definitions, and invalid positions or payloads. This support is limited to the exact paired reset in a text box. Rotated PGF text remains unsupported.

The `latex` entry point exports resolved Page IR paths as isolated dvips specials at their exact paint steps. The [path writer](Sources/BarenCore/DVIPathEncoding.swift) emits integer sp operands for segments, clipping paths and stroke dimensions. It retains fill rules, stroke styles and the original numeric ink. Every path must occur once in an explicit paint order. The writer accepts typed data only. It never copies a manuscript's PostScript program into the path special. Use dvips to render these DVI files. The [export checks](Tools/dvi_paths.py) compare the bytes with Page IR, separately from the original-driver comparison.

The finite empty Catalog update `ps:SDict begin [ {Catalog}<<>> /PUT pdfmark end` also remains typed box material until shipout. Unused or overwritten boxes contribute no declaration; copied and consumed boxes retain the observed event count and physical page order. Page JSON records those page numbers in `dviEmptyCatalogPuts`, and classic DVI reconstructs the fixed payload at the start of each corresponding page. Original DVI-derived PDFs establish that the empty update preserves existing Catalog settings, including preceding and following DOCVIEW updates. This interface permits ASCII whitespace and literal delimiter variations, with a 4096-byte payload limit and at most 1024 shipped declarations. Other objects, nonempty dictionaries, actions, unknown PUT names and extra PostScript operations receive diagnostics. The [fixed Catalog PUT cases](Tests/Fixtures/empty-catalog-put/README.md) separate original observations, emitted DVI and actual PDF checks; exact original special byte offsets are not retained.

The standard `obeyspaces` command retains the original active-space definition and its robust public wrapper. Fixed reference tests cover helper replacement, saved aliases, grouping, assignment callbacks, prefixes, previously tokenized spaces, line and comment handling, space factors, and line breaking. This command is distinct from the nonbreaking spaces used by the stock verbatim environment.

Meta keys can forward values to a different key module with `.meta:nn`. Key declarations and assignments use the original key-value parser, and generated key actions remain ordinary protected control sequences. The verified paths preserve current code constructors and existence checks, saved aliases, local restoration, defaults, nested forwarding, and typed, token-list, choice, and boolean actions. The key adapter still diagnoses the recorded assignment-hook and nonzero `globaldefs` contexts; this bounded interface does not establish support for an entire package that uses meta keys.

Short macro-heavy documents now have a baseline allowance of four million interpreter steps, so a fixed list of 2,500 key assignments can execute the original helpers. The absolute allowance remains capped at eight million steps, including credit for distinct input bytes. Cancellation is still checked every 1,024 steps, and token-allocation, stack and output limits are unchanged. This is a bounded compatibility allowance, not a claim that key execution is faster; inputs that reach the allowance can consume more CPU before stopping.

An unexpanded append to an argument-free macro can [share immutable prefixes](Tests/Fixtures/segmented-macro-append/README.md) with earlier definitions. Groups, saved meanings and active input frames retain their own values. The allocation limit counts new suffixes, copied tails and any contiguous copy required later. No macro name selects this optimization.

During conditional skipping, a validated constant replacement can advance over one fixed run of 4–64 ordinary ASCII characters in one step. The definition validator records up to 64 runs in bodies of at most 8,192 tokens. Any parameter marker (including `##`) excludes the entire body. Longer runs and observable scanner contexts retain ordinary reads. All arguments are scanned. The jump checks cancellation and the step budget, updates the source position, and reads no intermediate tokens. The [conditional skip checks](Tools/verify_branch_literals.py) compare native and Wasm outputs and require the full expected diagnostics for boundary and sustained-work stops.

Math-glue variables support construction, constants, local/global assignments, value copies, addition, subtraction, evaluation, and existence tests. Reserved register identities, allocation order, and assignment callbacks are compared with the original format. Floating-point variables also support finite scalar literal assignment and decimal conversion. Decimal rounding retains sixteen significant digits with ties-to-even, signed zero and scientific notation. The bounded interface preserves the tested current parser, setter and decimal-helper definitions, saved aliases, grouping and assignment callbacks. General arithmetic, functions, nonfinite values, tuples and configurable overflow/underflow handling remain unsupported.

Meaning-copy operations and constructors retain the original distinction between saved primitive aliases and current helper definitions. Existence predicates remain independent when another predicate is replaced. The kernel's free-name check follows the current availability predicate and message handler, including recoverable handlers and assignment callbacks.

Template type, interface and code declarations retain their argument counts, key types, unexpanded defaults and declaration order. Instances keep their saved values and use the current named template code; copying a template retains its code meaning. Assignment lists follow the tested grouping, nesting, current constructors and setters, and explicit or implicit `AssignTemplateKeys` behavior. Returned-key collection follows the original parser, relative paths, unknown-key representation and context restoration. General regex and token replacement, inherited implicit defaults, arbitrary floating-point expressions and the recorded assignment-hook adapter contexts remain explicit boundaries. These tests do not establish complete `xfrac` formula rendering.

Saved-position primitives record the location reached at physical page output, including deferred-write order, copied boxes, visible leaders, text and math material, floats, footnotes and two columns. The getters expose TeX integer coordinates and reset for each compilation job. Nonpainting position nodes are removed from public page output. The host's text scale and four physical margins also transform saved positions. The returned-output fixtures separately verify saved positions in supported custom-output material. Automatic output height, saved positions in unimplemented running-head contexts and non-default TeX magnification remain outside the verified interface.

Math-alphabet declarations distinguish independent alphabets from bindings to shared symbol fonts. The tested rebinding paths preserve existing public wrappers, update already-used independent font families and keep other shared alphabets unchanged. The unchanged `euscript[mathscr]` then `mathrsfs` package declaration sequence completes in a fixed text-only document. Applying `SetMathAlphabet` directly to a shared symbol-font alphabet remains unsupported, and this package-load test does not establish RSFS glyph rendering.

The preloaded OT1/cmtt family retains its original shape declarations and size substitutions. Physical font instances retain their hyphen-character state across aliases and selections. Italic and small-cap typewriter outlines remain an explicit unsupported boundary where the corresponding physical font is unavailable.

The supported comma-list operations and key queries are used while packages process their options. Clearing, normalization, concatenation, left/right insertion, empty tests, and simple-item removal retain the tested grouping and assignment order. Control-sequence equality uses the saved primitive meaning comparison. Removing an empty, comma-containing, fully grouped, or space-edged item remains explicitly unsupported.

Key queries distinguish literal arguments from expanded variants. Deleting a key removes that key's action, default, and validation metadata while preserving independent child keys. Generated choices and boolean children remain separately addressable, including after their parent is removed. Pending assignment callbacks and nonzero `globaldefs` remain explicit unsupported boundaries in the modeled key parser.

Package options are compared against the unmodified `l3keys2e` package, including class/local ordering, package-only processing, default values, existing unknown handlers, and rejected unknown local options. Boolean constructors and child setters use their current definitions; choice values retain their unexpanded tokens and can contain path separators. Empty-module root keys and leading-slash keys remain distinct.

Paragraph expansion supports integer value-copy assignments, minimum/maximum selection, comparisons and bounded ascending/descending iteration; string value-copy assignments; lazy boolean conjunction and disjunction; missing optional-argument predicates; and protected variable-value extraction. Numeric scanners consume control sequences that are aliases of spaces. A zero step and arithmetic overflow produce diagnostics, and long iterations remain subject to the existing execution budget. Protected value helpers may be saved, locally replaced, and restored; `exp_not:v` remains independent of the current `exp_not:V`. A replacement of `exp_not:V` retained into document hook initialization or later first-page callback registration is explicitly unsupported because the native hook adapter does not execute the original hook compiler.

The bounded expl3 error, warning, and informational interfaces stringify literal message arguments and expand the specified variants before interpolation. Errors stop compilation; warnings retain canonical message text and allow compilation to continue; informational messages retain their canonical log payload. Message redirection, terminal-width formatting, and warnings under a pending assignment callback remain outside this interface.

A fixed, unchanged article containing `\lipsum[1]` now completes with the original `lipsum` package and paragraph data. Its dedicated comparison checks all paragraph letters and classic DVI fields against the original engine, as well as input identity, auxiliary completion, and native/Wasm equality. This one document does not establish support for other paragraph ranges, sentence selection, or arbitrary package options.

Package initialization also supports quark and scan-marker creation, non-expanding comparisons and recursion delimiters, named variable constructors, immediate `use:e` expansion, and argument helpers. These operations preserve the tested assignment order, grouping, saved primitive identities, and current base definitions.

Output streams support `iow_new:N`, `iow_open:Nn`, `iow_close:N`, and their supported name/value variants. A new stream starts at the terminal destination, receives a numbered slot when opened, and returns that slot to the reusable pool when closed. Immediate output retains separate file, terminal, and log destinations. Unicode filenames, repeated opening and closing, assignment callbacks, and slot exhaustion have fixed reference tests. All file access remains inside the compiler's virtual project.

Token-list keys support local and global assignments through `N` and `c` targets. Named targets are resolved when declared, while constructors and setters use their current definitions. Pending assignment callbacks and nonzero `globaldefs` remain explicit unsupported boundaries in the modeled key parser. The immediate and expanded helpers also include `exp_last_unbraced:No` and `tl_gset:Nx`.

Package initialization also supports global integer zeroing and incrementing, creating or clearing a global token list, and setting a token list by name. Integer overflow still reports Baren's explicit arithmetic diagnostic; it is not silently wrapped.

The supported expl3 file operations resolve names inside the virtual project, maintain the current file context across nested inputs, and record loaded files. They include default `.tex` suffix lookup for package data such as `lipsum.ltd.tex`. This is a bounded implementation of TeX file lookup. It does not provide an unrestricted host filesystem or the complete Kpathsea search language. Canonically equivalent Unicode filenames with different UTF-8 spellings are explicitly rejected when they would alias a known virtual path.

The `f` argument variants expand the front of an argument until the original TeX stopping rule leaves its remaining tokens unchanged. They preserve current function and adapter lookup, saved aliases, and the distinction between predefined adapters and protection helpers captured when a new adapter is generated. Mixed `c/e/o/x/V/f` arguments use the original f continuation; a full expansion is not substituted for it. Protected `x` argument variants remain available. Captured argument parameters and group delimiters are validated before an adapter is installed. Converting a ninth argument, or generating an `f` or `x` variant under a pending assignment hook or nonzero `globaldefs`, remains explicitly unsupported. Successful small fixtures and accepted package initialization do not imply that an entire package or manuscript is supported.

The original engine accepts some assignment-prefix combinations that this prototype still rejects, including a global prefix passing through `use:e` and `relax`. Verification reports distinguish original-valid unsupported inputs from inputs rejected by both engines.

Explicit `pdfglyphtounicode` registrations are retained per compiler job in `EngineResult` and optional `PageDocument` metadata. The metadata survives page JSON and dynamic HTML output. `explicitPDFGlyphUnicodeMapping(for:texFont:)` resolves explicit font-specific overrides and suppressions without inferring missing entries. Registrations made during the supported final auxiliary-file replay survive that replay; a failed replay does not publish partial changes.

The Linux WebKitGTK bridge applies supported registrations to PDF ToUnicode maps using verified original glyph names in the Computer Modern/AMS display catalog. It preserves painted page streams, glyph programs, advances, and coordinates. Font-specific mappings take precedence, multiple-character and supplementary Unicode destinations are supported, and each used registered glyph must be found across all matching PDF font subsets. Suppression removes the selected ToUnicode entry; a PDF reader may still infer text from another font table.

The final `pdfgentounicode` value is retained as optional `pdfGenerateUnicode` metadata, with the format default of 1 omitted. Positive values enable the bounded registration bridge. Disabling all ToUnicode generation with a nonpositive value is explicitly unsupported by the WebKit backend, including documents without explicit registrations. An affected font outside the verified catalog, a path-only glyph, or a destination that is not valid UTF-16BE also produces a diagnostic. Static prerender still removes the input metadata after producing the unchanged drawing and does not apply these registrations. Saved-PDF regression tests validate post-processing separately from a fresh WebKit print operation.

The preloaded LaTeX backend callback follows document-start hook order. The standard dvips `l3backend-dvips.pro` dependency is retained in `PageDocument.dviHeaderFiles` and emitted on the first classic DVI page. Other header files and executable first-page hook operations remain unsupported.

Core font metrics and Japanese mapping data use generated, lazily decoded Base64 resources. The original source assets and their licenses remain in the source tree. Run `python3 Tools/generate_packed_resources.py --check` to verify their fixed byte identities and generated representation.

Class-based Computer Modern documents in the pdfTeX profiles use the kernel alignment templates for `tabular` and `tabular*`. Paragraph columns, nested tables, multicolumn spans, partial rules and stretchable column gaps share the primitive alignment and box code. See the [original-engine comparisons and boundaries](Tests/Fixtures/text-tabular-template/README.md).

## Build and try it

The verified development toolchain is Swift 6.4.3 on Linux. The native package and both Reader examples target macOS 15 or later. Native compilation uses Swift Package Manager and has no remote Swift package dependencies. The examples that are separate Swift packages require Swift 6.0 or later. macOS application integration and Apple WebKit printing are not covered by the Linux checks.

```sh
swift build --build-system native -c release --product baren
swift test --build-system native

.build/release/baren build Examples/minimal/main.tex -o baren-out
```

Open `baren-out/index.html` in a browser. The output directory also contains `pages.json`; the active generation is available through `baren-out/current`. Baren updates its own output directories only after all requested outputs have succeeded.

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

```json
{
  "paperWidthMM": 105,
  "paperHeightMM": 148,
  "marginsMM": { "top": 15, "right": 12.5, "bottom": 15, "left": 12.5 },
  "textScalePercent": 137
}
```

Paper dimensions and margins use millimeters; fractional margins are retained. Text scale is a whole percentage from 80 through 200. The compiler recomposes lines and pages at the requested scale and available text area, then updates page references through its normal compilation passes. This is not just a zoom of already composed pages.

If a Reader layout places glyph origins outside the physical paper, Baren returns `document.readerPaperWarnings` in Swift and Wasm and includes `readerPaperWarnings` in `pages.json`. The CLI also reports the first affected page on standard error. Each record identifies a physical page (starting at 1), role, edge and count, with the farthest origin's `runIndex` and `originIndex` (starting at 0) and physical `xSP` and `ySP`. A corner contributes to both edges. For example, narrow top and bottom margins can put running heads or page numbers off the sheet. A host can highlight the page and offer to recompile with wider margins.

This check uses the final glyph origins, including offsets and rotations. The left and top boundaries are inclusive, the right and bottom exclusive. The field is absent for ordinary compilation and when all Reader origins are inside. It cannot rule out partially clipped outlines, rules or graphics. Baren keeps the requested frame, pagination, DVI and TeX messages unchanged.

For supported native custom output routines, the Reader's text frame also anchors direct `shipout` boxes. Horizontal and vertical offset changes made after the host frame was applied remain relative movements. The compiler preserves the manuscript's offset registers and the standard output frame. Without a Reader override, direct shipout retains the TeX backend origin. The separate explicit vertical-list and clearpage empty-box paths still reject Reader direct shipout.

Omit the layout to retain the manuscript's own geometry and magnification. The host supplies one resolved logical page before booklet or N-up imposition. A fixed reader layout rejects manuscripts that change paper size during the document. Margins must leave a positive text area. The optional `compactHandout` setting shortens chapter spacing and reserves edge clearance and folio space for small handout pages.

The [reader session example](Examples/reader-session-sdk/README.md) demonstrates immutable requests, document-scoped caching, cancellation, and rejecting obsolete preview results. It is an integration example, not an installed application plugin.

## Use the Swift library

Add Baren as a local Swift package dependency and use the `BarenCore` product:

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

`BarenCore` provides the compiler, page representation, HTML renderer, auxiliary outputs, and layout options. `BarenParagraph` provides paragraph breaking and hyphenation. The [standalone SDK example](Examples/sdk-client/README.md) exercises the public API from a separate package.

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
| `bench` | Measure repeated native compilation. |
| `engines` | List available engine profiles. |
| `inspect-xdv` / `write-xdv` | Inspect or write the implemented XeTeX v7 XDV record format. |
| `shape-text` | Shape an OpenType run using the optional HarfBuzz bridge. |

The `standard`, `pdftex`, `dvi`, `ptex`, and `uptex` profiles cover different input and output rules. Use `baren engines` to inspect the default profile of each LaTeX engine. XDV inspection and writing are separate from full XeLaTeX document compilation.

For classic DVI, use `--font-profile computer-modern --emit dvi` with `--latex-engine latex`, `platex`, or `uplatex`. The native CLI writes `current/document.dvi` alongside the page JSON and HTML.

```sh
baren build main.tex --texmf /path/to/texmf --latex-engine uplatex --font-profile computer-modern --emit dvi -o output
```

Generated Classic DVI PDF links and named destinations follow the same `dvips` offset and magnification as the painted page. The [physical print check](Tools/verify_dvips_navigation.py) measures both axes and link rectangles with `dvips` and Ghostscript, including default stock. Other PostScript drivers and arbitrary input PostScript do not gain support.

Horizontal pLaTeX uses JIS codes and upLaTeX uses Unicode for the supported Japanese faces. The DVI file references the original JFMs and virtual fonts. Its viewer or driver needs matching font files and maps. Vertical writing, transformed or directly linked Japanese runs, and unverified character packets produce diagnostics.

The pdfTeX primitive `\pdffilemoddate` reads a file's modification time. Portable projects retain the queried timestamps in the optional `fileTimes` map. Each input name maps to Unix `seconds` and a signed `utcOffset` in seconds. A missing file expands to the empty string. A virtual input with no timestamp reports an error. Setting `SOURCE_DATE_EPOCH` selects UTC for disk timestamps and leaves their values intact. The browser stores uploads and edits to timed inputs in UTC. Its local TeX reference service accepts UTC timestamps only.

For documents using the direct pdfTeX graphics driver, pass `--engine-profile pdftex` to both `build` and `project`. If declaring a LaTeX engine as well, use `--latex-engine pdflatex`. The Swift API uses `BarenEngineProfile.pdfTeX`. This selects `pdfoutput=1` for macro execution and loads the distribution's `pdftex.def` when requested by the graphics package. Baren records supported quarter turns in horizontal lists and boxes in its page representation. A standalone PDF still uses the print bridge. Changing output mode, raw DVI specials, vertical graphics commands, non-orthogonal matrices, scaling and general PDF primitives remain unsupported. Omitting the profile retains the existing `standard` package selection with `pdfoutput=0`.

In the explicit pdfTeX profile, Baren recognizes the default `epstopdf` / `repstopdf` request for a project EPS file. It builds the derived PDF in memory without launching any process. The supported subset uses an integer bounding box, explicit gray or RGB ink, line widths, and filled or stroked rectangles. It requires the standard `name-eps-converted-to.pdf` naming rule and a simple relative input name. A generated image inherits its source timestamp and is private to that pass. A one-image PDF form can clip that vector drawing to a smaller viewport, including a translated image inside the box. Nested forms and mixed contents are unsupported. Image matrices can scale filled rectangles independently along the two axes. Stroked rectangles require a uniform stroke scale, including under rotation and reflection. General PostScript, arbitrary PDF imports, and shell execution are unavailable. Other stream 18 requests report an error.

The optional `--emit pdf` route prints the generated HTML through Linux WebKitGTK. It requires Python 3, PyGObject, WebKitGTK introspection bindings, `pypdf` 3.17 or later, and a display server; a headless setup can use `xvfb-run`. These components are not required for HTML or page JSON output. The `shape-text` helper requires Python 3 and a locally installed HarfBuzz library. Browser and printer output can differ, so validate the rendering path you intend to ship.

## WebAssembly

The source tree includes a WASI Preview 1 command target and a small host implementation. Install the Swift 6.4.3 WebAssembly SDK, then run:

```sh
bash Tools/build_wasm.sh
.build/release/baren project Examples/minimal/main.tex > project.json
node Tools/run_wasm.cjs project.json .build/browser/baren.wasm
```

For a project exported with a supported DVI engine and the Computer Modern font profile, `node Tools/run_wasm.cjs --dvi project.json .build/browser/baren.wasm > document.dvi` writes the binary DVI stream. In the browser, `await BarenWASI.classicDVI(module, project)` returns the same bytes as a `Uint8Array`. The default compilation still returns page data and auxiliary files.

The build script checks the Swift version and SDK identifier. `BAREN_SWIFT_SDKS_PATH` can select the SDK installation directory. A WebAssembly binary is not required for native builds and is not included in the source tree. Keep the [runtime license notices](Notices/Wasm/Sources.md) with any distributed WebAssembly executable.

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
