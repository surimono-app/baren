import XCTest
@testable import BarenCore

final class NativeColumnMaterialTests: XCTestCase {
    private static let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt\onecolumn
    """#

    private func capture(_ body: String, preamble: String = "",
                         product: EngineJob.OutputProduct = .events,
                         inspect: ((EngineResult) throws -> Void)? = nil) throws -> ([NativeColumnMaterial], PageDocument) {
        let source = #"\documentclass{probe}\pagestyle{empty}"# + preamble
            + #"\begin{document}"# + body + #"\end{document}"#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source, "probe.cls": Self.initial]),
                            fontProfile: .computerModern, outputProduct: product)
        try job.advanceLayoutProbe()
        var columns: [NativeColumnMaterial] = []
        job.pageProbe?.captureNativeColumnMaterial = { columns.append($0) }
        let result = try job.run("main.tex")
        try inspect?(result)
        return (columns, try XCTUnwrap(job.renderedDocument))
    }

    func testCapturedMarginsTransferWritesWhileWaitingRegistersStayWithTheirPage() throws {
        let setup = #"""
        \makeatletter
        \textheight=96pt\newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        let waiting = #"\begin{figure}[t]\noindent P\rule{2pt}{85pt}\label{later}\write16{FL=P/\thepage}\end{figure}"#
        let top = #"\begin{figure}[t]\noindent T\label{top}\write16{FL=T/\thepage}\end{figure}"#
        let helper = #"\let\original\@makecol\def\@makecol{\original}"#
        let custom = #"\edef\savedOutput{\the\output}\output{\savedOutput}"#

