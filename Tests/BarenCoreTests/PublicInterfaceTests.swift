import Foundation
import XCTest
import BarenCore

/// The interface described in Tools/COMPATIBILITY.md. This file imports only
/// the public module: a call that needs @testable access is not covered there.
final class PublicInterfaceTests: XCTestCase {
    private let source = ["main.tex": #"\documentclass{baren}\begin{document}AV\end{document}"#]

    /// A saved version 1 document. Do not regenerate it from current output.
    /// It must remain readable, and exporting it must return the same content.
    private let savedPages = #"{"inputs":["main.tex"],"messages":["Saved note"],"pages":[{"anchors":[{"id":"start","xSP":4736286,"ySP":5000000}],"heightSP":52101120,"rules":[{"heightSP":26214,"widthSP":655360,"xSP":4736286,"ySP":6000000}],"runs":[{"advanceSP":491521,"role":"body","sizeSP":655360,"source":{"column":38,"file":"main.tex","line":1},"text":"A","xSP":4736286,"ySP":5000000}],"widthSP":39846707}],"producer":"baren-swift","units":"sp","version":1}"#

    func testExistingFunctionReferencesKeepTheirTypes() throws {
        let pages: (String, [String: String], BarenFontProfile, BarenEngineProfile) throws -> PageDocument =
            Baren.compile(entry:files:fontProfile:engineProfile:)
        let readerPages: (String, [String: String], BarenFontProfile, BarenEngineProfile, ReaderPageLayout?) throws -> PageDocument =
            Baren.compile(entry:files:fontProfile:engineProfile:readerLayout:)
        let project: (String, [String: String], Int, BarenFontProfile, BarenEngineProfile,
                      (@Sendable (CompilationEvent) -> Void)?) throws -> CompilationOutput =
            Baren.compileProject(entry:files:maxPasses:fontProfile:engineProfile:onEvent:)
        let _: (String, URL) throws -> PageDocument = Baren.compile(entry:root:)
        let _: (String, URL, ReaderPageLayout?) throws -> PageDocument = Baren.compile(entry:root:readerLayout:)
        let _: (String, URL, Int, URL?, BarenFontProfile, BarenEngineProfile,
                (@Sendable (CompilationEvent) -> Void)?) throws -> CompilationOutput =
            Baren.compileProject(entry:root:maxPasses:texmf:fontProfile:engineProfile:onEvent:)
        let _: (String, URL, URL?, Int, BarenFontProfile, BarenEngineProfile) throws -> PortableProject =
            Baren.portableProject(entry:root:texmf:maxPasses:fontProfile:engineProfile:)
        let json: (PageDocument) throws -> Data = Baren.json(_:)
        let html: (PageDocument) throws -> String = Baren.html(_:)
        let htmlAtOrigin: (PageDocument, BarenBitmapOrigin) throws -> String = Baren.html(_:bitmapOrigin:)
        let _: (PageDocument, PSNFSSTimesPrintCatalog?) throws -> String = Baren.html(_:psnfssTimes:)

        let document = try pages("main.tex", source, .bundled, .standard)
        XCTAssertEqual(try json(readerPages("main.tex", source, .bundled, .standard, nil)), try json(document))
        XCTAssertEqual(try json(project("main.tex", source, 5, .bundled, .standard, nil).document), try json(document))
        XCTAssertEqual(try htmlAtOrigin(document, .metafont), try html(document))
    }

    func testOmittedArgumentsSelectTheDocumentedDefaults() throws {
        let brief = try Baren.compileProject(entry: "main.tex", files: source)
        let full = try Baren.compileProject(
            entry: "main.tex", files: source, maxPasses: 5, fontProfile: .bundled, engineProfile: .standard,
            readerLayout: nil, generateBibliography: false, generateIndex: false, indexStyle: nil)
        XCTAssertEqual(try Baren.json(brief.document), try Baren.json(full.document))
        XCTAssertEqual(brief.auxiliary.files, full.auxiliary.files)
        var cache = BarenCompilationCache()
        XCTAssertEqual(try Baren.json(cache.compileProject(entry: "main.tex", files: source).document),
                       try Baren.json(brief.document))
        XCTAssertFalse(cache.reusedLastCompilation)

        // The counter still changes on the fifth pass. An explicit sixth differs.
        let growing = ["main.tex": #"""
            \documentclass{baren}\makeatletter\def\saved{0}\begin{document}\noindent\saved
            \count255=\saved\relax\advance\count255 1\relax
            \immediate\write\@auxout{\string\gdef\string\saved{\the\count255}}\end{document}
            """#]
        let stopped = try Baren.compileProject(entry: "main.tex", files: growing).auxiliary
        XCTAssertEqual(stopped.status, .passLimit)
        XCTAssertEqual(stopped.passes, 5)
        XCTAssertEqual(try Baren.compileProject(entry: "main.tex", files: growing, maxPasses: 6).auxiliary.passes, 6)

        let margins = ReaderPageLayout.Margins(top: 12, right: 13, bottom: 14, left: 15)
        let layout = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148, marginsMM: margins)
        XCTAssertEqual(layout.textScalePercent, 100)
        XCTAssertFalse(layout.compactHandout)
        let saved = #"{"paperWidthMM":105,"paperHeightMM":148,"marginsMM":{"top":12,"right":13,"bottom":14,"left":15}}"#
        XCTAssertEqual(try JSONDecoder().decode(ReaderPageLayout.self, from: Data(saved.utf8)), layout)
    }

    func testStoredNamesOfSettingsAndStatesAreStable() {
        XCTAssertEqual([BarenFontProfile.bundled, .computerModern].map(\.rawValue), ["bundled", "computer-modern"])
        XCTAssertEqual([BarenEngineProfile.standard, .pdfTeX, .dvi, .pTeX, .upTeX].map(\.rawValue),
                       ["standard", "pdftex", "dvi", "ptex", "uptex"])
        XCTAssertEqual(Set(LaTeXEngine.allCases.map(\.rawValue)),
                       ["latex", "pdflatex", "platex", "uplatex", "xelatex", "lualatex"])
        XCTAssertEqual([BarenBitmapOrigin.metafont, .dvipdfmx].map(\.rawValue), ["metafont", "dvipdfmx"])
        XCTAssertEqual([AuxiliaryOutput.Status.singlePass, .stable, .passLimit, .cycle].map(\.rawValue),
                       ["singlePass", "stable", "passLimit", "cycle"])
        XCTAssertEqual([AuxiliaryToolStep.Tool.bibtex, .makeindex].map(\.rawValue), ["bibtex", "makeindex"])
        XCTAssertEqual([AuxiliaryToolStep.Action.generated, .reused, .retained].map(\.rawValue),
                       ["generated", "reused", "retained"])
        XCTAssertEqual([ReaderPaperWarning.Edge.top, .right, .bottom, .left].map(\.rawValue),
                       ["top", "right", "bottom", "left"])
        XCTAssertEqual([ExpansionInspection.Status.completed, .stopped, .failed].map(\.rawValue),
                       ["completed", "stopped", "failed"])
        XCTAssertEqual([TeXPackageCatalog.Origin.user, .bundled, .installed].map(\.rawValue),
                       ["user", "bundled", "installed"])
    }

    func testSavedVersionOnePagesReopenWithTheSameContent() throws {
        // Object order and whitespace carry no meaning. Array order does.
        func object(_ data: Data) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        }
        let document = try JSONDecoder().decode(PageDocument.self, from: Data(savedPages.utf8))
        XCTAssertEqual(document.pages.first?.runs.first?.source, SourcePoint(file: "main.tex", line: 1, column: 38))
        XCTAssertNil(document.readerPaperWarnings)
        XCTAssertEqual(try object(Baren.json(document)), try object(Data(savedPages.utf8)))
        XCTAssertFalse(try Baren.html(document).isEmpty)

        // An unknown addition does not prevent reading, but is not written back.
        let extended = savedPages.replacingOccurrences(of: #""producer":"#, with: #""laterField":true,"producer":"#)
        let reopened = try JSONDecoder().decode(PageDocument.self, from: Data(extended.utf8))
        XCTAssertEqual(try object(Baren.json(reopened)), try object(Data(savedPages.utf8)))
    }

    func testPagesWithAFaceOfALaterVersionOpenButAreNotDrawn() throws {
        func reopened(_ face: String) throws -> PageDocument {
            let pages = savedPages.replacingOccurrences(of: #""role":"body""#, with: #""fontFace":"\#(face)","role":"body""#)
            return try JSONDecoder().decode(PageDocument.self, from: Data(pages.utf8))
        }
        let known = try reopened("bold")
        XCTAssertEqual(known.pages[0].runs[0].fontFace, .bold)
        XCTAssertFalse(try Baren.html(known).isEmpty)

        // The name is kept as it was written, including text that needs an escape in JSON.
        for name in ["futureface", "", "Bold", #"a</script>"b"#] {
            let escaped = name.replacingOccurrences(of: "\"", with: "\\\"")
            let later = try reopened(escaped)
            XCTAssertEqual(later.pages[0].runs[0].fontFace, BarenFontFace(rawValue: name))
            let again = try JSONDecoder().decode(PageDocument.self, from: Baren.json(later))
            XCTAssertEqual(again.pages[0].runs[0].fontFace?.rawValue, name)
            for draw in [{ _ = try Baren.html(later) }, { _ = try later.classicDVI() }] as [() throws -> Void] {
                XCTAssertThrowsError(try draw()) {
                    XCTAssertEqual(String(describing: $0), "This version of Baren cannot draw the text face: " + name)
                }
            }
        }
        XCTAssertNil(try JSONDecoder().decode(PageDocument.self, from: Data(savedPages.utf8)).pages[0].runs[0].fontFace)
        // The public type alone is also one JSON string, with the same equality.
        let faces = [BarenFontFace.bold, BarenFontFace(rawValue: "bold"), BarenFontFace(rawValue: "futureface")]
        let names = try JSONEncoder().encode(faces)
        XCTAssertEqual(String(decoding: names, as: UTF8.self), #"["bold","bold","futureface"]"#)
        XCTAssertEqual(try JSONDecoder().decode([BarenFontFace].self, from: names), faces)
        XCTAssertEqual(Set(faces).count, 2)
        // Only the value of a known field is open. A wrong type still stops.
        XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: Data(
            savedPages.replacingOccurrences(of: #""role":"body""#, with: #""fontFace":1,"role":"body""#).utf8)))
    }

    func testCurrentPagesContainEveryRequiredVersionOneField() throws {
        func object(_ value: Any?) throws -> [String: Any] { try XCTUnwrap(value as? [String: Any]) }
        let text = #"\documentclass{baren}\begin{document}\section{T}\label{t}A\par\hrule\end{document}"#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": text])
        let document = try object(JSONSerialization.jsonObject(with: Baren.json(output.document)))
        let saved = try object(JSONSerialization.jsonObject(with: Data(savedPages.utf8)))
        XCTAssertTrue(Set(saved.keys).isSubset(of: document.keys))
        XCTAssertEqual(document["version"] as? Int, 1)
        XCTAssertEqual(document["units"] as? String, "sp")
        let page = try object((document["pages"] as? [Any])?.first)
        let savedPage = try object((saved["pages"] as? [Any])?.first)
        XCTAssertTrue(Set(savedPage.keys).isSubset(of: page.keys))
        for list in ["runs", "rules", "anchors"] {
            let fields = try object((page[list] as? [Any])?.first)
            let expected = try object((savedPage[list] as? [Any])?.first)
            XCTAssertTrue(Set(expected.keys).isSubset(of: fields.keys), list)
        }
        let auxiliary = try object(JSONSerialization.jsonObject(with: JSONEncoder().encode(output.auxiliary)))
        XCTAssertTrue(Set(["passes", "status", "files", "unresolved"]).isSubset(of: auxiliary.keys))
    }

    func testPortableProjectReadsTheOldestRequestAndWritesKnownFields() throws {
        let oldest = Data(#"{"entry":"main.tex","files":{"main.tex":"A"},"origins":{}}"#.utf8)
        var project = try JSONDecoder().decode(PortableProject.self, from: oldest)
        XCTAssertNil(project.maxPasses)
        XCTAssertNil(project.fontProfile)
        XCTAssertNil(project.engineProfile)
        project.byteFiles = ["raw.tex": Data([255])]
        project.fileTimes = ["main.tex": BarenFileTime(seconds: 0)]
        project.distributionFiles = []
        project.stockTimesMetric = Data()
        project.stockT1Metrics = [:]
        project.fontProfile = .computerModern
        project.engineProfile = .dvi
        project.latexEngine = .latex
        project.readerLayout = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                                marginsMM: .init(top: 1, right: 1, bottom: 1, left: 1))
        project.generateBibliography = true
        project.generateIndex = true
        project.indexStyle = ""
        project.maxPasses = 3
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), [
            "entry", "files", "origins", "distributionFiles", "byteFiles", "stockTimesMetric", "stockT1Metrics",
            "fileTimes", "fontProfile", "engineProfile", "latexEngine", "readerLayout", "generateBibliography",
            "generateIndex", "indexStyle", "maxPasses"
        ])
        XCTAssertEqual((fields["byteFiles"] as? [String: String])?["raw.tex"], "/w==")
    }

    func testOnlyAnExpiredBudgetThrowsTheTimeLimitError() throws {
        let endless = ["main.tex": #"\def\again{\again}\again"#]
        // An inner budget and a longer outer one report the same type.
        for outer in [nil, 60_000] {
            XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: outer) {
                try Baren.withTimeLimit(milliseconds: 1) { try Baren.compile(entry: "main.tex", files: endless) }
            }) {
                XCTAssertTrue($0 is BarenTimeLimitError)
                XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded")
                XCTAssertEqual(($0 as? BarenTimeLimitError)?.description, "Compilation time limit exceeded")
            }
        }
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 0) { 42 }) { XCTAssertFalse($0 is BarenTimeLimitError) }
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 60_000) {
            try Baren.compile(entry: "main.tex", files: ["main.tex": #"\undefinedcommand"#])
        }) { XCTAssertFalse($0 is BarenTimeLimitError) }
    }

    func testDiagnosticsKeepTheirLocationAndEncodedFields() throws {
        let files = ["main.tex": "\\documentclass{baren}\n\\begin{document}\\input{part}\\end{document}",
                     "part.tex": #"A \unknowncommand"#]
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: files)) { error in
            guard let diagnostic = error as? EngineDiagnostic else { return XCTFail("\(error)") }
            XCTAssertEqual(diagnostic.point, SourcePoint(file: "part.tex", line: 1, column: 3))
            XCTAssertTrue(diagnostic.description.hasPrefix("part.tex:1:3: " + diagnostic.reason))
            XCTAssertNil(diagnostic.missingInput)
        }
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
                                               files: ["main.tex": #"\documentclass{absent}"#])) { error in
            guard let diagnostic = error as? EngineDiagnostic else { return XCTFail("\(error)") }
            XCTAssertEqual(diagnostic.missingInput?.path, "absent.cls")
            XCTAssertEqual(diagnostic.missingInput?.projectOnly, false)
            // The structured input stays separate from the older encoding.
            let fields = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(diagnostic))) as? [String: Any]
            XCTAssertEqual(fields.map { Set($0.keys) }, ["point", "reason", "inputStack"])
        }
        let report = try TeXEngine.inspect(entry: "main.tex", files: ["main.tex": #"\unknowncommand"#]) { _ in .stop }
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["status", "inputs", "messages", "diagnostics"])
        XCTAssertEqual(fields["status"] as? String, "stopped")
    }
}
