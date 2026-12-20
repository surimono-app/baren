import XCTest
@testable import BarenCore

final class PDFCatalogTests: XCTestCase {
    private func compile(_ setup: String, _ content: String = "X",
                         profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let text = "\\documentclass{probe}\n" + setup + "\n\\begin{document}\n" + content + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": text, "probe.cls": ""],
                                        engineProfile: profile).document
    }

    // Observed with pdfTeX 1.40.26, the pdflatex format and no shell escape.
    func testExpandedCatalogAndOpenPageSurviveShipout() throws {
        let doc = try compile(#"""
        \def\page{2}\def\mode{UseOutlines}
        \ifpdfprimitive\pdfcatalog\else\bad\fi
        \ExplSyntaxOn
        \ifpdfprimitive\tex_pdfcatalog:D\bad\fi
        \let\saved\tex_pdfcatalog:D
        \ExplSyntaxOff
        {\let\pdfcatalog\relax\saved{/PageMode/\mode}openaction goto page\page{/Fit}}
        \typeout{OBJ=\the\pdflastobj}
        """#, #"A\newpage B"#)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.documentView, DocumentView(pageMode: .useOutlines,
            destination: .init(page: 2, kind: .fit, parameters: [])))
        XCTAssertTrue(doc.messages.contains("OBJ=0"))
    }

    func testCatalogInAnUnshippedBoxStillApplies() throws {
        let doc = try compile("", #"\setbox1=\hbox{A\pdfcatalog{/PageMode/UseThumbs}openaction goto page1{/FitH null}}X"#)
        XCTAssertEqual(doc.documentView, DocumentView(pageMode: .useThumbs,
            destination: .init(page: 1, kind: .fitH, parameters: [nil])))
        XCTAssertNil(try compile(#"\pdfcatalog{}"#).documentView)
        XCTAssertNil(try compile("").documentView)
    }

    func testModeAndDestinationCanBeGivenSeparately() throws {
        let doc = try compile(#"""
        \pdfcatalog{/PageMode/UseNone}
        \pdfcatalog{} openaction goto page 1{/XYZ null null null}
        \pdfcatalog{}
        """#)
        XCTAssertEqual(doc.documentView, DocumentView(pageMode: .useNone,
            destination: .init(page: 1, kind: .xyz, parameters: [nil, nil, nil])))
    }

    func testEarlierReservationCanBeFilledByTheAfterAuxHook() throws {
        let reserved = #"\pdfobj reserveobjnum \xdef\numreserved{\the\pdflastobj}\pdfpageresources{/Pattern 1 0 R}"#
        let after = #"""
        \AddToHook{enddocument/afteraux}{%
          \immediate\pdfobj useobjnum\numreserved{<<>>}%
          \typeout{LAST=\the\pdflastobj}}
        """#
        let body = #"A\label{entry}"#
        let doc = try compile(reserved + after, body)
        XCTAssertTrue(doc.messages.contains("LAST=1"))
        XCTAssertThrowsError(try compile(reserved, body)) {
            XCTAssertTrue(String(describing: $0).contains("Unresolved PDF page resource object"), "\($0)")
        }
    }

    func testResourceNumberingBeforeAndAfterOpenAction() throws {
        let resource = #"\pdfobj reserveobjnum \pdfpageresources{/Pattern 1 0 R}"#
        let action = #"\pdfcatalog{/PageMode/UseNone}openaction goto page1{/FitV null}"#
        let write = #"\immediate\pdfobj useobjnum 1 {<<>>}"#
        let doc = try compile(resource + action + #"\typeout{OBJ=\the\pdflastobj}"# + write)
        XCTAssertTrue(doc.messages.contains("OBJ=1"))
        XCTAssertEqual(doc.documentView?.destination?.kind, .fitV)
        // The action already allocated internal objects. A fresh reservation
        // can no longer use the initial deterministic sequence.
        XCTAssertThrowsError(try compile(action + resource + write))
    }

    func testLanguageAndTitlePreferenceCombineWithOpenAction() throws {
        let doc = try compile(#"""
        \def\languagevalue{en-US}
        \pdfcatalog{/PageMode/UseOutlines}
        \pdfcatalog{/ViewerPreferences<</DisplayDocTitle true>>/Lang(\languagevalue)}
          openaction goto page1{/FitH null}
        """#)
        let expected = DocumentView(pageMode: .useOutlines, destination: .init(page: 1, kind: .fitH, parameters: [nil]),
                                    language: "en-US", displayDocTitle: true)
        XCTAssertEqual(doc.documentView, expected)
        XCTAssertEqual(try JSONDecoder().decode(DocumentView.self, from: JSONEncoder().encode(expected)), expected)
        XCTAssertThrowsError(try doc.classicDVI()) { error in
            XCTAssertTrue(String(describing: error).contains("viewer preferences"))
        }
        let language = try compile(#"\pdfcatalog{/Lang(ja)}"#)
        XCTAssertEqual(language.documentView, DocumentView(language: "ja"))
        XCTAssertThrowsError(try language.classicDVI())
        let title = try compile(#"\pdfcatalog{/ViewerPreferences << /DisplayDocTitle false >>}"#)
        XCTAssertEqual(title.documentView, DocumentView(displayDocTitle: false))
        XCTAssertThrowsError(try title.classicDVI())
        XCTAssertNil(PDFWords.read("/Lang(en)"))
    }

    func testUnsupportedCatalogLiteralsAndPreferencesAreRejected() {
        for body in [
            "/Lang()", "/Lang(a)", "/Lang(en-)", "/Lang(en_Us)", "/Lang(en US)", "/Lang(1e)",
            "/Lang((en))", "/Lang(en)/Lang(fr)", "/Lang/English", "/Lang(en)/F 1", "/PageMode(UseNone)",
            "/ViewerPreferences<</DisplayDocTitle 1>>", "/ViewerPreferences<</DisplayDocTitle True>>",
            "/ViewerPreferences<</DisplayDocTitle true/HideToolbar false>>",
            "/ViewerPreferences<</DisplayDocTitle false>>/ViewerPreferences<</DisplayDocTitle true>>"
        ] {
            XCTAssertThrowsError(try compile("\\pdfcatalog{" + body + "}"), body)
        }
        XCTAssertThrowsError(try compile(#"\pdfcatalog{/Lang(en)}\pdfcatalog{/Lang(ja)}"#))
    }

    func testCatalogDoesNotAcceptUnrepresentedContent() {
        let act = #"\pdfcatalog{}openaction "#
        let view = #"\pdfcatalog{/PageMode/UseOutlines}"#
        for payload in [
            view + view, view + #"\pdfcatalog{/PageMode/UseThumbs}"#,
            #"\pdfcatalog{/PageMode/FullScreen}"#, #"\pdfcatalog{/PageMode/UseNone /F 1}"#,
            #"\pdfcatalog{/PageMode UseNone}"#, #"\pdfcatalog{/PageMode/UseNone/}"#,
            #"\pdfcatalog{/ViewerPreferences<<>>}"#, #"\pdfcatalog{/Lang<656E>}"#,
            #"\protected\def\emptyvalue{}\pdfcatalog{\emptyvalue}"#,
            act + "goto page1{/Fit}" + act + "goto page1{/Fit}",
            act + "goto page0{/Fit}", act + "goto page2{/Fit}", act + "goto page65536{/Fit}",
            act + "goto page1{/Fit null}", act + "goto page1{/XYZ null null}",
            act + "goto page1{/XYZ null 0 null}", act + "goto page1{/FitH}",
            act + "goto page1{/FitR 0 1 2 3}", act + "goto page1{Fit}",
            act + "goto name{doc}", act + "user{<<>>}",
        ] {
            XCTAssertThrowsError(try compile(payload), payload)
        }
    }

    func testOnlyDirectProfileAcceptsCatalog() throws {
        for profile in [BarenEngineProfile.dvi, .standard, .pTeX, .upTeX] {
            let doc = try compile(#"\ExplSyntaxOn\ifdefined\tex_pdfcatalog:D\bad\fi\ExplSyntaxOff"#, profile: profile)
            XCTAssertNil(doc.documentView)
            XCTAssertThrowsError(try compile(#"\pdfcatalog{/PageMode/UseNone}"#, profile: profile))
        }
    }
}
