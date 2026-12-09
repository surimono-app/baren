import XCTest
@testable import BarenCore

final class NativeColumnMaterialTests: XCTestCase {
    private func capture(_ body: String, preamble: String = "") throws -> ([NativeColumnMaterial], PageDocument) {
        let source = #"\documentclass{probe}\pagestyle{empty}"# + preamble
            + #"\begin{document}"# + body + #"\end{document}"#
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt\onecolumn
        """#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                            fontProfile: .computerModern)
        try job.advanceLayoutProbe()
        var columns: [NativeColumnMaterial] = []
        job.pageProbe?.captureNativeColumnMaterial = { columns.append($0) }
        _ = try job.run("main.tex")
        return (columns, try XCTUnwrap(job.renderedDocument))
    }

    func testNaturalLinesKeepTopskipBaselineGlueAndUnpackedDepths() throws {
        let (columns, _) = try capture(#"\noindent Ag\\Bg\\Cg\\Dg\\Eg\par"#,
                                       preamble: #"\textheight=27pt"#)
        XCTAssertEqual(columns.count, 3)
        XCTAssertEqual(columns.map(\.outputPenalty), [10_000, 150, -10_000])
        for column in columns { XCTAssertTrue(column.unsupportedReasons.isEmpty) }
        let nodes = columns[0].nodes
        let lines = nodes.compactMap { if case .line(let line) = $0 { return line }; return nil }
        XCTAssertEqual(lines.count, 2)
        // Original CM10 metrics and the article's 10pt topskip/12pt baseline.
        XCTAssertEqual(lines.map(\.height), [447828, 447828])
        XCTAssertEqual(lines.map(\.depth), [127431, 127431])
        let glues = nodes.compactMap { if case .glue(let glue) = $0 { return glue }; return nil }
        XCTAssertEqual(glues.map(\.widthSP), [655360 - 447828, 786432 - 127431 - 447828])
        XCTAssertEqual(columns[0].entry.dimensions.total, 2228224)
    }

    func testCarriedMaterialReceivesOneNewTopskipAndNoOldBreakPenalty() throws {
        let (columns, _) = try capture(#"\noindent Ag\\Bg\\Cg\\Dg\\Eg\par"#,
                                       preamble: #"\textheight=27pt"#)
        for column in columns {
            let firstLine = try XCTUnwrap(column.nodes.firstIndex { if case .line = $0 { return true }; return false })
            let prefix = Array(column.nodes[..<firstLine])
            XCTAssertEqual(prefix.filter { if case .glue = $0 { return true }; return false }.count, 1)
            XCTAssertFalse(prefix.contains { if case .penalty = $0 { return true }; return false })
        }
    }

    func testMigrationKeepsMarksAfterTheirLineAndWriteInsideTheLine() throws {
        let (columns, document) = try capture(#"\noindent A\mark{FIRST}\write16{OWNED:one} B\par"#)
        let column = try XCTUnwrap(columns.first)
        let lineIndex = try XCTUnwrap(column.nodes.firstIndex { if case .line = $0 { return true }; return false })
        XCTAssertTrue(column.nodes.indices.contains(lineIndex + 1))
        if case .mark(.pageMark(.tex), _) = column.nodes[lineIndex + 1] {} else { XCTFail("The mark must migrate after its own line") }
        let lineWrites = column.nodes.compactMap { if case .line(let line) = $0 { return line.deferredOperations }; return nil }.flatMap { $0 }
        XCTAssertEqual(lineWrites.count, 1)
        XCTAssertEqual(document.messages.filter { $0 == "OWNED:one" }.count, 1)
    }

    func testOriginalStretchAndShrinkSurviveBeforeColumnPacking() throws {
        let (columns, _) = try capture(#"\noindent Ag\par\vskip3pt plus2pt minus1pt\noindent Bg\par\penalty-10000"#)
        let column = try XCTUnwrap(columns.first)
        let glue = try XCTUnwrap(column.nodes.compactMap { node -> TeXGlue? in
            if case .glue(let glue) = node, glue.widthSP == 3 * 65536 { return glue }; return nil
        }.first)
        XCTAssertEqual(glue.stretch.amountSP, 2 * 65536)
        XCTAssertEqual(glue.shrink.amountSP, 65536)
        XCTAssertEqual(glue.stretch.order, 0)
        XCTAssertEqual(glue.shrink.order, 0)
    }

    func testClearpageRetainsItsEmptyWriteBeforeTheFollowingTopskip() throws {
        let (columns, _) = try capture(#"\noindent A\par\clearpage\noindent B\par"#)
        XCTAssertEqual(columns.count, 2)
        let second = try XCTUnwrap(columns.dropFirst().first)
        let emptyWrite = try XCTUnwrap(second.nodes.firstIndex { if case .emptyWrite = $0 { return true }; return false })
        let topSkip = try XCTUnwrap(second.nodes.firstIndex { if case .glue = $0 { return true }; return false })
        XCTAssertEqual(second.nodes.filter { if case .emptyWrite = $0 { return true }; return false }.count, 1)
        XCTAssertLessThan(emptyWrite, topSkip)
    }

    func testOuterHBoxKeepsCompleteMaterial() throws {
        let (columns, _) = try capture(#"\hbox{A}\noindent B\par"#)
        let column = try XCTUnwrap(columns.first)
        XCTAssertTrue(column.unsupportedReasons.isEmpty)
        XCTAssertEqual(column.nodes.compactMap { if case .line(let line) = $0 { return line }; return nil }.count, 2)
    }

    func testUnrepresentedOuterVBoxAndStarredSpaceAreExplicitlyIncomplete() throws {
        for source in [#"\vbox{\hbox{A}}\noindent B\par"#, #"\vspace*{2pt}\noindent A\par"#] {
            let (columns, _) = try capture(source)
            XCTAssertFalse(try XCTUnwrap(columns.first).unsupportedReasons.isEmpty)
        }
    }
}
