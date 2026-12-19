import Foundation
import XCTest
@testable import BarenCore

final class LastNodeTypeTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/last-node-type")
    }
    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }
    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let output = try Baren.compileProject(entry: "main.tex", files: [
                "main.tex": source(name),
                // The original article loader finishes with an empty
                // clearpage. Keep its observable outer-list penalty.
                "probe.cls": #"""
                \fontsize{10}{12}\selectfont
                \textwidth=345pt\columnwidth=\textwidth\linewidth=\textwidth\hsize=\textwidth
                \def\footnotesize{\@setfontsize\footnotesize{8}{9.5}}
                \footnotesep=6.65pt\skip\footins=9pt plus4pt minus2pt
                \def\footnoterule{\kern-3pt\hrule width.4\columnwidth\kern2.6pt}
                \long\def\@makefntext#1{\parindent1em\noindent\hbox to1.8em{\hss\@makefnmark}#1}
                \clearpage
                """#,
            ], fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("NODE:") }, expected.trace, name)
        }
    }

    func testInternalTypes() throws { try compare("01-internal-types.tex") }
    func testCopyConsumeAndRemoval() throws { try compare("02-internal-copy-consume.tex") }
    func testEmptyAndDetachedBoxes() throws { try compare("03-internal-lastbox.tex") }
    func testGroupAndDepthDoNotChangeNodeIdentity() throws { try compare("04-internal-group.tex") }
    func testOuterTypes() throws { try compare("05-outer-types.tex") }
    func testDiscardedTopNodesRemainObservable() throws { try compare("06-discarded-top-nodes.tex") }
    func testEmptyParagraphs() throws { try compare("07-empty-paragraphs.tex") }
    func testPageTransitions() throws { try compare("08-page-transitions.tex") }
    func testWritesAndMarksHaveDifferentTypes() throws { try compare("09-whatsits.tex") }
    func testBuildingABoxDoesNotAppendIt() throws { try compare("10-box-construction.tex") }
    func testPreviousDepthIsNotANode() throws { try compare("11-depth-and-removal.tex") }
    func testSavedAliasPrimitiveIdentityAndExpression() throws { try compare("12-alias-and-expression.tex") }
    func testWriteExpansionUsesAnEmptyList() throws { try compare("13-write-expansion.tex") }
    func testOuterUnboxingExposesOriginalTail() throws { try compare("14-outer-unbox.tex") }
    func testVerticalBoxKindSurvivesDimensionEdits() throws { try compare("15-outer-vtop-and-shift.tex") }
    func testPreambleQuery() throws { try compare("16-preamble-query.tex") }
    func testParagraphMarksFollowTheirActualLine() throws { try compare("21-paragraph-marks.tex") }
    func testOrdinaryWhatsitsStayInsideTheParagraphBox() throws { try compare("22-paragraph-whatsits.tex") }
    func testFootnoteInsertionAndFollowingParagraphTail() throws { try compare("23-footnote-tails.tex") }
    func testMarksAndInsertionsKeepTheirMigrationOrder() throws { try compare("24-migrated-node-order.tex") }
    func testEmptyParagraphMarkSurvivesDepthAndGroups() throws { try compare("25-empty-paragraph-mark.tex") }
    func testLeadingInsertionIsReplacedByFollowingBox() throws { try compare("26-leading-footnote.tex") }

    func testDelimitedHorizontalTextReportsTheActualLastNode() throws {
        // Compare the terminal node with latex/pdflatex. A ligature earlier
        // in a word cannot make its final character a ligature.
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (face, ligature) in [("cmr10", "7"), ("ecrm1000", "7"), ("ptmr8t", "7"),
                                     ("pplr8t", "7"), ("cmtt10", "0"), ("pcrr8t", "0")] {
                let input = #"""
                \font\F=\#(face) at 10pt \F
                \def\observe#1{\setbox8=\hbox{\begingroup #1\relax\endgroup
                  \ifnum\lastnodetype=7 \def\islig{yes}\else\def\islig{no}\fi
                  \edef\value{\number\lastnodetype/\islig}\typeout{PFX:\value}}}
                \observe{Ac}\observe{fi}\observe{ffi}\observe{office}\observe{fl}\observe{A1}
                X\bye
                """#
                let result = try Baren.compile(entry: "main.tex", files: ["main.tex": input],
                                               fontProfile: .computerModern, engineProfile: profile)
                let plain = "PFX:0/no", pair = ligature == "7" ? "PFX:7/yes" : plain
                XCTAssertEqual(result.messages, [plain, pair, pair, plain, pair, plain], face)
            }
        }
    }

    func testIsolatedTextFontProbeSeesTheFaceBeforeRestoration() throws {
        // Widths and types from latex and pdflatex with article.
        // Like a microtype token probe, disable automatic italic
        // correction only while building this one box. In particular the
        // final f must have neither a correction node nor its extra width.
        let source = #"""
        \documentclass{baren}\pagestyle{empty}\makeatletter
        \begin{document}
        \def\probe#1{\setbox8=\hbox{\begingroup\let\maybe@ic\relax
          #1\relax\endgroup\edef\value{\number\lastnodetype}\typeout{PFX:\value}}%
          \typeout{PFX:\number\wd8}}
        \probe{\textbf{fi}}\probe{\textbf{Op}}\probe{\textbf{ffi}}
        \probe{\textit{fi}}\probe{\textit{f}}\probe{\textrm{f}}
        X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
                "PFX:7", "PFX:418700", "PFX:0", "PFX:984855", "PFX:7", "PFX:628050",
                "PFX:7", "PFX:368456", "PFX:0", "PFX:200976", "PFX:0", "PFX:200250"
            ])
        }
    }

    func testIsolatedRunCannotReuseTheOuterFontSize() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \setbox8=\hbox{{\fontsize{7pt}{9pt}\selectfont\bfseries fi}\relax
            \count0=\lastnodetype}X\end{document}
        """#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Lastnodetype in horizontal mode"), "\($0)")
        }
    }

    func testBoxTextProbeRequiresAnIsolatedRun() throws {
        for body in [#"A\kern0pt"#, #"\hbox{fi}"#, #"A fi"#, #"{A}{fi}"#, #"\penalty0 fi"#,
                     #"{\F fi}"#, #"A\hfil"#, #"A-"#, #"{fi}\kern0pt"#, #"{fi}\penalty0"#,
                     #"{fi}\hbox{}"#, #"{fi}\hfil"#, #"{f\/}"#, #"{fi}\F"#,
                     #"{fi}\write-1{x}"#, #"{fi}\special{}"#] {
            let input = #"\font\F=cmtt10 \setbox8=\hbox{\#(body)\relax\count0=\lastnodetype}X\bye"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": input],
                                                   fontProfile: .computerModern, engineProfile: .dvi), body) {
                XCTAssertTrue(String(describing: $0).contains("Lastnodetype in horizontal mode"), "\($0)")
            }
        }
    }

    func testAssignmentEndsBoxTextBeforeReadingItsNodeType() throws {
        try compare("18-boundary-hbox.tex")
    }

    func testBoundaryKernCountsEvenWhenRoundedToZero() throws {
        for size in ["10pt", "1sp"] {
            let input = #"""
            \font\F=ecrm1000 at \#(size) \F
            \setbox8=\hbox{{''}\edef\value{\number\lastnodetype}\typeout{PFX:\value}}
            \box8\bye
            """#
            let result = try Baren.compile(entry: "main.tex", files: ["main.tex": input],
                                           fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(result.messages, ["PFX:12"])
        }
    }

    func testOtherBoxNodesCannotDisappearFromTheTail() throws {
        for body in [#"{fi}\mark{M}"#, #"{fi\noboundary}"#] {
            let input = #"\setbox8=\hbox{\#(body)\relax\count0=\lastnodetype}X\bye"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": input],
                                                   fontProfile: .computerModern, engineProfile: .dvi), body) {
                let reason = String(describing: $0)
                XCTAssertTrue(reason.contains("mark inside") || reason.contains("noboundary"), reason)
            }
        }
    }

    func testUnmodeledHorizontalAndMathListsAreDiagnosed() throws {
        for (name, reason) in [
            ("17-boundary-horizontal.tex", "Lastnodetype in horizontal or unmodeled vertical material"),
            ("19-boundary-math.tex", "Lastnodetype in math mode"),
        ] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": source(name), "probe.cls": ""], fontProfile: .computerModern)) { error in
                XCTAssertTrue(String(describing: error).contains(reason), String(describing: error))
            }
        }
    }

    func testCustomOutputBuilderQueryIsDiagnosedBeforePageOutput() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: [
                "main.tex": source("20-boundary-custom-output.tex"),
                "probe.cls": "",
            ], fontProfile: .computerModern, engineProfile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains(
                    "Lastnodetype in the custom output page builder is unsupported"),
                    String(describing: error))
            }
        }
    }
}
