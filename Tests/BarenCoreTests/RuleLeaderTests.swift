import XCTest
@testable import BarenCore

final class RuleLeaderTests: XCTestCase {
    private func compileFixture(_ name: String) throws -> CompilationOutput {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: tests.appendingPathComponent("Fixtures/rule-leaders/\(name).tex"))
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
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

    func testQuadIsRemovableGlueInASavedBox() throws {
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\newbox\proofbox\begin{document}\setbox\proofbox=\hbox{A\quad\skip0=\lastskip\typeout{BAREN-GLUE:\the\skip0}\unskip B}\typeout{BAREN-BOX:\number\wd\proofbox}\box\proofbox\end{document}"#], fontProfile: .computerModern)
        XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-GLUE:10.00002pt", "BAREN-BOX:955736"])
    }
}
