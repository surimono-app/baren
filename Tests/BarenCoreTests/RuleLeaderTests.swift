import XCTest
@testable import BarenCore

final class RuleLeaderTests: XCTestCase {
    private func compileFixture(_ name: String) throws -> CompilationOutput {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try ArticleFixture.compactSource(at: tests.appendingPathComponent("Fixtures/rule-leaders/\(name).tex"))
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    func testRulesFillAdjustedGlueAndInheritEnclosingDimensions() throws {
        let result = try compileFixture("boxes")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-DEFAULT:6553600/447828/0", "BAREN-EXPLICIT:6553600/447828/65536"])
        XCTAssertEqual(result.document.pages.flatMap(\.rules).count, 4)
    }

    func testUnskipRemovesRuleAndItsHeightAndNegativeExtentsHaveNoInk() throws {
        let result = try compileFixture("tails")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-LAST:12.0pt", "BAREN-REMOVED:955736/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.rules).count, 2)
    }

    func testRunningRuleDimensionsFollowEditedStoredBox() throws {
        let result = try compileFixture("rebox")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-EDITED:6553600/786432/262144"])
        XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.heightSP), [16 * 65536, 16 * 65536])
    }

    func testLastboxPreservesRunningDimensionsWithoutChangingUnboxedRules() throws {
        let result = try compileFixture("lastbox")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-LASTBOX:6553600/1310720/327680"])
        XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.heightSP), [25 * 65536, 447828])
    }

    func testLastboxTracksRulesAfterTilesAndKeepsNestedBoxDimensions() throws {
        let result = try compileFixture("lastbox-nested")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-TILE-LASTBOX:6553600/1310720/327680", "BAREN-COPY-LASTBOX:6553600/983040/131072",
                        "BAREN-NESTED-LASTBOX:6553600/1310720/327680", "BAREN-RAISED-LASTBOX:6553600/786432/262144"])
        XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.heightSP), [25 * 65536, 17 * 65536, 447828, 16 * 65536])
    }

    func testDiscardedCellTailLeaderDoesNotChangeTableDimensions() throws {
        let result = try compileFixture("table-tail")
        let messages = result.document.messages.filter { $0.hasPrefix("BAREN-TABLE") }
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].split(separator: ":").last, messages[1].split(separator: ":").last)
        XCTAssertTrue(result.document.pages.flatMap(\.rules).isEmpty)
    }

    func testUnboxedLeaderDoesNotRestoreTheOriginalBoxPrefixDimensions() throws {
        let result = try compileFixture("extent-prefix")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-LEADER-RAW:491521/3276800/262144", "BAREN-LEADER-TILE:491521/447828/0",
                        "BAREN-LEADER-DIRECT:491521/447828/0"])
    }

    func testParagraphRuleLeadersAreExplicitlyRejected() throws {
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}A\leaders\hrule\hfill B\end{document}"#], fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("restricted horizontal box"))
        }
    }

    func testUnboxingRuleLeadersIntoParagraphIsExplicitlyRejected() throws {
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}\setbox0=\hbox{A\leaders\hrule\hskip10pt B}\noindent\unhbox0\end{document}"#], fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("Unpacking rule leaders into a paragraph"))
        }
    }

    func testUnboxingPreservesRuleGlueAndRemovesTileExtents() throws {
        let result = try compileFixture("unbox")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-TILE-REMOVED:955736/447828/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.rules).count, 2)
    }

    func testAlignmentRulesUseRowHeightWithoutAddingATrailingEmptyRow() throws {
        let result = try compileFixture("alignment-extents")
        XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.heightSP), Array(repeating: 23 * 65536, count: 4))
        XCTAssertTrue(result.document.pages.flatMap(\.runs).map(\.text).joined().contains("Afterthealignment."))
    }

    func testRemovedLeaderWithoutSavedExtentsKeepsTheNestedBoxIntact() throws {
        let point = SourcePoint(file: "leader.tex", line: 1, column: 1)
        let metrics = try LayoutTextMetrics(regular: EngineJob.fixedFontMetrics.get())
        var word = ParagraphWord()
        let inner = Fragment(flexGlue: TeXGlue(widthSP: 7), text: "", source: point, link: nil, size: 655_360, width: 7)
        let leader = Fragment(verticalRule: (20, 12), flexGlue: TeXGlue(widthSP: 3), text: "",
                              source: point, link: nil, size: 655_360, width: 3)
        word.fragments = [inner, leader]
        word.packedSpans[0] = .init(count: 1, height: 9, depth: 1, raw: nil, material: nil,
                                    boxHeight: 7, boxDepth: 3, shift: -2, runningRules: [:])
        word.height = 20
        word.depth = 12
        word.width = 10
        XCTAssertTrue(word.leaderPrefixExtents.isEmpty)
        XCTAssertEqual(word.trailingGlue, TeXGlue(widthSP: 3))
        try word.removeTrailingGlue(insideBox: true, using: metrics)
        XCTAssertEqual([word.width, word.height, word.depth], [7, 9, 1])
        XCTAssertEqual(word.boxNestingDepth, 1)
        XCTAssertNil(word.trailingGlue)
        try word.removeTrailingGlue(insideBox: true, using: metrics)
        XCTAssertEqual(word.fragments.count, 1)
        XCTAssertEqual(word.width, 7)
    }

    func testUnskipRestoresRaisedAndLoweredExtentsAfterRemovingSuccessiveLeaders() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}\begin{document}
        \def\measure#1{\typeout{PFX:#1=\number\wd2/\number\ht2/\number\dp2}}
        \setbox0=\hbox{\vrule width2pt height7pt depth3pt}
        \setbox1=\hbox{\copy0\leaders\hrule height12pt depth4pt\hskip8pt}
        \setbox2=\hbox{\unhcopy1\unskip}\measure{copy}
        \setbox2=\hbox{\raise2pt\copy0\leaders\hrule height12pt depth4pt\hskip8pt\unskip}\measure{raise}
        \setbox2=\hbox{\lower3pt\copy0\leaders\hrule height9pt depth8pt\hskip4pt\leaders\hrule height20pt depth4pt\hskip6pt\unskip}\measure{one}
        \setbox2=\hbox{\lower3pt\copy0\leaders\hrule height9pt depth8pt\hskip4pt\leaders\hrule height20pt depth4pt\hskip6pt\unskip\unskip}\measure{two}
        Z
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        // Width, height and depth in sp from reference LaTeX, article, 10 pt.
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:copy=131072/458752/196608", "PFX:raise=131072/589824/65536",
            "PFX:one=393216/589824/524288", "PFX:two=131072/262144/393216"
        ])
    }

    func testQuadIsRemovableGlueInASavedBox() throws {
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\newbox\proofbox\begin{document}\setbox\proofbox=\hbox{A\quad\skip0=\lastskip\typeout{BAREN-GLUE:\the\skip0}\unskip B}\typeout{BAREN-BOX:\number\wd\proofbox}\box\proofbox\end{document}"#], fontProfile: .computerModern)
        XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-GLUE:10.00002pt", "BAREN-BOX:955736"])
    }
}
