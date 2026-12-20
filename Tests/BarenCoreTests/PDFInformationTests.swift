import Foundation
import XCTest
@testable import BarenCore

final class PDFInformationTests: XCTestCase {
    private func compile(_ preamble: String, body: String = "X", profile: BarenEngineProfile = .pdfTeX,
                         reader: ReaderPageLayout? = nil, font: BarenFontProfile = .bundled) throws -> PageDocument {
        let text = "\\documentclass{probe}\n" + preamble + "\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": text, "probe.cls": ""],
                                        fontProfile: font, engineProfile: profile, readerLayout: reader).document
    }

    private let stream = #"\immediate\pdfobj stream attr {/Type /Metadata /Subtype /XML}"#
    private let catalog = #"\pdfcatalog{/Metadata \the\pdflastobj\space 0 R}"#

    func testMetadataBytePacketAndObjectReferenceSurviveOutput() throws {
        let xml = "\u{feff}<x>印刷 📎</x>\r\n   \n"
        let hex = xml.utf8.map { String(format: "%02X", Int($0)) }.joined()
        let code = stream + #"{\pdfunescapehex{"# + hex + #"}}"# + catalog
        let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                      marginsMM: .init(top: 12.25, right: 8.5, bottom: 16.25, left: 5.125))
        for frame in [nil, reader] {
            let doc = try compile(#"\pdfinfo{/Title(A)}\pdfcatalog{/Lang(en)}"# + code, reader: frame)
            XCTAssertEqual(try XCTUnwrap(doc.pdfMetadataXML).utf8.map { $0 }, Array(xml.utf8))
            XCTAssertEqual(doc.pdfInfo, ["Title": "A"])
            XCTAssertEqual(doc.documentView?.language, "en")
            let copy = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(doc))
            XCTAssertEqual(copy.pdfMetadataXML, xml)
            XCTAssertThrowsError(try copy.classicDVI()) {
                XCTAssertTrue(String(describing: $0).contains("direct PDF metadata"))
            }
        }
        let literal = "<x>é©×Àÿàßø</x>"
        let direct = try compile(stream + "{" + literal + "}" + catalog)
        XCTAssertEqual(try XCTUnwrap(direct.pdfMetadataXML).utf8.map { $0 }, Array(literal.utf8))
        XCTAssertNil(try compile("").pdfMetadataXML)
    }

    func testFinalLayerMetadataReservesAStreamOnEachPass() throws {
        for level in [0, 2] {
            let setup = #"\pdfobjcompresslevel=\#(level) \pdfcatalog{} openaction goto page 1 {/Fit}"#
            let code = stream + #"{<x>\thetotalpages</x>}\typeout{ID:\the\pdflastobj}"# + catalog
            let doc = try compile(setup + #"\AddToHook{shipout/lastpage}{"# + code + "}",
                                  body: "X", font: .computerModern)
            XCTAssertEqual(doc.pdfMetadataXML, "<x>1</x>")
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("ID:") }, [level == 0 ? "ID:3" : "ID:4"])
        }
    }

    func testFinalLayerCountsOnlyPrecedingPagesAndTheirResourceObjects() throws {
        // Original pdfTeX at 0 and 2, including the second group of six
        // page dictionaries. A font shared by the old pages is counted once.
        for level in [0, 2] {
            for (count, uncompressed) in [(2, 6), (3, 9), (7, 21), (8, 25)] {
                let body = Array(repeating: "T", count: count).joined(separator: #"\newpage "#)
                let record = stream + #"{<x>\thetotalpages</x>}\typeout{ID:\the\pdflastobj}"# + catalog
                let setup = #"\pdfobjcompresslevel=\#(level) \AddToHook{shipout/lastpage}{\#(record)}"#
                let doc = try compile(setup, body: body, font: .computerModern)
                XCTAssertEqual(doc.pages.count, count)
                XCTAssertEqual(doc.pdfMetadataXML, "<x>\(count)</x>")
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("ID:") },
                               ["ID:\(uncompressed + (level == 0 ? 0 : 1))"])
                XCTAssertThrowsError(try doc.classicDVI())
            }
        }
    }

    func testFinalMetadataUsesTheOriginalHyperrefObjectNumber() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = #"""
        \documentclass{article}
        \pdfobjcompresslevel=2
        \usepackage[bookmarks=false]{hyperref}
        \AddToHook{shipout/lastpage}{%
        \immediate\pdfobj stream attr {/Type /Metadata /Subtype /XML}{<x>Meta</x>}%
        \typeout{ID:\the\pdflastobj}%
        \pdfcatalog{/Metadata \the\pdflastobj\space 0 R}}
        \begin{document}
        \noindent T1 \hypertarget{t1}{B}\hyperlink{t1}{jump} \href{https://example.org/}{Site}
        \newpage
        \noindent T2 \hypertarget{t2}{B}\hyperlink{t1}{jump} \href{https://example.org/}{Site}
        \end{document}
        """#
        try source.write(to: root.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
        let result = try Baren.compileProject(entry: "main.tex", root: root,
            texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: .pdfTeX)
        XCTAssertEqual(result.document.pdfMetadataXML, "<x>Meta</x>")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("ID:") }, ["ID:15"])
        XCTAssertEqual(result.document.pages.map { $0.pdfLinks?.count }, [2, 2])
    }

    func testFinalMetadataIncludesDistinctEarlierPictureFontsOnly() throws {
        let record = stream + #"{<x/>}\typeout{ID:\the\pdflastobj}"# + catalog
        let setup = #"\pdfobjcompresslevel=0 \AddToHook{shipout/lastpage}{\#(record)}"#
        let background = #"\AddToHook{shipout/background}{\put(2,-6){\bfseries G}}"#
        let foreground = #"\AddToHook{shipout/foreground}{\put(1,-3){\itshape F}}"#
        for (layers, id) in [(background, 7), (foreground, 7), (background + foreground, 8)] {
            let doc = try compile(setup + layers, body: #"T\newpage T"#, font: .computerModern)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("ID:") }, ["ID:\(id)"])
        }
        let compressed = #"\pdfobjcompresslevel=2 \AddToHook{shipout/lastpage}{\#(record)}"#
        let body = Array(repeating: "T", count: 8).joined(separator: #"\newpage "#)
        let doc = try compile(compressed + background + foreground, body: body, font: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("ID:") }, ["ID:28"])
        XCTAssertThrowsError(try compile(setup, body: #"\href{https://example.org/}{A}\newpage T"#,
                                         font: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("metadata numbering after an earlier shipout"), "\($0)")
        }
        let late = #"\AddToHookNext{shipout/foreground}{\#(record)}"#
        XCTAssertThrowsError(try compile("", body: #"T\clearpage "# + late + "T", font: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("metadata numbering after an earlier shipout"), "\($0)")
        }
    }

    func testMetadataRejectsMalformedOrUnboundStreams() {
        let code = stream + "{<x/>}"
        for input in [catalog, code, code + #"\pdfcatalog{/Metadata 2 0 R}"#,
                      code + #"\pdfcatalog{/Metadata 1 1 R}"#, code + catalog + catalog,
                      code + code + catalog, stream + "{}" + catalog,
                      stream + #"{\pdfunescapehex{ff}}"# + catalog,
                      stream + #"{\pdfunescapehex{00}}"# + catalog,
                      code.replacingOccurrences(of: "/XML", with: "/XML /Other 1") + catalog] {
            XCTAssertThrowsError(try compile(input), input)
        }
        XCTAssertThrowsError(try compile("", body: #"A\clearpage "# + code + catalog + "B", font: .computerModern))
    }

    func testInformationIsExpandedOnceAndSurvivesUnusedBoxesAndPageConversion() throws {
        let setup = #"""
        \ifpdfprimitive\pdfinfo\else\bad\fi
        \def\Person{One}\let\saveinfo\pdfinfo
        \saveinfo{/TemplateVersion (2027.1)/Author(\Person)}
        \def\Person{Two}
        \pdfcatalog{/PageMode/UseNone}
        """#
        let content = #"""
        \setbox0=\hbox{\pdfinfo{/Title(A (B) C)/Creator(Baren \Person)}}
        \pdfinfo{/Keywords(left\string\040right)/Subject()}
        A\newpage B
        """#
        let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                      marginsMM: .init(top: 12.125, right: 13.375, bottom: 19.5, left: 14.875),
                                      textScalePercent: 113)
        for frame in [nil, reader] {
            let doc = try compile(setup, body: content, reader: frame)
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertEqual(doc.pdfInfo, ["TemplateVersion": "2027.1", "Author": "One", "Title": "A (B) C",
                                         "Creator": "Baren Two", "Keywords": "left right", "Subject": ""])
            XCTAssertEqual(doc.documentView?.pageMode, .useNone)
            let copy = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(doc))
            XCTAssertEqual(copy.pdfInfo, doc.pdfInfo)
            XCTAssertThrowsError(try copy.classicDVI()) {
                XCTAssertTrue(String(describing: $0).contains("PDF document information"))
            }
        }
    }

    func testDVIWarnsForEachInfoAndExpandsTheArgumentWithoutWritingPDFMetadata() throws {
        let warning = #"pdfTeX warning (\pdfinfo): not allowed in DVI mode (\pdfoutput <= 0); ignoring it"#
        let setup = #"""
        \ifpdfprimitive\pdfinfo\else\bad\fi
        \let\savedinfo\pdfinfo
        \savedinfo{/TemplateVersion (2027.1)}
        \ExplSyntaxOn
        \typeout{output=\the\tex_pdfoutput:D}
        \tex_pdfinfo:D{\csname createdbyinfo\endcsname}
        \ExplSyntaxOff
        \ifcsname createdbyinfo\endcsname\else\bad\fi
        """#
        for profile in [BarenEngineProfile.dvi, .standard] {
            // In DVI mode pdfTeX scans even text that is not a PDF dictionary.
            let doc = try compile(setup, body: #"A\pdfinfo{plain text}B"#, profile: profile, font: .computerModern)
            XCTAssertNil(doc.pdfInfo)
            XCTAssertEqual(doc.messages, [warning, "output=0", warning, warning])
            let plain = try compile("", body: "AB", profile: profile, font: .computerModern)
            XCTAssertEqual(try doc.classicDVI(), try plain.classicDVI())
            XCTAssertThrowsError(try compile(#"\pdfinfo{/Author(\unknowncontrol)}"#, profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("unknowncontrol"))
            }
            XCTAssertThrowsError(try compile(#"\pdfinfo X"#, profile: profile))
            for change in [#"\pdfoutput=1"#, #"\ExplSyntaxOn\tex_pdfoutput:D=1\ExplSyntaxOff"#] {
                XCTAssertThrowsError(try compile(change + #"\pdfinfo{/Title(A)}"#, profile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("Only DVI-mode"))
                }
            }
            XCTAssertThrowsError(try compile(#"\pdfcatalog{/PageMode/UseNone}"#, profile: profile))
        }
    }

    func testInformationStartsFreshOnEachAuxiliaryPass() throws {
        let source = #"""
        \documentclass{probe}\pdfinfo{/Title(Only once)}
        \newcounter{example}
        \begin{document}\refstepcounter{example}\label{x}Page \ref{x}.\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                              engineProfile: .pdfTeX)
        XCTAssertGreaterThan(result.auxiliary.passes, 1)
        XCTAssertEqual(result.document.pdfInfo, ["Title": "Only once"])
    }

    func testLiteralPDFStringsUseOctalBytesAndValidateUnicode() throws {
        let doc = try compile(#"\pdfinfo{/Title(\string\376\string\377\string\147\string\054)/Producer(Sample)}"#)
        XCTAssertEqual(doc.pdfInfo, ["Title": "本", "Producer": "Sample"])
        XCTAssertNil(try compile(#"\pdfinfo{}"#).pdfInfo)
        XCTAssertNil(try compile("").pdfInfo)
        for text in ["/Title(One)/Title(Two)", "/Title(unclosed", "/Title", "/Subject<FEFF>",
                     "/Creator(Who)/OpenAction(some)", "/Title[(A)]", "/Title/Name", "/Author(A)extra",
                     "/Subject(" + String(repeating:"A", count:1025) + ")", "/Subject(\\001)",
                     "/Title(\\376\\377\\330\\000)", "/Title(\\376\\377\\000)", "/Title(\\377)",
                     "/Keywords(" + String(repeating:"(", count:33) + String(repeating:")", count:33) + ")"] {
            var resources = PDFPageResources()
            XCTAssertThrowsError(try resources.addInformation(text), text)
            XCTAssertTrue(resources.information.isEmpty)
        }
        XCTAssertThrowsError(try compile(#"\pdfinfo{/Title(A)}\pdfinfo{/Title(B)}"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate PDF document information"))
        }
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            XCTAssertThrowsError(try compile(#"\pdfinfo{/Title(A)}"#, profile: profile))
        }
    }
}
