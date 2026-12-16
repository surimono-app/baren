# How Baren typesets a document

[Build the example](../README.md#build-and-try-it) · [Swift API](../README.md#use-the-swift-library) · [Compatibility notes](CHANGELOG.md)

Start with [`Examples/minimal/main.tex`](../Examples/minimal/main.tex). It uses the bundled `baren` class, a paragraph and a fraction. Follow the text into `pages.json` before looking at the browser: by the time a renderer sees a page, Swift has already chosen the line breaks and glyph positions.

```text
Native CLI            Swift library           WASI command
    |                       |                       |
    +------------- Baren.compileProject ------------+
                            |
           +------> One pass: EngineJob + ParagraphLayout
           |                |
           +--- retry if auxiliary files change, within limits
                            |
                    CompilationOutput
                    /               \
             PageDocument       AuxiliaryOutput
              /   |   \          files, status, references
           JSON  HTML  classic DVI (supported profiles)
```

The [package manifest](../Package.swift) defines two libraries, `BarenCore` and `BarenParagraph`. The native [`baren`](../Sources/BarenCLI/main.swift) and WASI [`baren-wasm`](../Sources/BarenWasm/main.swift) commands both call the core. The branches under `PageDocument` show possible exports. The browser draws the page data itself.

## Follow one pass

Start at the `compileProject` overload that takes `ProjectInputs` in [Document.swift](../Sources/BarenCore/Document.swift). Each pass creates a fresh `EngineJob`. The steps below interact: expansion can change how the next token is read, and a page can be built while the engine is still executing commands.

| If you are tracing… | Start here |
| --- | --- |
| An input or class file | [ProjectInputs.swift](../Sources/BarenCore/ProjectInputs.swift) resolves disk or virtual inputs. [TeXSourceTree.swift](../Sources/BarenCore/TeXSourceTree.swift) looks up distribution files. For class and package options, follow `classOrPackage` in [EngineClassLoader.swift](../Sources/BarenCore/EngineClassLoader.swift). |
| A macro | [EngineTokens.swift](../Sources/BarenCore/EngineTokens.swift) defines `TeXReader`, category codes and source positions. In [Engine.swift](../Sources/BarenCore/Engine.swift), follow `runDocument` through `raw` and `expandOne`. Commands that need execution go to `execute` in [EngineExecution.swift](../Sources/BarenCore/EngineExecution.swift). |
| A font change | The engine implements part of LaTeX's New Font Selection Scheme (NFSS). Start at `selectFont` in [EngineFontSelection.swift](../Sources/BarenCore/EngineFontSelection.swift). [EngineNFSSAcquisition.swift](../Sources/BarenCore/EngineNFSSAcquisition.swift) handles supported body font requests and cache behavior. [TFM.swift](../Sources/BarenParagraph/TFM.swift) reads TeX font metrics, distinct from the outlines used for display. |
| A line break | `ParagraphLayout` in [Layout.swift](../Sources/BarenCore/Layout.swift) measures material and calls `TeXLineBreaker` in [LineBreaking.swift](../Sources/BarenParagraph/LineBreaking.swift). Look at [Hyphenation.swift](../Sources/BarenParagraph/Hyphenation.swift) for word breaks and [MathLayout.swift](../Sources/BarenCore/MathLayout.swift) for the dimensions of the example's fraction. |
| A page break | In `Layout.swift`, follow `packPage` and `shipPage`. [PageBreaking.swift](../Sources/BarenCore/PageBreaking.swift) scores candidate breaks using available stretch, shrink and penalties. [EngineOutputRoutine.swift](../Sources/BarenCore/EngineOutputRoutine.swift) handles output transitions; [EngineStandardOutputPage.swift](../Sources/BarenCore/EngineStandardOutputPage.swift) runs the supported standard page action. |

Back in `Document.swift`, `layout` can reuse a rendered document, resume a live page builder or start a new one. If references change, another pass can read files written by the previous pass. Check `output.auxiliary.status`: `singlePass`, `stable`, `cycle` and `passLimit` are distinct outcomes. A rendered page alone does not prove references converged.

## Change the paper, not the zoom

Without a Reader override the manuscript supplies the geometry. Try the [same input with an A6 frame](../README.md#reader-layout). [ReaderPageLayout.swift](../Sources/BarenCore/ReaderPageLayout.swift) converts paper, margins and text scale to a logical frame. `applyReaderPageFrame` sets the available width and height before the body is composed. The compiler breaks lines and pages with those dimensions, then `physicalDocument` maps the result back to the requested paper.

[ReaderPaperWarning.swift](../Sources/BarenCore/ReaderPaperWarning.swift) checks final glyph origins, not the full ink bounds. For a test that distinguishes reflow from scaling, see [ReaderPageLayoutTests.swift](../Tests/BarenCoreTests/ReaderPageLayoutTests.swift).

## Inspect the output

- **Page data.** `PageDocument` contains positioned runs, rules and anchors on each page. Compare `pages.json` and `current/auxiliary.json` in the CLI output directory. For a wrong page reference, see [AuxiliaryWriteConvergenceTests.swift](../Tests/BarenCoreTests/AuxiliaryWriteConvergenceTests.swift).
- **HTML and printing.** Native `Baren.html` packages the page data and display assets. The [browser worker](../Web/worker.js) calls the [WASI host](../Web/wasi-host.js); [the editor](../Web/app.js) draws the returned pages with the shared [renderer](../Sources/BarenCore/Resources/render.js). The optional CLI PDF path prints HTML through [WebKitGTK](../Sources/BarenCLI/Resources/webkit_pdf.py). Selecting the pdfTeX profile alone does not write a PDF.
- **Classic DVI.** [LaTeXEngine.swift](../Sources/BarenCore/LaTeXEngine.swift) checks the engine and font profiles. [ClassicDVI.swift](../Sources/BarenCore/ClassicDVI.swift) encodes supported page data directly, without going through HTML. [ClassicDVITests.swift](../Tests/BarenCoreTests/ClassicDVITests.swift) covers this path. XDV record tools do not imply XeLaTeX or LuaLaTeX compilation.

To investigate a regression, start with the smallest failing manuscript. Compare the affected layer against the reference engine and check both native and Wasm behavior where applicable. See [tests and prerequisites](../README.md#tests-and-resource-generation), [comparison tools](README.md) and [how to refresh the public source manifest](../Web/README.md#corresponding-source-and-licenses).
