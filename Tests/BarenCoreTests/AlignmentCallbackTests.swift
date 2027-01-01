import XCTest
@testable import BarenCore

final class AlignmentCallbackTests: XCTestCase {
    private func compileFixture(_ name: String) throws -> CompilationOutput {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try ArticleFixture.compactSource(at: tests.appendingPathComponent("Fixtures/noalign-callbacks/\(name).tex"))
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    func testAfterAssignmentRunsBeforeInterrowMaterialAndRetainsGlobalChanges() throws {
        let result = try compileFixture("afterassignment")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-AFTER:7", "BAREN-AFTER:5", "BAREN-OUTER:5"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABCDEF")
    }

    func testNestedAfterGroupObservesRestoredLocalState() throws {
        let result = try compileFixture("aftergroup")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-GROUP:8", "BAREN-INNER:8", "BAREN-GROUP:4", "BAREN-OUTER:4"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABCDEF")
    }

    private let probe = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#

    func testEveryCrSharesTheFirstCellGroupAcrossNoalignAndSpan() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \def\observe{\ifcsname rowmark\endcsname\message{QA=yes}\else\message{QA=no}\fi}
        \def\create{\expandafter\consume\csname rowmark\endcsname}
        \def\consume#1{\noalign{\observe}}
        \everycr{\create}
        \setbox0=\vbox{\halign{\observe#\observe&\observe#&\observe#\cr
          \noalign{\observe}
          A\span B&C\cr
          \omit\observe D&\observe E\cr}}
        \observe
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let page = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                         fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(page.messages, ["QA=yes", "QA=yes", "QA=yes", "QA=yes", "QA=yes",
                                          "QA=no", "QA=yes", "QA=yes", "QA=no", "QA=no",
                                          "QA=yes", "QA=no"])
        }
    }

    func testFirstTokenNameExpiresAtTheRowTerminator() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \def\observe{\ifcsname rowmark\endcsname\message{QA=yes}\else\message{QA=no}\fi}
        \def\create{\expandafter\consume\csname rowmark\endcsname}
        \def\consume#1{}
        \setbox0=\vbox{\halign{\observe#\cr
          \create A\cr
          \noalign{\observe}
          B\cr}}
        \observe
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let page = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                         fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(page.messages, ["QA=yes", "QA=no", "QA=no", "QA=no"])
        }
    }

    func testRowLookaheadAndNoalignHaveDifferentDepths() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \edef\base{\number\currentgrouplevel}
        \def\level{\number\numexpr\currentgrouplevel-\base\relax}
        \def\peek{\expandafter\report\number\numexpr\currentgrouplevel-\base\relax/}
        \def\report#1/{\noalign{\message{QA=#1/\level/\number\currentgrouptype}}}
        \everycr{\peek}
        \setbox0=\vbox{\halign{\message{QA=\level/\number\currentgrouptype}#\cr A\cr B\cr}}
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let page = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                         fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(page.messages, ["QA=3/4/7", "QA=3/6", "QA=3/4/7", "QA=3/6", "QA=3/4/7"])
        }
    }

    func testNoalignRetainsPrimitiveIdentityInExpandedRowPrograms() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \typeout{NA:\ifdefined\noalign Y\else N\fi/\ifcsname noalign\endcsname Y\else N\fi}
        \let\saved\noalign
        \edef\stored{\noalign{\noexpand\typeout{NA:stored}\noexpand\kern2pt}}
        \xdef\rowcommand{\let\noalign\relax\noexpand\typeout{NA:row}}
        \typeout{NA:\ifx\saved\noalign Y\else N\fi/\meaning\saved}
        {\rowcommand\typeout{NA:local=\ifx\saved\noalign Y\else N\fi}}
        \typeout{NA:restored=\ifx\saved\noalign Y\else N\fi}
        $$\halign{#\hfil&\hfil#\cr a&b\cr\stored\saved{\typeout{NA:saved}\kern1pt} c&d\cr}$$
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": probe],
                fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("NA:") },
                           ["NA:Y/Y", #"NA:Y/\noalign"#, "NA:row", "NA:local=N", "NA:restored=Y", "NA:stored", "NA:saved"])
            XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "abcd")
        }
    }

    func testDefinedNoalignStillCannotRunOutsideRowBoundaries() throws {
        for body in [#"\noalign{\kern2pt}A"#, #"\vbox{\halign{#&#\cr a&\noalign{}b\cr}}"#] {
            let source = #"\documentclass{probe}\begin{document}\#(body)\end{document}"#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": probe],
                                                               fontProfile: .computerModern, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(#"Misplaced \noalign"#), "\(body) \($0)")
                }
            }
        }
    }

    func testPrimitiveAlignmentUsesTheSameCallbackOrder() throws {
        let result = try compileFixture("primitive")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-ASSIGNED:5", "BAREN-GROUPED:5", "BAREN-OUTER:2"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "abcd")
    }
}