        for (program, first) in [(helper, top), (custom, "")] {
            let body = #"\noindent A\par"# + first + waiting + #"\noindent B\par\clearpage"#
            let (columns, document) = try capture(body, preamble: setup + program)
            let column = try XCTUnwrap(columns.first)
            XCTAssertEqual(column.waitingDestinations, ["later"])
            let measurement = column.layouts.measurement
            XCTAssertEqual(measurement.outputColumnDimensions.height, 4_000 * 65_536)
            XCTAssertEqual(measurement.pageNumber, column.entry.number)
            XCTAssertNil(measurement.captureNativeColumnMaterial)
            XCTAssertNil(measurement.applyNativeCustomOutput)
            XCTAssertNil(measurement.applyNativeColumnOutput)
            let pending = column.waitingFloats.flatMap(\.operations)
            // Each box contains the label's auxiliary write and a stream write.
            XCTAssertEqual(pending.count, 2)
            XCTAssertTrue(Set(column.deferredOperations).isDisjoint(with: pending))
            if first.isEmpty {
                XCTAssertNil(column.floatQueues)
                XCTAssertTrue(column.marginDestinations.isEmpty)
                let frame = try XCTUnwrap(column.layouts.standardFrame).wrappedValue
                XCTAssertEqual(frame.outputColumnDimensions.height, 96 * 65_536)
                XCTAssertEqual(frame.pageNumber, measurement.pageNumber)
                XCTAssertNil(frame.captureNativeColumnMaterial)
                XCTAssertNil(frame.applyNativeCustomOutput)
                XCTAssertNil(frame.applyNativeColumnOutput)
            } else {
                XCTAssertNil(column.layouts.standardFrame)
                XCTAssertEqual(column.marginDestinations, ["top"])
                let margins = try XCTUnwrap(column.floatQueues)
                let writes = margins.top.flatMap(\.operations)
                XCTAssertEqual(writes.count, 2)
                XCTAssertEqual(column.deferredOperations, writes)
                XCTAssertTrue(margins.deferred.isEmpty)
            }
            XCTAssertEqual(document.pages.map { $0.anchors.map(\.id) }, [first.isEmpty ? [] : ["top"], ["later"]])
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("FL=") },
                           first.isEmpty ? ["FL=P/2"] : ["FL=T/1", "FL=P/2"])
        }
    }

    func testHelperProbeCanStopAShipoutBeforeCustomOutputTakesPriority() throws {
        struct Stop: Error {}
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \makeatletter\let\oldcol\@makecol\def\@makecol{\oldcol}\makeatother
        \edef\savedOutput{\the\output}\output{\savedOutput}
        \begin{document}A\par\penalty-10000\relax B\end{document}
        """#
        for stopAtProbe in [true, false] {
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source, "probe.cls": Self.initial]),
                                fontProfile: .computerModern)
            try job.advanceLayoutProbe()
            var steps: [String] = []
            let original = try XCTUnwrap(job.pageProbe?.needsNativeColumnOutput)
            job.pageProbe?.needsNativeColumnOutput = { occupancy in
                steps.append("probe")
                XCTAssertTrue(try original(occupancy))
                if stopAtProbe { throw Stop() }
                return true
            }
            job.pageProbe?.needsLiveColumnStart = {
                steps.append("start")
                return true
            }
            job.pageProbe?.captureNativeColumnMaterial = { column in
                steps.append("capture")
                XCTAssertNotNil(column.layouts.standardFrame)
            }
            job.pageProbe?.applyNativeColumnOutput = { _, _ in
                steps.append("helper")
                throw Stop()
            }
            job.pageProbe?.applyNativeCustomOutput = { _ in
                steps.append("custom")
                throw Stop()
            }
            XCTAssertThrowsError(try job.run("main.tex")) { XCTAssertTrue($0 is Stop, "\($0)") }
            // An explicit output routine short-circuits the start probe.
            XCTAssertEqual(steps, stopAtProbe ? ["probe"] : ["probe", "capture", "custom"])
        }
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

    func testDeferredFloatGetsADetachedPageFrameAtClearpage() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \textheight=96pt\pagestyle{empty}
        \begin{document}
        \let\OldSelect\@xtryfc
        \def\@xtryfc#1{\OldSelect#1}
        \begin{figure}[p]\hbox{F\write16{FL=\thepage}}\end{figure}
        \clearpage
        \let\@xtryfc\OldSelect
        \noindent X\end{document}
        """#
        let files = ["main.tex": source, "probe.cls": Self.initial]
        let job = EngineJob(project: try ProjectInputs(files: files), fontProfile: .computerModern)
        try job.advanceLayoutProbe()
        let original = try XCTUnwrap(job.pageProbe?.applyNativeCustomOutput)
        var observed = 0
        job.pageProbe?.applyNativeCustomOutput = { column in
            if column.outputPenalty == -10_001, column.floatQueues?.deferred.count == 1 {
                observed += 1
                var frame = try XCTUnwrap(column.layouts.standardFrame).wrappedValue
                var measurement = column.layouts.measurement
                XCTAssertEqual(measurement.outputColumnDimensions.height, 4_000 * 65_536)
                XCTAssertNil(frame.applyNativeCustomOutput)
                XCTAssertNil(measurement.applyNativeCustomOutput)
                // A nested layout reports its enclosing column dimensions,
                // so these edits would be hidden if the parent survived.
                try measurement.consume(.dimension("textheight", 52 * 65_536))
                XCTAssertEqual(measurement.outputColumnDimensions.height, 52 * 65_536)
                XCTAssertEqual(frame.outputColumnDimensions.height, 96 * 65_536)
                try frame.consume(.dimension("textheight", 83 * 65_536))
                XCTAssertEqual(frame.outputColumnDimensions.height, 83 * 65_536)
                XCTAssertEqual(column.layouts.standardFrame?.wrappedValue.outputColumnDimensions.height, 96 * 65_536)
                XCTAssertEqual(column.layouts.measurement.outputColumnDimensions.height, 4_000 * 65_536)
            }
            return try original(column)
        }
        _ = try job.run("main.tex")
        XCTAssertEqual(observed, 1)
        let document = try XCTUnwrap(job.renderedDocument)
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["F", "X"])
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("FL=") }, ["FL=1"])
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

    func testHeadingClearRecordsItsFirstBoxBeforeTheBreakForReplay() throws {
        let preamble = #"""
        \textwidth=180pt\textheight=144pt\parskip=0pt\parindent=0pt
        \skip\footins=8pt \dimen\footins=85pt \count\footins=1000
        \def\footnoterule{\kern-3pt\hrule width22pt height1pt\kern2pt}
        \flushbottom\makeatletter\def\@texttop{\vskip4pt plus1fill}\makeatother
        """#
        for vertical in [true, false] {
            let mode = vertical ? "" : #"\noindent"#
            let source = #"\twocolumn[H]\insert\footins{\hbox{Ng\write16{NOTE=\thepage}}}"#
                + mode + #"\clearpage\noindent Z\par"#
            var replay: PageDocument?
            let (_, live) = try capture(source, preamble: preamble) { result in
                let boxes = result.events.indices.filter {
                    if case .emptyBox = result.events[$0] { return true }
                    return false
                }
                XCTAssertEqual(boxes.count, vertical ? 1 : 0)
                if let index = boxes.first {
                    guard case .pageBreak? = result.events.dropFirst(index + 1).first else {
                        return XCTFail("Expected the empty hbox before newpage")
                    }
                }
                replay = try self.replayStockCarry(result)
            }
            XCTAssertEqual(live.messages.filter { $0.hasPrefix("NOTE=") }, ["NOTE=1"])
            try assertSamePages(live, XCTUnwrap(replay))
        }
    }

    func testInsertionOnlyClearKeepsThePhysicalColumnAndReplaysItsOwnBox() throws {
        let preamble = #"""
        \makeatletter\let\kernelcolumn\@makecol
        \def\@makecol{\kernelcolumn}\raggedbottom
        \skip\footins=8pt \dimen\footins=85pt \count\footins=1000
        \def\footnoterule{\kern-3pt\hrule width22pt height1pt\kern2pt}
        """#
        let source = #"\insert\footins{\hbox{Ng\write16{NOTE=\thepage}}}\clearpage\noindent Z\par"#
        var replay: PageDocument?
        let (columns, live) = try capture(source, preamble: preamble) { result in
            replay = try self.replayStockCarry(result)
        }
        XCTAssertEqual(columns.map(\.wrapsClearedInsertions), [true, false])
        XCTAssertEqual(columns.map(\.selectedBoxCount), [1, 1])
        XCTAssertEqual(columns.map(\.outputPenalty), [-10_001, -10_000])
        let clear = try XCTUnwrap(columns.first)
        XCTAssertEqual(clear.nodes.filter { if case .emptyVBox = $0 { return true }; return false }.count, 1)
        let second = try XCTUnwrap(columns.last)
        XCTAssertEqual(second.nodes.filter { if case .emptyWrite = $0 { return true }; return false }.count, 1)
        XCTAssertEqual(live.messages.filter { $0.hasPrefix("NOTE=") }, ["NOTE=1"])
        try assertSamePages(live, XCTUnwrap(replay))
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

    func testAdjustmentKernsRemainDistinctInTheNativeColumn() throws {
        let (columns, doc) = try capture(#"\noindent A\vadjust{\kern1sp\kern-3pt\kern4pt}B\par\noindent Q\par"#)
        let column = try XCTUnwrap(columns.first)
        let widths = column.nodes.compactMap { node -> Int64? in
            guard case .kern(let width) = node else { return nil }
            return width
        }
        XCTAssertEqual(widths, [1, -3 * 65_536, 4 * 65_536])
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(try XCTUnwrap(page.runs.last).ySP - XCTUnwrap(page.runs.first).ySP, 13 * 65_536 + 1)
    }

    func testSpacingCanLeaveItsFollowingInsertionOnTheNextPage() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\setlength{\textheight}{24pt}
        \begin{document}
        \hsize=100pt\parskip=0pt\relax\skip\footins8pt\def\footnoterule{}
        \noindent A\vspace{3pt}\insert\footins{\hbox{N}}B\par
        \noindent Q\par\noindent Z\par
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": Self.initial]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "N", "QZ"])
        let first = try XCTUnwrap(doc.pages.first?.runs.first)
        let note = try XCTUnwrap(doc.pages.dropFirst().first?.runs.first)
        XCTAssertEqual(note.ySP - first.ySP, 316_756)
        XCTAssertEqual(doc.pages.last?.runs.first?.ySP, first.ySP)
    }

    func testSpacingCanLeaveMultipleNotesAtTheNextTopSkip() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\setlength{\textheight}{24pt}
        \begin{document}
        \hsize=100pt\parskip=0pt\relax\skip\footins8pt\def\footnoterule{}
        \noindent A\vspace{3pt}\mark{m}\insert\footins{\hbox{N}}\insert\footins{\hbox{M}}B\par
        \noindent Q\par\noindent Z\par
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": Self.initial]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "NM", "QZ"])
        let first = try XCTUnwrap(doc.pages.first?.runs.first)
        let notes = try XCTUnwrap(doc.pages.dropFirst().first)
        XCTAssertEqual(notes.runs.map { $0.ySP - first.ySP }, [316_756, 764_584])
        XCTAssertEqual(doc.pages.last?.runs.first?.ySP, first.ySP)
    }

    func testSpaceBetweenTwoInsertionsCanSeparateTheirPages() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\setlength{\textheight}{30pt}
        \begin{document}
        \hsize=100pt\parskip=0pt\relax\skip\footins8pt\def\footnoterule{}
        \noindent A\vspace{3pt}\insert\footins{\hbox{N}}\vspace{2pt}\insert\footins{\hbox{M}}B\par
        \noindent Q\par\noindent Z\par
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": Self.initial]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ABN", "QM", "Z"])
        let first = try XCTUnwrap(doc.pages.first?.runs.first)
        // Baselines from the corresponding LaTeX DVI, relative to A.
        XCTAssertEqual(doc.pages.flatMap(\.runs).map { $0.ySP - first.ySP },
                       [0, 0, 1_168_724, 0, 1_099_547, 0])
    }

    func testAdjustmentLetsAtomicVerticalBoxTravelWithoutMovingTheCaller() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\setlength{\textheight}{40pt}
        \begin{document}
        \hsize=100pt\parskip=0pt\relax\skip\footins8pt\def\footnoterule{}
        \noindent X\par\noindent A\vspace{3pt}\insert\footins{\vbox to20pt{\hbox{V}\vfil}}B\par
        \noindent Q\par\noindent Z\par
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": Self.initial]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["XAB", "QV", "Z"])
        let next = try XCTUnwrap(doc.pages.dropFirst().first)
        XCTAssertEqual(try XCTUnwrap(next.runs.last).ySP - XCTUnwrap(next.runs.first).ySP, 1_099_547)
    }

    func testLineSpaceAndFootnoteMigrateOnceInSourceOrder() throws {
        let note = #"\insert\footins{\hbox{N}}"#
        let probe = #"\edef\res{\number\lastnodetype/\number\lastskip}\typeout{TAIL:\res}"#
        for space in [#"\vspace{3pt}"#, #"\vspace*{3pt}"#] {
            for (body, expected, tail) in [
                (note + space, ["note", "space"], "11/0"),
                (space + note, ["space", "note"], "4/0"),
                (space + #"\mark{m}"# + note, ["space", "mark", "note"], "4/0"),
                (space + #"\vadjust{\vskip2pt}"#, ["space", "other"], "11/131072"),
                (#"\vadjust{\vskip2pt}"# + space, ["other", "space"], "11/0")
            ] {
                let (columns, doc) = try capture(#"\skip\footins8pt\def\footnoterule{}\noindent A"# +
                    body + #"B\par"# + probe + #"\noindent Q\par"#)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TAIL:") }, ["TAIL:" + tail], body)
                let nodes = try XCTUnwrap(columns.first).nodes
                let seen: [String] = nodes.compactMap {
                    switch $0 {
                    case .mark(.footnote, _): return "note"
                    case .mark(.pageMark(.tex), _): return "mark"
                    case .glue(let glue, _) where glue.widthSP == 3 * 65_536: return "space"
                    case .glue(let glue, _) where glue.widthSP == 2 * 65_536: return "other"
                    default: return nil
                    }
                }
                XCTAssertEqual(seen, expected, body)
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(try XCTUnwrap(runs.first { $0.text == "A" }).ySP,
                               try XCTUnwrap(runs.first { $0.text == "B" }).ySP)
                XCTAssertEqual(runs.filter { $0.text == "N" }.count, expected.contains("note") ? 1 : 0)
            }
        }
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

extension NativeColumnMaterialTests {
    func testVerticalNotesRereadOneClassAfterShippingTheirPrecedingLine() throws {
        let preamble = #"""
        \raggedbottom\textwidth=180pt\textheight=70pt\parskip=0pt\parindent=0pt\topskip=10pt
        \skip\footins=8pt plus2pt minus1pt \dimen\footins=85pt \count\footins=1000
        \def\footnoterule{\kern-3pt\hrule width22pt height1pt\kern2pt}
        """#
        let body = #"""
        \noindent E\par\noindent F\par\penalty0\relax
        \noindent\rule{0pt}{12pt}AB\par\topskip=13pt\relax\vskip0pt
        \insert\footins{\hbox{X}}\insert\footins{\hbox{Y}}
        \skip\footins=14pt plus3pt minus2pt\relax\kern100pt\penalty0\relax
        \typeout{PFX:room=\number\pagegoal/\number\pageshrink}
        \noindent D\par\noindent G\par
        """#
        var replayed: PageDocument?
        let (_, live) = try capture(body, preamble: preamble) { result in
            XCTAssertEqual(result.pageOutput.heldFootnotes.map(\.count), [2])
            replayed = try self.replayStockCarry(result)
            var missing = result
            missing.pageOutput.heldFootnotes.removeAll()
            XCTAssertThrowsError(try self.replayStockCarry(missing))
        }
        XCTAssertTrue(live.messages.contains("PFX:room=2774360/131072"))
        XCTAssertEqual(live.pages.map { $0.runs.map(\.text).joined() }, ["EFAB", "DGXY"])
        let replay = try XCTUnwrap(replayed)
        XCTAssertEqual(live.pages.map { $0.runs.map(\.ySP) }, replay.pages.map { $0.runs.map(\.ySP) })
        XCTAssertEqual(live.pages.map { $0.rules.map(\.ySP) }, replay.pages.map { $0.rules.map(\.ySP) })
    }

    func testReadmittingAMovedLineUsesOneObservationForBothNotes() throws {
        let preamble = #"""
        \raggedbottom\textwidth=180pt\textheight=48pt\parskip=0pt\parindent=0pt\topskip=10pt
        \skip\footins=8pt plus2pt minus1pt \dimen\footins=85pt \count\footins=1000
        \def\footnoterule{\kern-3pt\hrule width22pt height1pt\kern2pt}
        """#
        let body = #"""
        \noindent E\par\noindent F\par\penalty0\relax
        \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X}}\insert\footins{\hbox{Y}}B\par
        \topskip=13pt\relax\skip\footins=12pt minus2pt\relax
        \noindent D\par\noindent G\par
        """#
        var replayed: PageDocument?
        let (_, live) = try capture(body, preamble: preamble) { result in
            let observations = result.pageOutput.heldFootnotes
            XCTAssertEqual(observations.map(\.count), [2])
            XCTAssertEqual(observations.first?.registers.skip.widthSP, 12 * 65_536)
            replayed = try self.replayStockCarry(result)
            var missing = result
            missing.pageOutput.heldFootnotes.removeAll()
            XCTAssertThrowsError(try self.replayStockCarry(missing))
        }
        let replay = try XCTUnwrap(replayed)
        XCTAssertEqual(live.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABXY", "DG"])
        XCTAssertEqual(live.pages.map { $0.runs.map(\.ySP) }, replay.pages.map { $0.runs.map(\.ySP) })
        XCTAssertEqual(live.pages.map { $0.rules.map(\.ySP) }, replay.pages.map { $0.rules.map(\.ySP) })
    }

    func testHeldFootnoteReadmissionsReplayAtTheOriginalBreaks() throws {
        let preamble = #"""
        \raggedbottom\textwidth=180pt\textheight=144pt\parskip=0pt\parindent=0pt
        \skip\footins=8pt plus2pt minus1pt \dimen\footins=85pt \count\footins=1000
        \def\footnoterule{\kern-3pt\hrule width22pt height1pt\kern2pt}
        """#
        let body = #"""
        \holdinginserts=1\relax\insert\footins{\hbox{Ng}}
        \skip\footins=2pt plus4pt minus2pt\relax\clearpage
        {\skip\footins=35pt plus5pt minus4pt\relax\clearpage}
        \holdinginserts=0\relax\noindent Z\par\vskip90pt\noindent E\par
        """#
        var replayed: PageDocument?
        let (_, live) = try capture(body, preamble: preamble) { result in
            let admissions = result.pageOutput.heldFootnotes
            XCTAssertEqual(admissions.map(\.registers.skip.widthSP), [2 * 65_536, 35 * 65_536])
            XCTAssertEqual(admissions.map(\.registers.skip.shrink.amountSP), [2 * 65_536, 4 * 65_536])
            XCTAssertEqual(Set(admissions.map(\.firstBoxID)).count, 1)
            replayed = try self.replayStockCarry(result)
            var missing = result
            missing.pageOutput.heldFootnotes = Array(admissions.prefix(1))
            XCTAssertThrowsError(try self.replayStockCarry(missing))
            guard admissions.count == 2 else { return XCTFail("Expected two readmissions") }
            var swapped = result
            swapped.pageOutput.heldFootnotes.swapAt(0, 1)
            XCTAssertThrowsError(try self.replayStockCarry(swapped))
            var extra = result
            extra.pageOutput.heldFootnotes.append(admissions[0])
            XCTAssertThrowsError(try self.replayStockCarry(extra))
            let first = try XCTUnwrap(admissions.first)
            var wrong = result
            wrong.pageOutput.heldFootnotes[0] = HeldFootnoteAdmission(ordinal: 0,
                firstBoxID: first.firstBoxID + 1, count: first.count, registers: first.registers)
            XCTAssertThrowsError(try self.replayStockCarry(wrong))
        }
        let second = try XCTUnwrap(replayed)
        for document in [live, second] {
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["ZNg", "E"])
        }
        XCTAssertEqual(second.pages.map { $0.runs.map(\.ySP) }, live.pages.map { $0.runs.map(\.ySP) })
        XCTAssertEqual(second.pages.map { $0.rules.map(\.ySP) }, live.pages.map { $0.rules.map(\.ySP) })
    }

    func testStockColumnRecordsSurviveTheFinalBuilderAndReplayIndependently() throws {
        try verifyRecordedColumns(style: "", expectedHeads: [])
    }

    func testNativeColumnReplayKeepsItsOwnFootnotesAndTopGlue() throws {
        try verifyRecordedColumns(style: #"\pagestyle{fields}"#, expectedHeads: [0, 1, 2])
    }

    func testOneLiveColumnDoesNotConsumeTheFollowingStockRecords() throws {
        try verifyRecordedColumns(style: #"\pagestyle{fields}"#, expectedHeads: [0], after: #"\pagestyle{empty}"#)
    }

    private func verifyRecordedColumns(style: String, expectedHeads: [Int], after: String = "") throws {
        let preamble = #"""
        \makeatletter\raggedbottom
        \def\ps@fields{\ps@empty\def\@oddhead{H\hfil\thepage}}
        \def\@texttop{\vskip2pt}
        \skip\footins=8pt \dimen\footins=85pt \count\footins=1000
        \def\footnoterule{\kern-3pt\hrule width22pt height1pt\kern2pt}
        """#
        let body = #"""
        \#(style)\noindent A\insert\footins{\hbox{X}}\par\newpage
        \typeout{AFTER=\thepage}\#(after)\def\@texttop{\vskip4pt}
        \noindent B\par\newpage
        \def\@texttop{\vskip6pt}\def\footnoterule{\kern-3pt\hrule width33pt height1pt\kern2pt}
        \noindent C\insert\footins{\hbox{Y}}\par
        """#
        var replayed: PageDocument?
        let (_, live) = try capture(body, preamble: preamble) { result in
            let records = result.pageOutput
            XCTAssertEqual(records.runningHeads.keys.sorted(), expectedHeads)
            XCTAssertEqual(records.nativeColumns.keys.sorted(), expectedHeads)
            let tops: [Int64] = [2, 4, 6]
            XCTAssertEqual(records.columnTops.map(\.widthSP), tops.dropFirst(expectedHeads.count).map { $0 * 65_536 })
            XCTAssertEqual(records.footnoteSeparators.count, [0, 2].filter { !expectedHeads.contains($0) }.count)
            replayed = try self.replayStockCarry(result)
        }
        XCTAssertTrue(live.messages.contains("AFTER=2"))
        XCTAssertEqual(live.pages.map { $0.rules.map(\.widthSP) }, [[22 * 65_536], [], [33 * 65_536]])
        let second = try XCTUnwrap(replayed)
        try assertSamePages(live, second)
    }

    private func assertSamePages(_ live: PageDocument, _ replay: PageDocument,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        // Include paint order, anchors, all rules and the original messages.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(live.pages), as: UTF8.self),
                       String(decoding: try encoder.encode(replay.pages), as: UTF8.self), file: file, line: line)
        XCTAssertEqual(live.messages, replay.messages, file: file, line: line)
    }

    func testReplayKeepsDestinationsAndThePaintOrderOfRuledHeaders() throws {
        let preamble = #"""
        \makeatletter
        \def\ps@ruled{\ps@empty\def\@oddhead{\vrule width4pt height2pt\hfil H}}
        \pagestyle{ruled}
        """#
        let body = #"""
        \noindent Ag\write16{COL=\thepage}\par\label{top}
        \noindent Bg\label{inline} \par\label{bottom}\noindent End
        """#
        var replayed: PageDocument?
        let (_, live) = try capture(body, preamble: preamble) { result in
            let paint = try XCTUnwrap(result.pageOutput.nativeColumns[0]?.packed.page)
            XCTAssertFalse(paint.rules.contains { $0.deferredIO != nil })
            replayed = try self.replayStockCarry(result)
        }
        XCTAssertEqual(live.pages.flatMap(\.anchors).map(\.id), ["top", "inline", "bottom"])
        XCTAssertEqual(live.pages.flatMap(\.rules).map(\.widthSP), [4 * 65_536])
        try assertSamePages(live, XCTUnwrap(replayed))
    }

    func testEvaluatedEventsKeepTheReturnedBoxWithoutTheOriginalEngine() throws {
        let files = ["probe.cls": Self.initial, "main.tex": #"""
        \documentclass{probe}\pagestyle{empty}\makeatletter
        \let\original\@makecol
        \def\@makecol{\original\setbox\@outputbox\vbox{\kern7pt\box\@outputbox}}
        \begin{document}
        \noindent A\write16{SHIP:\thepage}\par\newpage\let\@makecol\original
        \noindent B\par
        \end{document}
        """#]
        // Compare before any PDF format defaults are applied by the host.
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: .dvi)
        XCTAssertEqual(result.pageOutput.nativeColumns.keys.sorted(), [0])
        let live = try Baren.compileProject(entry: "main.tex", files: files, maxPasses: 1, engineProfile: .dvi).document
        var layout = try ParagraphLayout.start(profile: .bundled)
        let replay = try layout.build(result)
        XCTAssertEqual(live.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertEqual(replay.pages.map { $0.runs.map(\.ySP) }, live.pages.map { $0.runs.map(\.ySP) })
        try assertSamePages(live, replay)
        XCTAssertEqual(replay.messages.filter { $0.hasPrefix("SHIP:") }, ["SHIP:1"])
        var wrongProfile = try ParagraphLayout.start(profile: .computerModern)
        XCTAssertThrowsError(try wrongProfile.build(result)) {
            XCTAssertEqual(($0 as? BarenError)?.description, "Mismatched native column at page output")
        }
    }

    func testCopiedAndDiscardedColumnsReplayPaintWithoutRepeatingTheirWrites() throws {
        let preamble = #"\makeatletter\let\original\@makecol"#
        for (box, count) in [(#"\offinterlineskip\copy\@outputbox\box\@outputbox"#, 2), ("", 0)] {
            let body = #"""
            \def\@makecol{\original\setbox\@outputbox\vbox{\#(box)}}
            \noindent A\write16{RETURN=\thepage}\par\clearpage
            """#
            var replayed: PageDocument?
            let (_, live) = try capture(body, preamble: preamble) { result in
                let column = try XCTUnwrap(result.pageOutput.nativeColumns[0])
                XCTAssertFalse(column.packed.page.rules.contains { $0.deferredIO != nil })
                replayed = try self.replayStockCarry(result)
                var edited = result
                let text = try XCTUnwrap(edited.events.firstIndex { if case .text = $0 { return true }; return false })
                guard case .text(_, let point) = edited.events[text] else { return XCTFail("Expected source text") }
                edited.events[text] = .text("V", point)
                XCTAssertThrowsError(try self.replayStockCarry(edited)) {
                    XCTAssertEqual(($0 as? BarenError)?.description, "Cannot replay native columns after editing their source events")
                }
                var dropped = result
                dropped.pageOutput.nativeColumns.removeValue(forKey: 0)
                XCTAssertThrowsError(try self.replayStockCarry(dropped)) {
                    XCTAssertEqual(($0 as? BarenError)?.description, "Missing native column at page output")
                }
                var moved = result
                moved.pageOutput.nativeColumns = [1: column]
                XCTAssertThrowsError(try self.replayStockCarry(moved)) {
                    XCTAssertEqual(($0 as? BarenError)?.description, "Unused native column at page output")
                }
            }
            let replay = try XCTUnwrap(replayed)
            XCTAssertEqual(live.pages.flatMap(\.runs).map(\.text), Array(repeating: "A", count: count))
            XCTAssertEqual(live.messages.filter { $0.hasPrefix("RETURN=") }, Array(repeating: "RETURN=1", count: count))
            try assertSamePages(live, replay)
            XCTAssertEqual(replay.pages.map { $0.runs.map(\.ySP) }, live.pages.map { $0.runs.map(\.ySP) })
            XCTAssertEqual(replay.pages.map { $0.runs.map(\.text) }, live.pages.map { $0.runs.map(\.text) })
        }
    }

    func testDocumentOnlyBuildDoesNotRetainOrSilentlyRebuildASecondCopyOfTheColumn() throws {
        let preamble = #"\makeatletter\let\original\@makecol\def\@makecol{\original}"#
        let (_, live) = try capture(#"\noindent A\par"#, preamble: preamble, product: .document) { result in
            XCTAssertTrue(result.pageOutput.nativeColumns.isEmpty)
            XCTAssertEqual(result.pageOutput.nativeColumnCount, 1)
            XCTAssertThrowsError(try self.replayStockCarry(result)) {
                XCTAssertEqual(($0 as? BarenError)?.description, "Missing native column at page output")
            }
        }
        XCTAssertEqual(live.pages.flatMap(\.runs).map(\.text), ["A"])
    }

    func testLiveRunningHeadsUseSheetNumbersIndependentlyOfStockPacking() throws {
        let preamble = #"""
        \makeatletter\raggedbottom
        \def\ps@fields{\ps@empty\def\@oddhead{H\hfil\thepage}}\pagestyle{fields}
        """#
        let (_, live) = try capture(#"\noindent A\newpage\typeout{AFTER=\thepage}\noindent B"#,
                                    preamble: preamble) { result in
            XCTAssertEqual(result.pageOutput.runningHeads.keys.sorted(), [0, 1])
            XCTAssertTrue(result.pageOutput.columnTops.isEmpty)
            XCTAssertTrue(result.pageOutput.footnoteSeparators.isEmpty)
        }
        XCTAssertEqual(live.pages.map { $0.runs.map(\.text).joined() }, ["H1A", "H2B"])
        XCTAssertTrue(live.messages.contains("AFTER=2"))
    }

    func testStockCarriedFootnoteUsesEarlyRigidSkipInLiveAndReplay() throws {
        let body = #"""
        \vbox to500pt{\hbox{B}\vfil}\penalty0\insert\footins{\hbox{Y}}%
        \skip\footins=545pt\nobreak\vskip60pt\penalty0\newpage\noindent\vrule width0pt height545pt C\vadjust{\penalty0}\par
        \clearpage
        """#
        let (_, live) = try capture(body, preamble: stockCarryPreamble) { result in
            let record = try XCTUnwrap(result.pageOutput.footnoteSeparators.compactMap(\.stockCarryPacking).first)
            XCTAssertEqual(record.origin.precedingSheet, 1)
            XCTAssertEqual(record.origin.precedingBoxes, 1)
            XCTAssertEqual(record.skipAtReadmission.widthSP, 545 * 65_536)
            XCTAssertEqual(record.skipAtReadmission.stretch.amountSP, 0)
            XCTAssertEqual(record.skipAtReadmission.shrink.amountSP, 0)
            try self.assertStockCarryPages(self.replayStockCarry(result), y: 44_374_643, followingBody: true)

            // Missing or wrongly sequenced evidence must not use the later
            // separator as an inferred carry-time value in replay.
            var missing = result
            for i in missing.pageOutput.footnoteSeparators.indices {
                missing.pageOutput.footnoteSeparators[i].stockCarryPacking = nil
            }
            try self.assertStockCarryPages(self.replayStockCarry(missing), y: 79_381_791, followingBody: true)

            var wrong = result
            let i = try XCTUnwrap(wrong.pageOutput.footnoteSeparators.firstIndex { $0.stockCarryPacking != nil })
            let different = StockFootnoteCarryOrigin(register: record.origin.register, boxID: record.origin.boxID,
                precedingSheet: record.origin.precedingSheet + 1, precedingBoxes: record.origin.precedingBoxes,
                precedingPenalty: record.origin.precedingPenalty)
            wrong.pageOutput.footnoteSeparators[i].stockCarryPacking = StockFootnoteCarryPacking(
                origin: different, frozenGoal: record.frozenGoal, skipAtReadmission: record.skipAtReadmission)
            try self.assertStockCarryPages(self.replayStockCarry(wrong), y: 79_381_791, followingBody: true)

            var differentClass = result
            differentClass.pageOutput.footnoteSeparators[i].insertionRegister = record.origin.register + 1
            try self.assertStockCarryPages(self.replayStockCarry(differentClass), y: 79_381_791, followingBody: true)
        }
        try assertStockCarryPages(live, y: 44_374_643, followingBody: true)
    }

    func testStockCarriedFootnoteLateSkipKeepsOriginalDirectAndCombinedBody() throws {
        for command in [#"\clearpage"#, #"\newpage\clearpage"#] {
            let body = #"""
            \vbox to500pt{\hbox{B}\vfil}\penalty0\insert\footins{\hbox{Y}}%
            \nobreak\vskip60pt\penalty0\skip\footins=545pt\#(command)
            """#
            let (_, live) = try capture(body, preamble: stockCarryPreamble) { result in
                let separators = result.pageOutput.footnoteSeparators.filter { $0.stockCarryPacking != nil }
                XCTAssertEqual(separators.count, 1, command)
                let separator = try XCTUnwrap(separators.first)
                let record = try XCTUnwrap(separator.stockCarryPacking)
                XCTAssertEqual(record.skipAtReadmission.widthSP, 9 * 65_536, command)
                XCTAssertEqual(record.skipAtReadmission.stretch.amountSP, 4 * 65_536, command)
                XCTAssertEqual(record.skipAtReadmission.shrink.amountSP, 2 * 65_536, command)
                XCTAssertEqual(separator.insertionRegister, record.origin.register, command)
                XCTAssertEqual(separator.skip?.widthSP, 545 * 65_536, command)
                try self.assertStockCarryPages(self.replayStockCarry(result), y: 79_381_791, followingBody: false)
            }
            try assertStockCarryPages(live, y: 79_381_791, followingBody: false)
        }
    }

    func testStockCarriedFootnoteDimensionOnlyKeepsOriginalPositiveRoom() throws {
        let body = #"""
        \vbox to500pt{\hbox{B}\vfil}\penalty0\insert\footins{\hbox{Y}}%
        \dimen\footins=5pt\nobreak\vskip60pt\penalty0\newpage\noindent\vrule width0pt height545pt C\vadjust{\penalty0}\par
        \clearpage
        """#
        let (_, live) = try capture(body, preamble: stockCarryPreamble) { result in
            try self.assertStockCarryPages(self.replayStockCarry(result), y: 44_254_495, followingBody: true)
        }
        try assertStockCarryPages(live, y: 44_254_495, followingBody: true)
    }

    func testStockCarryDoesNotAuthorizeMixedPositionedSpecialSuffix() throws {
        // These empty specials are real vertical rule / paint steps, not
        // recorded writes, running marks or destinations. They travel with
        // the insertion or enter its new page just before selection.
        // Reject only the sole-note adjustment, not either document.
        for specialBeforeCarry in [true, false] {
            let prior = specialBeforeCarry ? #"\special{}"# : ""
            let later = specialBeforeCarry ? "" : #"\special{}"#
            let body = #"""
            \vbox to500pt{\hbox{B}\vfil}\penalty0\insert\footins{\hbox{Y}}%
            \skip\footins=545pt\#(prior)\nobreak\vskip60pt\penalty0\#(later)\newpage
            \noindent\vrule width0pt height545pt C\vadjust{\penalty0}\par\clearpage
            """#
            let (_, live) = try capture(body, preamble: stockCarryPreamble) { result in
                XCTAssertEqual(result.pageOutput.footnoteSeparators.count, 1)
                let observations = result.pageOutput.footnoteSeparators.compactMap(\.stockCarryPacking)
                XCTAssertEqual(observations.count, specialBeforeCarry ? 0 : 1)
                if !specialBeforeCarry {
                    XCTAssertEqual(observations.first?.skipAtReadmission.widthSP, 545 * 65_536)
                }
                try self.assertStockCarryMixedSuffix(self.replayStockCarry(result))
            }
            try assertStockCarryMixedSuffix(live)
        }
    }

    private func assertStockCarryMixedSuffix(_ document: PageDocument) throws {
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["B", "Y", "C"])
        XCTAssertEqual(document.pages.map { $0.rules.filter { $0.dviEmptySpecial != nil }.count }, [0, 1, 0])
        let sheet = try XCTUnwrap(document.pages.dropFirst().first)
        let note = try XCTUnwrap(sheet.runs.first { $0.text == "Y" })
        XCTAssertGreaterThan(note.ySP, sheet.heightSP)
    }

    func testStockCarriedFootnoteChangedCountKeepsLegacyBody() throws {
        // The initial unscaled note becomes a scaled class before carry.
        // Its old packed result is a preservation check, not proof that
        // this engine implements general TeX insertion scaling.
        let body = #"""
        \vbox to500pt{\hbox{B}\vfil}\penalty0\insert\footins{\hbox{Y}}%
        \skip\footins=545pt\count\footins=0\nobreak\vskip60pt\penalty0\newpage
        \noindent\vrule width0pt height545pt C\vadjust{\penalty0}\par\clearpage
        """#
        let (_, live) = try capture(body, preamble: stockCarryPreamble) { result in
            let separator = try XCTUnwrap(result.pageOutput.footnoteSeparators.first)
            XCTAssertEqual(separator.skip?.widthSP, 545 * 65_536)
            XCTAssertNil(separator.stockCarryPacking)
            try self.assertStockCarryPages(self.replayStockCarry(result), y: 79_381_791, followingBody: true)
        }
        try assertStockCarryPages(live, y: 79_381_791, followingBody: true)
    }

    private var stockCarryPreamble: String {
        // The reference uses article.cls, whose rule is .4 of the column.
        // The reduced probe class otherwise inherits Baren's stock 2in rule.
        #"""
        \makeatletter\flushbottom\skip\footins=9pt plus4pt minus2pt
        \renewcommand\footnoterule{\kern-3\p@\hrule\@width.4\columnwidth\kern2.6\p@}
        """#
    }

    private func replayStockCarry(_ result: EngineResult) throws -> PageDocument {
        var layout = try ParagraphLayout.start(profile: .computerModern)
        return try layout.build(result)
    }

    private func assertStockCarryPages(_ document: PageDocument, y: Int64, followingBody: Bool) throws {
        // Exact frozen pdfTeX DVI, including a deliberately off-paper late Y.
        // The original positive-height clearpage body precedes the late Y.
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, followingBody ? ["B", "Y", "C"] : ["B", "Y"])
        let reference: [(String, UInt8, Int64, Int64)] = [("B", 66, 8_657_523, 464_215),
            ("Y", 89, y, 491_521), ("C", 67, 43_926_815, 473_316)]
        for (page, (text, slot, baseline, advance)) in zip(document.pages, reference) {
            XCTAssertEqual(page.widthSP, 40_258_437)
            XCTAssertEqual(page.heightSP, 52_099_153)
            let run = try XCTUnwrap(page.runs.first { $0.text == text })
            XCTAssertEqual(run.texSlot, slot)
            XCTAssertEqual(run.xSP, 8_799_519)
            XCTAssertEqual(run.ySP, baseline)
            XCTAssertEqual(run.sizeSP, 655_360)
            XCTAssertEqual(run.advanceSP, advance)
        }
        if !followingBody {
            let sheet = try XCTUnwrap(document.pages.dropFirst().first)
            let rule = try XCTUnwrap(sheet.rules.first { $0.widthSP > 0 && $0.heightSP > 0 })
            XCTAssertEqual(rule.xSP, 8_799_519)
            XCTAssertEqual(rule.ySP, 78_737_355)
            XCTAssertEqual(rule.widthSP, 9_043_830)
            XCTAssertEqual(rule.heightSP, 26_214)
        }
    }
}
