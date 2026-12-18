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
