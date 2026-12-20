import Foundation
import XCTest
@testable import BarenCore

final class KernelLinkTargetTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/kernel-link-target")
    }
    private func compile(_ source: String, profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\raggedbottom\pagestyle{plain}
        """#
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#),
            "probe.cls": initial,
        ], fontProfile: .computerModern, engineProfile: profile, readerLayout: reader).document
    }
    @discardableResult
    private func compare(_ name: String) throws -> PageDocument {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        XCTAssertEqual(expected.exit, 0)
        var last: PageDocument?
        for profile in [BarenEngineProfile.standard, .dvi] {
            let document = try compile(source, profile: profile)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("TARGET:") }, expected.trace, name)
            last = document
        }
        return try XCTUnwrap(last)
    }

    func testSharedTheoremCountersCreateOneKernelTargetPerHeading() throws {
        // Original latex and pdflatex, with and without an optional title.
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \newtheorem{Root}{Theorem}\newtheorem{Statement}[Root]{Result}
        \begin{document}
        \let\savedSocket\UseTaggingSocket
        \def\UseTaggingSocket#1{\typeout{SOCKET:#1}\savedSocket{#1}}
        \begin{Statement}[Main]\typeout{TARGET:\@currentcounter/\@currentlabel/\@currentHref}A\end{Statement}
        \begin{Statement}\typeout{TARGET:\@currentcounter/\@currentlabel/\@currentHref}B\end{Statement}
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, profile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TARGET:") },
                           ["TARGET:Root/1/target*.1", "TARGET:Root/2/target*.2"])
            XCTAssertEqual(doc.messages.filter { $0 == "SOCKET:recordtarget" }.count, 2)
        }
    }

    func testTheoremTargetPrecedesTheLabelSeparationGlue() throws {
        for option in ["", "[Main]"] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \newtheorem{Root}{Theorem}\newtheorem{Statement}[Root]{Result}
            \begin{document}
            \def\MakeLinkTarget#1{\pdfdest name{#1.\@currentlabel}xyz\relax}
            \labelsep=13pt
            \begin{Statement}\#(option)Text.\end{Statement}
            \end{document}
            """#
            let page = try XCTUnwrap(try compile(source, profile: .pdfTeX).pages.first)
            let target = try XCTUnwrap(page.anchors.first { $0.id == "Root.1" })
            let heading = try XCTUnwrap(page.runs.first { $0.text == "R" })
            XCTAssertEqual(heading.xSP - target.xSP, 13 * 65536)
        }
    }

    func testReservedCounterNamesAndVerticalNodeIdentity() throws { try compare("vertical-names") }
    func testNameAndCounterAssignmentsSurviveOrdinaryGroups() throws { try compare("global-name-and-counter") }
    func testHorizontalCallRestoresSpaceFactor() throws { try compare("horizontal-spacefactor") }
    func testSocketUsesTheCurrentDefinitionAndName() throws { try compare("socket-live-lookup") }
    func testNegativeGlobaldefsLocalizesNameAndCounter() throws { try compare("negative-globaldefs") }

    func testPositiveGlobaldefsRemainsExplicitThroughSavedCommandAliases() throws {
        // The command starts during the preceding assignment's lookahead;
        // an early expandable check would still observe the previous value.
        for command in [#"\MakeLinkTarget"#, #"\SavedMakeTarget"#] {
            XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}\let\SavedMakeTarget\MakeLinkTarget{\globaldefs=1"# + command + #"{table}}\end{document}"#)) {
                XCTAssertTrue(String(describing: $0).contains("MakeLinkTarget with positive globaldefs is unsupported"), String(describing: $0))
            }
        }
    }

    func testBoxCopiesDuplicateWhatsitsButDiscardedBoxesDoNotShip() throws {
        let document = try compare("copied-and-discarded-boxes")
        XCTAssertEqual(document.pages.flatMap(\.rules).filter { $0.dviEmptySpecial != nil }.count, 2)
        XCTAssertFalse(document.pages.flatMap(\.runs).contains { $0.text.contains("B") })
    }

    func testExpandedEmptyPayloadAndPrimitiveAliasRemainActualWhatsits() throws {
        let document = try compile(#"""
        \documentclass{article}\begin{document}
        \def\Empty{}\let\SavedSpecial\special
        \setbox0=\vtop{\SavedSpecial{\Empty}\hbox{A}}
        \typeout{TARGET:HEIGHT=\the\ht0/DEPTH=\the\dp0}
        \copy0\box0
        \end{document}
        """#)
        XCTAssertTrue(document.messages.contains { $0.hasPrefix("TARGET:HEIGHT=0.0pt/DEPTH=") })
        XCTAssertEqual(document.pages.flatMap(\.rules).filter { $0.dviEmptySpecial != nil }.count, 2)
    }

    func testPDFEmptySpecialKeepsItsPositionAndBoxEffects() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        \def\Empty{}\let\SavedSpecial\special
        \setbox0=\vtop{\SavedSpecial{\Empty}\hbox{A}}
        \typeout{TARGET:HEIGHT=\the\ht0/DEPTH=\the\dp0}
        \copy0\box0\hbox{B\special{}C}
        \setbox1=\hbox{\special{}D}
        \end{document}
        """#
        let pdf = try compile(source, profile: .pdfTeX)
        let dvi = try compile(source)
        XCTAssertTrue(pdf.messages.contains { $0.hasPrefix("TARGET:HEIGHT=0.0pt/DEPTH=") })
        XCTAssertEqual(pdf.pages.flatMap(\.rules).filter { $0.dviEmptySpecial != nil }.count, 3)
        XCTAssertEqual(pdf.pages.flatMap(\.runs).map(\.text), dvi.pages.flatMap(\.runs).map(\.text))
        XCTAssertEqual(pdf.pages.flatMap(\.runs).map(\.xSP), dvi.pages.flatMap(\.runs).map(\.xSP))
        XCTAssertEqual(pdf.pages.flatMap(\.runs).map(\.ySP), dvi.pages.flatMap(\.runs).map(\.ySP))
    }

    func testPDFEmptySpecialDoesNotHideMalformedOrUnsupportedOperations() {
        for (body, message) in [
            (#"\special{ }"#, "DVI specials are unsupported"),
            (#"$\special{color pop}$"#, "DVI specials are unsupported"),
            (#"\vbox{\special{color pop}}"#, "DVI specials are unsupported"),
            (#"\def\ink{red}\special{\ink}"#, "DVI specials are unsupported"),
            (#"\special\empty X"#, "opening brace"),
        ] {
            let source = #"\documentclass{article}\begin{document}"# + body + #"\end{document}"#
            XCTAssertThrowsError(try compile(source, profile: .pdfTeX)) {
                XCTAssertTrue(String(describing: $0).contains(message), "\(body): \($0)")
            }
        }
    }

    func testWhitespaceAndUnknownNonemptyPayloadsAreDiagnosed() throws {
        for body in [#"\special{ }"#, #"\special{unknown}"#, #"\setbox0=\vbox{\special{ }}"#] {
            XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}"# + body + #"X\end{document}"#))
        }
    }

    func testEmptyMathSpecialSurvivesBothProfilesWithoutAffectingSpacing() throws {
        for formula in [#"a+\special{}b"#, #"a\special{}=b"#, #"a_{x\special{}y}"#,
                        #"\frac{1\special{}}{2}"#, #"\special{}"#] {
            let source = #"\documentclass{article}\pagestyle{empty}\begin{document}A$"#
                + formula + #"$B.\end{document}"#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let plain = try compile(source.replacingOccurrences(of: #"\special{}"#, with: " "), profile: profile)
                let doc = try compile(source, profile: profile)
                XCTAssertEqual(doc.pages[0].runs.map(\.text), plain.pages[0].runs.map(\.text))
                XCTAssertEqual(doc.pages[0].runs.map(\.xSP), plain.pages[0].runs.map(\.xSP))
                XCTAssertEqual(doc.pages[0].runs.map(\.ySP), plain.pages[0].runs.map(\.ySP))
                XCTAssertEqual(doc.pages[0].rules.filter { $0.dviEmptySpecial != nil }.count, 1)
            }
        }
    }

    func testUnsupportedMathAndLeaderPositionsRejectWithoutDroppingTheNode() throws {
        let cases = [
            (#"$\special{unknown}$"#, "Unsupported math special"),
            (#"$\mathchoice{\special{unknown}}{a}{b}{c}$"#, "Unsupported math special"),
            (#"\hbox to50pt{\leaders\hbox{$\special{}X$}\hfill}"#, "inside horizontal leaders is unsupported"),
            (#"\hbox to50pt{\leaders\hbox{\special{}X}\hfill}"#, "inside horizontal leaders is unsupported"),
            (#"\hbox to50pt{\leaders\hbox{\vbox{\special{}\hbox{X}}}\hfill}"#, "inside horizontal leaders is unsupported"),
        ]
        for (body, reason) in cases {
            XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}"# + body + #"\end{document}"#)) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }

    func testNestedVerticalSpecialInRunningHeadRemainsAnExplicitBoundary() throws {
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}
        \makeatletter
        \def\ps@headings{\let\@oddfoot\@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
        \makeatother\pagestyle{headings}
        \begin{document}\markright{\vbox{\special{}}}Alpha.\end{document}
        """#], fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("An empty special in a running head is unsupported"), String(describing: $0))
        }
    }

    func testEmptySpecialKeepsItsOwnPositionAfterVerticalGlue() throws {
        let document = try compile(#"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        \setbox0=\vbox{\hbox{A}\kern7pt\special{}\kern3pt\hbox{B}}\box0
        \end{document}
        """#)
        let page = try XCTUnwrap(document.pages.first)
        let a = try XCTUnwrap(page.runs.first { $0.text == "A" })
        let marker = try XCTUnwrap(page.rules.first { $0.dviEmptySpecial != nil })
        XCTAssertEqual(marker.xSP, a.xSP)
        XCTAssertEqual(marker.ySP - a.ySP, 7 * 65_536)
        XCTAssertEqual(marker.widthSP, 0)
        XCTAssertEqual(marker.heightSP, 0)
    }

    func testBaselineGlueAfterAWhatsitKeepsItOnTheSelectedNativePage() throws {
        // Frozen original 15-special-native-columns.tex: the later legal
        // baselineskip cut keeps each trailing special after its 12pt glue.
        let document = try compile(#"""
        \documentclass{article}\pagestyle{empty}\textheight=24pt
        \begin{document}
        \special{}\hbox{A}\vskip12pt\special{}\hbox{B}\vskip12pt\special{}\hbox{C}
        \end{document}
        """#)
        XCTAssertEqual(document.pages.count, 3)
        XCTAssertEqual(document.pages.map { $0.rules.filter { $0.dviEmptySpecial != nil }.count }, [2, 1, 0])
        for (page, letter) in zip(document.pages.prefix(2), ["A", "B"]) {
            let glyph = try XCTUnwrap(page.runs.first { $0.text == letter })
            let marker = try XCTUnwrap(page.rules.last { $0.dviEmptySpecial != nil })
            XCTAssertEqual(marker.xSP, glyph.xSP)
            XCTAssertEqual(marker.ySP - glyph.ySP, 12 * 65_536)
        }
    }

    func testEmptySpecialSurvivesDocumentCodingAndDVIExport() throws {
        let document = try compile(#"\documentclass{article}\begin{document}\special{}X\end{document}"#)
        let data = try JSONEncoder().encode(document)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: data)
        XCTAssertEqual(decoded.pages.flatMap(\.rules).compactMap(\.dviEmptySpecial), [.empty])
        XCTAssertNotNil(try decoded.classicDVI().range(of: Data([242, 0, 0, 0, 0])))
        let legacy = try compile(#"\documentclass{article}\begin{document}X\end{document}"#)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self).contains("dviEmptySpecial"))
    }

    func testReaderTransformsTheEmptySpecialTogetherWithItsBox() throws {
        for percent in [80, 125, 200] {
            let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                marginsMM: .init(top: 12.25, right: 14.75, bottom: 16.125, left: 18.625), textScalePercent: percent)
            let document = try compile(#"\documentclass{article}\begin{document}\hbox{\special{}A}\end{document}"#, reader: reader)
            let page = try XCTUnwrap(document.pages.first)
            let a = try XCTUnwrap(page.runs.first { $0.text == "A" })
            let marker = try XCTUnwrap(page.rules.first { $0.dviEmptySpecial != nil })
            XCTAssertEqual(marker.xSP, a.xSP)
            XCTAssertEqual(marker.ySP, a.ySP)
        }
    }
}
