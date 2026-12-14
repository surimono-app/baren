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

    func testCapturingStockFootnotesDoesNotTransferTheRegister() throws {
        let (columns, document) = try capture(
            #"\noindent A\insert\footins{\hbox{X\write16{NOTE=\thepage}}}\par\clearpage"#,
            preamble: #"\skip\footins=10pt \dimen\footins=100pt"#)
        let selected = try XCTUnwrap(columns.first)
        XCTAssertTrue(selected.footnotes.isEmpty)
        XCTAssertTrue(selected.hasFloatingMaterial)
        XCTAssertFalse(selected.unsupportedReasons.isEmpty)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("NOTE=") }, ["NOTE=1"])
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "AX")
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
        let glues = nodes.compactMap { if case .glue(let glue, _) = $0 { return glue }; return nil }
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
            if case .glue(let glue, _) = node, glue.widthSP == 3 * 65536 { return glue }; return nil
        }.first)
        XCTAssertEqual(glue.stretch.amountSP, 2 * 65536)
        XCTAssertEqual(glue.shrink.amountSP, 65536)
        XCTAssertEqual(glue.stretch.order, 0)
        XCTAssertEqual(glue.shrink.order, 0)
    }

    func testPairedMarksKeepTheirRealNodesAndParagraphMigrationOrder() throws {
        let (columns, document) = try capture(#"\mark{{LEFT}{FIRST}}\noindent A\mark{{LEFT}{SECOND}}\write16{PAIRED:\firstmark/\botmark} B\par"#)
        let column = try XCTUnwrap(columns.first)
        XCTAssertTrue(column.unsupportedReasons.isEmpty)
        let lineIndex = try XCTUnwrap(column.nodes.firstIndex { if case .line = $0 { return true }; return false })
        let markIndices = column.nodes.indices.filter {
            if case .mark(.pageMark(.tex), _) = column.nodes[$0] { return true }; return false
        }
        XCTAssertEqual(markIndices.count, 2)
        XCTAssertLessThan(try XCTUnwrap(markIndices.first), lineIndex)
        XCTAssertEqual(markIndices.last, lineIndex + 1)
        XCTAssertFalse(column.nodes.contains { if case .mark(.pageMark(.running), _) = $0 { return true }; return false })
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PAIRED:") }, ["PAIRED:{LEFT}{FIRST}/{LEFT}{SECOND}"])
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

    func testOuterVBoxRetainsItsActualVerticalList() throws {
        let (columns, _) = try capture(#"\vbox{\hbox{A}\kern3pt\hbox{B}}\noindent C\par"#)
        let column = try XCTUnwrap(columns.first)
        XCTAssertTrue(column.unsupportedReasons.isEmpty)
        let box = try XCTUnwrap(column.nodes.compactMap { node -> StoredHorizontalBox? in
            if case .box(let material) = node { return material.box }; return nil
        }.first)
        let list = try XCTUnwrap(box.verticalList)
        XCTAssertEqual(list.filter { if case .box = $0 { return true }; return false }.count, 2)
        XCTAssertTrue(list.contains { if case .kern(3 * 65_536) = $0 { return true }; return false })
    }

    func testCopiedBoxSnapshotsDoNotReadLaterRegisterDimensions() throws {
        let (columns, _) = try capture(#"\noindent Before\par\setbox0=\vtop{\hbox{A}\kern3pt\hbox{gq}}\copy0\ht0=16pt\dp0=4pt\wd0=70pt\copy0\setbox0=\hbox{Replaced}\noindent After\par"#)
        let material = columns.flatMap(\.nodes).compactMap { node -> StoredHorizontalBox? in
            if case .box(let material) = node { return material.box }; return nil
        }
        XCTAssertEqual(material.count, 2)
        let first = try XCTUnwrap(material.first), second = try XCTUnwrap(material.last)
        XCTAssertEqual(first.material, second.material)
        XCTAssertNotNil(first.verticalList)
        XCTAssertNotNil(second.verticalList)
        XCTAssertNotEqual(first.height, second.height)
        XCTAssertEqual(second.height, 16 * 65_536)
        XCTAssertEqual(second.depth, 4 * 65_536)
        XCTAssertEqual(second.width, 70 * 65_536)
        XCTAssertEqual(first.packedHeight, second.packedHeight)
    }

    func testStarredSpaceRestoresDepthAndIgnoresAFollowingSecondSpace() throws {
        let (_, vertical) = try capture(#"\noindent Ag\par\vspace*{8pt}\noindent C\par"#)
        let lines = vertical.pages.flatMap(\.runs)
        XCTAssertEqual(try XCTUnwrap(lines.last).ySP - XCTUnwrap(lines.first).ySP, 20 * 65536)
        let (_, plain) = try capture(#"\noindent Ag Bg\par"#)
        let (_, adjusted) = try capture(#"\noindent Ag \vspace*{8pt} Bg\par"#)
        XCTAssertEqual(try XCTUnwrap(adjusted.pages.last?.runs.last).xSP, try XCTUnwrap(plain.pages.last?.runs.last).xSP)
    }

    func testStarredSpaceMigratesAfterItsLinePreservingDescenderDepth() throws {
        let (columns, document) = try capture(#"\noindent Ag\vspace*{8pt}Bg\par\noindent C\par"#)
        let column = try XCTUnwrap(columns.first)
        XCTAssertTrue(column.unsupportedReasons.isEmpty, "\(column.unsupportedReasons)")
        let i = try XCTUnwrap(column.nodes.firstIndex { if case .line = $0 { return true }; return false })
        guard column.nodes.count > i + 4, case .box(let rule) = column.nodes[i+1],
              case .penalty(10_000) = column.nodes[i+2], case .glue(let skip, _) = column.nodes[i+3],
              case .glue(let end, _) = column.nodes[i+4] else {
            return XCTFail("Missing adjustment after the first line")
        }
        XCTAssertTrue(rule.box.hasRunningRuleWidth)
        XCTAssertEqual(rule.box.representedVerticalNodeType, 3)
        XCTAssertEqual(skip.widthSP, 8 * 65536)
        XCTAssertEqual(end, TeXGlue())
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "AgBgC")
        let first = try XCTUnwrap(runs.first).ySP
        XCTAssertTrue(runs.dropLast().allSatisfy { $0.ySP == first })
        XCTAssertEqual(try XCTUnwrap(runs.last).ySP - first, 20 * 65536)
    }

    func testStarredSpaceStaysOnTheSourceLineOfAPackedParagraph() throws {
        let (_, document) = try capture(#"\setbox4=\vbox{\hsize=50pt A\vspace*{4pt}B\par C}\noindent\box4\par"#)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABC")
        let first = try XCTUnwrap(runs.first).ySP
        XCTAssertTrue(runs.dropLast().allSatisfy { $0.ySP == first })
        XCTAssertEqual(try XCTUnwrap(runs.last).ySP - first, 16 * 65536)
    }

    func testStarredSpaceRetainsItsRulePenaltyAndGlueAtPageTop() throws {
        let (columns, document) = try capture(#"\vspace*{2pt plus1pt minus.5pt}\noindent A\par"#)
        let column = try XCTUnwrap(columns.first)
        XCTAssertTrue(column.unsupportedReasons.isEmpty, "\(column.unsupportedReasons)")
        let i = try XCTUnwrap(column.nodes.firstIndex {
            if case .box(let item) = $0 { return item.box.representedVerticalNodeType == 3 }
            return false
        })
        guard i > 0, column.nodes.count > i + 3, case .glue(let top, _) = column.nodes[i-1],
              case .box(let item) = column.nodes[i], case .penalty(10_000) = column.nodes[i+1],
              case .glue(let skip, _) = column.nodes[i+2], case .glue(let end, _) = column.nodes[i+3] else {
            return XCTFail("Incomplete starred vertical space")
        }
        XCTAssertEqual(top.widthSP, 10 * 65536)
        XCTAssertEqual(item.box.height, 0)
        XCTAssertEqual(item.box.depth, 0)
        XCTAssertTrue(item.box.hasRunningRuleWidth)
        XCTAssertEqual(skip.widthSP, 2 * 65536)
        XCTAssertEqual(skip.stretch.amountSP, 65536)
        XCTAssertEqual(skip.shrink.amountSP, 32768)
        XCTAssertEqual(end, TeXGlue())
        XCTAssertTrue(document.pages.flatMap(\.rules).isEmpty)
    }
}
