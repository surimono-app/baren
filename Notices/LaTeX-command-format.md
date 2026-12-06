# LaTeX command and format definitions

Baren ports selected command and format definitions from LaTeX base and l3kernel. The LaTeX base copyright statement is Copyright (C) 1993–2025 The LaTeX Project and any individual authors listed elsewhere in the original file. The LaTeX3 definitions are copyright The LaTeX Project. **Definitions ported from these works retain the LaTeX Project Public License 1.3c or later.** Baren's MIT license does not replace their license.

Baren maintains the modified definitions and is the contact for changes and bug reports. They are embedded under Baren-specific Swift filenames, with host primitives connected to Baren's compiler and layout implementation. These are not replacement files distributed under the original LaTeX filenames.

## Complete original sources

- LaTeX2e 2024-11-01 patch level 2: [referenced source release](https://github.com/latex3/latex2e/tree/release-2024-11-01-PL2/base) and [complete distribution](https://ctan.org/pkg/latex-base).
- l3kernel 2025-01-18: [referenced source release](https://github.com/latex3/latex3/tree/2025-01-18/l3kernel) and [complete distribution](https://ctan.org/pkg/l3kernel).
- [LPPL 1.3c](https://www.latex-project.org/lppl/lppl-1-3c/) and [retained license text](LPPL-1.3c.tex).

The original backend used as a test input is separately documented in [LaTeX3/README.md](LaTeX3/README.md), with its complete original source snapshot.

## LaTeX base ports and adaptations

The following mappings identify the source and scope of the ported definitions. A file can also contain independent Baren code; the LPPL statement applies to its LaTeX-derived portions.

| Baren implementation | Original definitions and adaptation |
| --- | --- |
| `EngineKernelCommands.swift` | `ltdefns.dtx` command-definition helpers; `ltlist.dtx` item labels, list state, and counters; `ltfssbas.dtx` unit stripping and emphasis defaults; `ltcntrl.dtx` numeric and dimension loops; `ltboxes.dtx` paragraph boxes, raised boxes, frames, and minipages; `ltplain.dtx` null boxes and interline suppression; `ltmath.dtx`, `ltlogos.dtx`, and `ltspace.dtx` spacing and logos. Definitions are embedded as format token lists and call the corresponding Baren operations. |
| `EngineFloatRegisters.swift`, `EngineLanguageAllocation.swift` | `ltalloc.dtx` extended register allocation. The port preserves the original assignment sequence and allocation limits, embedded as Swift raw strings. |
| `EngineConditionals.swift` | `ltpage.dtx` standard page styles; `ltsect.dtx` author separation; `ltlist.dtx` list state; `ltthm.dtx` theorem counters; `lterror.dtx` and `ltfiles.dtx` warnings, notices, and `typeout`; `ltplain.dtx` slash; `ltdefns.dtx` protected command conversion. |
| `EngineConditionals.swift` document metadata | `ltmeta.dtx` pre-activation `IfDocumentMetadataTF`. Original copyright for this portion is Copyright (C) 2021–2025 Frank Mittelbach, The LaTeX Project. |
| `EngineCenter.swift`, `TextTabular.swift` | `lttab.dtx` standard column templates, boxes, and rules, connected to Swift layout; `ltmiscen.dtx` centered line breaking. |
| `MathLayout.swift`, `MathCM.swift` | `fontmath.ltx` standard mathematical sizes and the corresponding `ltfssbas.dtx`, `ltfsstrc.dtx`, and font-definition declarations. |
| `EngineIndex.swift` | `ltidxglo.dtx` and `ltspace.dtx` index input and margin behavior. |
| `EngineBibliography.swift` | `ltbibl.dtx` citation and bibliography commands. |
| `EngineNFSSUpdate.swift` and NFSS font-size integration | `ltfsstrc.dtx` definitions of `set@fontsize` and one-time `size@update`, connected to Baren's font-selection state; `ltfssbas.dtx` size-change warnings in mathematics. |
| `CorkText.swift` | `t1enc.def`, generated from `ltoutenc.dtx`, supplies the T1 text declarations. The separately derived EC encoding-vector data retains the EC terms. |
| `EngineDeclaredTextFonts.swift` | `ltfntcmd.dtx` definition of `DeclareTextFontCommand`, adapted to Baren's font and italic-correction operations. |
| `EngineFontEncoding.swift` | `ltfssbas.dtx` definition of `@@enc@update` and `ltoutenc.dtx` definition of `@current@cmd`, embedded in Baren's encoding state. |
| `EngineNFSSFormat.swift` | `ltfssbas.dtx` font-substitution definitions and `ltoutenc.dtx` composite-character declarations. The preloaded OT1/cmtt family and its nine shape declarations follow `fonttext.ltx` and the original `ot1cmtt.fd`, including size substitutions and the family hyphen-character setting. Document-entry integration retains the font reset in NFSS initialization and the later `ltfsstrc.dtx` `process@table` default-field assignments. |
| `EngineFixedFonts.swift` | `ltfssbas.dtx` definition of `DeclareFixedFont`, adapted to captured Baren font-selection state. |
| `OT1TextAccent.swift` and font commands | `ot1enc.def`, generated from `ltoutenc.dtx`, supplies character slots and composite rules. Baren combines them using the selected TFM width, height, x-height, and slant. `ltfntcmd.dtx` supplies the surrounding italic-correction behavior for emphasis, italic, and slanted text. |
| `EngineStandardClasses.swift` | `ltcntrl.dtx`, `ltdefns.dtx`, `ltfssbas.dtx`, `lttab.dtx`, and `lttagging.dtx` token iteration, string search, definition checks, table rules, and untagged-format socket definitions; `ltboxes.dtx` line-alignment macros. |
| `EngineStockVerbatim.swift` | `ltplain.dtx` and `ltmiscen.dtx` category-code changes, delimiters, line and space behavior, and verbatim environments. The standard `obeyspaces` command retains its original active-space assignments and robust-wrapper conversion. Baren selects a language without patterns to disable hyphenation and allocates the visible-space helper box on first use. |
| `EngineIncludes.swift` and file/release handling | `ltfiles.dtx`, `ltclass.dtx`, and the UNIX definitions in `ltstart.dtx` for checkpoints, filename parsing, and the preamble file list; `ltvers.dtx` for release-date branches. |
| `EngineFileContents.swift` | `ltclass.dtx` filecontents definitions, adapted to Baren's job-local virtual filesystem. |
| `EngineOutputRoutine.swift` | `ltoutput.dtx` standard output definitions and initial float-page conditions. |
| `EngineFloats.swift` | `ltfloat.dtx` float-placement definitions and author-footnote struts; see also [LaTeX-float-format.md](LaTeX-float-format.md). |
| `EngineSockets.swift` and hook, socket, option, and accent interfaces | `lthooks.dtx`, `ltsockets.dtx`, `ltclass.dtx`, and `ltoutenc.dtx`. Ported socket and reference-counter macros retain the LPPL; Baren supplies Swift ordering and scope handling. Option handlers include the original `ds@...` and `default@ds` definitions. |
| `EngineCounters.swift` | Counter registration, reset-list expansion, and page-counter registration are compared with `ltcounts.dtx` and `ltdefns.dtx`. |
| `EngineVerticalBoxes.swift` | Centering inside a saved vertical box follows `ltmiscen.dtx` and invokes the list operations derived from `ltlist.dtx`. |
| `EngineRunningMarks.swift` | `ltpage.dtx` paired running marks, `markboth`, `markright`, `leftmark`, `rightmark`, and helpers. The port uses Baren's classic class-0 pair; it does not add the modern kernel's independent extra mark classes. |
| `EnginePicture.swift` | `ltpictur.dtx` and `ltboxes.dtx`, adapted for coordinates and rectangular boxes. Unsupported curves report diagnostics. |

The unchanged `vline` macro from the referenced `latex.ltx` is also supplied for the original colortbl wrapper; it scans `arrayrulewidth` when invoked. Ported file-existence branches follow `ltfiles.dtx`. Baren's own dvips color interpretation supplies sRGB values to its SVG and PDF output paths.

## LaTeX3 ports and adaptations

`EngineExplSyntax.swift` implements expl3 lexical-mode switching and embeds expansion helpers derived from `l3basics.dtx` and `l3expan.dtx`. Its dimension assignment and comparison definitions derive from `l3skip.dtx`; local and global rescanning follows `l3tl.dtx` category-code behavior.

The format definitions in `EngineExplSyntax.swift` and `EngineExplVariants.swift` include string operations, expansion, conditionals, token lists, comma lists, sequences, and property lists derived from `l3str.dtx`, `l3expan.dtx`, `l3basics.dtx`, `l3prg.dtx`, `l3tl.dtx`, `l3clist.dtx`, `l3seq.dtx`, and `l3prop.dtx`. `EngineExplSequences.swift` and `EngineExplProperties.swift` read and write the corresponding token representations.

Package and format date comparisons, key forwarding, declaration-time initial values, and inverted booleans follow `l3file.dtx` and `l3keys.dtx`. String-variable existence checks follow `l3str.dtx`. `ProvidesExplPackage`, `ProvidesExplClass`, `ProvidesExplFile`, and helpers derive from `expl3.dtx`.

The output-route selection and dependency-date checks in `EngineExplSyntax.swift` and `EngineExplBackend.swift` follow `l3sys.dtx` and `l3file.dtx`. `Npe`, `Npx`, `cpe`, and `cpx` function definitions are compared with `l3basics.dtx`. Baren's default dependency-mismatch diagnostic is adapted to avoid invoking an external command.

`EngineExplIO.swift` adapts the stream allocation, opening, closing, and immediate terminal and log output definitions from `l3file.dtx`, sequence membership from `l3seq.dtx`, and flat property removal from `l3prop.dtx`. The public helpers remain ordinary TeX macros, including the temporary `newlinechar` assignment and restoration. Their integer constants and reserved streams follow the fixed reference format. Baren implements filename expansion with its own token scanner and retains its virtual filesystem access limits. Linked property removal reports an unsupported-operation diagnostic.

`EngineExplQuark.swift` adapts quark creation and comparison, recursion delimiters, and scan-marker registration from `l3quark.dtx`, `l3basics.dtx`, and `l3tl.dtx`. The definitions retain ordinary TeX assignments and token delimiters. Duplicate scan-marker diagnostics use Baren's error reporting. These adaptations retain LPPL 1.3c or later.

`EngineExplVariables.swift` supplies the named constructor variants from `l3tl.dtx`, `l3str.dtx`, `l3clist.dtx`, `l3seq.dtx`, `l3prop.dtx`, `l3bool.dtx`, `l3int.dtx`, `l3skip.dtx`, and `l3box.dtx`. It also adapts global integer initialization, token-list creation or clearing, and named assignment from `l3int.dtx` and `l3tl.dtx`. The comma-list constructor retains the upstream token-list alias. These adaptations also retain LPPL 1.3c or later.

`EngineExplMuSkip.swift` adapts the math-glue constructors, constants, assignment, arithmetic, existence, and value helpers from `l3skip.dtx`. The `muskip_new:N` wrapper in `EngineExplVariables.swift` resolves the current checker and allocator. `EngineMathFormat.swift` initializes the original reserved math-glue register identities and embeds the `newmuskip` allocation wrapper from `ltalloc.dtx`, using the shared `e@alloc` implementation. These adapted definitions retain LPPL 1.3c or later.

`EngineExplExpansion.swift` adapts immediate expansion, argument selection or removal, final-argument expansion, and the expanded global token-list setter from `l3basics.dtx`, `l3expan.dtx`, and `l3tl.dtx`. The global token-list base setter retains the saved kernel primitives. Left sequence insertion and access in `EngineExplSequences.swift` preserve the primitive assignment order from `l3seq.dtx`, including the points at which assignment callbacks can observe stream allocation and release. These adaptations retain LPPL 1.3c or later.

`EngineExplFiles.swift` adapts file-name queries, input, current-file stacks, and file-list recording from `l3file.dtx`. Baren supplies its own bounded virtual file lookup and parsing operations. These adapted macro definitions retain LPPL 1.3c or later. Token-list key actions in `EngineKeys.swift` are Baren's implementation of the corresponding `l3keys.dtx` property behavior and are compared with unmodified upstream fixtures.

`EngineExplClist.swift` and `EngineExplClistMutation.swift` adapt comma-list clearing, assignment, concatenation, insertion, empty tests, and the simple-item removal path from `l3clist.dtx` and `l3tl.dtx`. Baren supplies bounded token normalization and item-wrapping operations. `EngineExplEquality.swift` adapts control-sequence meaning comparisons from `l3basics.dtx`; the shared conditional return definitions in `EngineExplSyntax.swift` follow `l3prg.dtx`. `EngineExplKeyQueries.swift` adapts the conditional wrappers from `l3keys.dtx` and `l3prg.dtx`, using Baren's key lookup implementation. These adapted definitions retain LPPL 1.3c or later.

`EngineExplMessages.swift` and `EngineExplWarnings.swift` adapt error/warning argument preparation and message-catalog lookup from `l3msg.dtx`. Errors use Baren's diagnostic mechanism; warnings use its bounded transcript. Terminal wrapping and message redirection are outside the implemented interface. The adapted definitions retain LPPL 1.3c or later.

`EngineExplMessageInfo.swift` applies the same bounded argument preparation and catalog lookup to information messages, using the virtual log stream. `EngineExplKeyValueParser.swift` ports the original expandable key-value parser from `l3keys.dtx`, including active and ordinary comma/equals delimiters, callback protection, blank-key policy, and recoverable error callbacks. Default expandable errors use Baren diagnostics; unrelated expandable message errors remain unsupported. These definitions retain LPPL 1.3c or later.

`EngineExplMetaKeys.swift` adapts meta-key code construction, precompilation dispatch, choice construction and lookup, declaration-time initialization, and key-code execution from `l3keys.dtx`, the protected named setter from `l3basics.dtx`, the string empty-test alias from `l3str.dtx`, scratch-list initialization from `l3clist.dtx`, local integer zeroing and increment from `l3int.dtx`, and the active-character category setter from `l3token.dtx`. These definitions are compared with l3kernel 2025-01-18, `expl3-code.tex` SHA-256 `7e765c50730451ddf9f1d4dec8a167ba6a3af567325caacb6a74cde3e1e1cab7`, and retain LPPL 1.3c or later. Baren-specific bridges connect the original token execution to its independently implemented key metadata and validation. The typed and token-list action adapters retain their tested constructor and setter ordering.

`EngineTemplateDeclarations.swift` ports type and interface declarations, literal defaults, and metadata storage from `lttemplates.dtx` in the pinned LaTeX base format. Its supporting flat property operations and sequence mapping retain definitions from `l3prop.dtx` and `l3seq.dtx`. `EngineTemplateParserSupport.swift` retains the original `l3clist.dtx` membership and function-map paths. `EngineExplIntegerChainComparison.swift` retains the `l3int.dtx` chained comparison path used by type arity validation. The low-level token replacement adapter supports only template colon normalization and diagnoses other searches or a pending assignment callback. These adapted definitions retain LPPL 1.3c or later; `EngineTemplateProperties.swift` supplies Baren's flat-list boundary check.

`EngineTemplateCode.swift` and `EngineTemplateInstances.swift` retain the code-binding, assignment-list, instance and copy definitions from `lttemplates.dtx`. `EngineTemplateRuntimeSupport.swift` adapts supporting definitions from `lttemplates.dtx`, `l3basics.dtx`, `l3expan.dtx`, `l3int.dtx`, `l3dim.dtx`, `l3skip.dtx`, `l3clist.dtx`, `l3prop.dtx` and `l3tl.dtx`. `EngineTemplateKeyApplication.swift` adapts returned-key collection and context helpers from `l3keys.dtx` and `SetTemplateKeys` from `lttemplates.dtx`. These TeX definitions retain LPPL 1.3c or later. The bounded literal-pattern check, token validation, key registry and native action adapter are independent Baren code under MIT.

The math-alphabet declaration adapters in `EngineSymbolFonts.swift` follow the private-name checks, independent/shared font distinction and rebinding behavior of `DeclareMathAlphabet`, `SetMathAlphabet` and `DeclareSymbolFontAlphabet` in the pinned LaTeX base `ltfssdcl.dtx` definitions. LaTeX-derived behavior and definitions retain LPPL 1.3c or later; the native family-cache integration and page renderer are independent Baren code.

`EngineExplCSFree.swift` adapts control-sequence availability predicates from `l3basics.dtx`, including the portable name-query branch that does not create missing names. `EngineExplIntegerAssignment.swift` adapts local and global integer value-copy assignments from `l3int.dtx`. These definitions retain LPPL 1.3c or later.

`EngineExplCSFreeCheck.swift` adapts the checked-construction helper from `l3basics.dtx`, token formatting aliases from `l3token.dtx`, and the corresponding message from `l3msg.dtx`. The helper preserves current predicate and message-handler calls; the default message text follows Baren's established diagnostic wording. These definitions retain LPPL 1.3c or later.

`EngineExplExistence.swift` adapts the independent existence predicates and their optimized branch continuations from `l3basics.dtx` and `l3prg.dtx`. The portable named-query path preserves absent names and the original captured aliases. These definitions retain LPPL 1.3c or later.

`EngineExplMeaningCopy.swift` adapts local, global, and new control-sequence meaning copies from `l3basics.dtx`. Global and new copies retain their calls to the current local setter, while the primitive assignment and global-prefix aliases keep their saved identities. These definitions retain LPPL 1.3c or later.

`EngineExplFloatingPointStorage.swift` adapts floating-point token constants, constructors, value copies, zeroing, and existence aliases from `l3fp-basics.dtx`, `l3fp-assign.dtx`, and `l3fp-logic.dtx`. The original representation and misuse delimiters are preserved. The storage definitions retain token identities independently of the bounded finite-literal evaluator. These definitions retain LPPL 1.3c or later.

`EngineExplFExpansion.swift` and the f path in `EngineExplVariants.swift` adapt the argument-adapter generator from `l3basics.dtx` and the predefined adapters and argument-protection helpers from `l3expan.dtx`, using l3kernel 2025-01-18 with `expl3-code.tex` SHA-256 `7e765c50730451ddf9f1d4dec8a167ba6a3af567325caacb6a74cde3e1e1cab7`. These adaptations retain LPPL 1.3c or later. Front expansion reuses the original protected continuation already installed by the floating-point literal fragment. New adapters retain one expansion of the current protection helper at generation, while their function, continuation, and primitive-name tokens remain subject to the original lookup rules. Ninth-argument conversion and generation under a pending assignment callback or nonzero `globaldefs` remain explicit boundaries.

`EngineExplFloatingPointLiterals.swift` adapts floating-point assignment and decimal-reader wrappers from `l3fp-assign.dtx` and `l3fp-convert.dtx`, token-list constant construction from `l3tl.dtx`, and the protected f-expansion continuation from `l3expan.dtx`. Those TeX definitions retain LPPL 1.3c or later. The bounded decimal literal parser, sixteen-digit decimal rounding and finite-value formatting are independent Baren code under MIT. General floating-point arithmetic, functions, nonfinite values, tuples and configurable overflow/underflow handling are not implemented. The token-list string value variant in `EngineExplSyntax.swift` uses the original variant-generation path from `l3tl.dtx`.

`EngineExplStringAssignment.swift` adapts string/token-list equality assignments from `l3str.dtx` and `l3tl.dtx`. `EngineExplIntegerFunctions.swift` adapts integer comparisons, extrema and iteration from `l3int.dtx`, with break helpers from `l3prg.dtx`. `EngineExplBoolLazy.swift` adapts boolean conditionals and lazy operations from `l3prg.dtx`. `EngineExplProtectedValues.swift` adapts protected variable-value extraction from `l3expan.dtx`, using Baren's register-aware value reader. `EngineExplKeyProperties.swift` adapts boolean existence aliases and legacy setters from `l3prg.dtx` and `l3legacy.dtx`. These adapted definitions retain LPPL 1.3c or later. The token-identity implementation in `EngineExplNoValue.swift` is independent Baren code compared with the upstream missing-argument predicate.

The initial backend callback and its document-entry ordering follow `ltexpl.dtx` and `ltfiles.dtx` in the pinned LaTeX base format. Baren's first-page handling retains the standard `l3backend-dvips.pro` dependency as DVI metadata and emits it on the first classic DVI page. It does not execute arbitrary PostScript header files.

All definitions ported from these LaTeX3 sources retain LPPL 1.3c or later. Baren maintains the adaptations.

## pLaTeX-derived portions

The `reDeclareMathAlphabet` definition and helpers in `EngineJapaneseClass.swift` derive from the Japanese TeX Development Community's `plcore.ltx`, generated from `plcore.dtx`. Baren selects Japanese and Latin mathematical families separately through `jfam` and `fam`. Japanese encodings and fixed-font selection also refer to `plcore.ltx`. These portions retain the upstream pLaTeX terms described in [pLaTeX-footnotes.txt](pLaTeX-footnotes.txt), rather than being relicensed under MIT or the LaTeX3 notice above.
