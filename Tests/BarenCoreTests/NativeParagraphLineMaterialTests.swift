import XCTest
@testable import BarenCore

final class NativeParagraphLineMaterialTests: XCTestCase {
    private func replay(_ body: String, preamble: String = "", trackBoxes: Bool = false,
                        engine: BarenEngineProfile = .standard) throws
        -> (PageDocument, [NativeParagraphLineMaterial], [StandardOutputTransition]) {
        let source = #"\documentclass{baren}\pagestyle{empty}\raggedbottom"# + preamble
            + #"\begin{document}"# + body + #"\end{document}"#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]),
                            fontProfile: .computerModern, engineProfile: engine)
        let result = try job.run("main.tex")
        var unchanged = try ParagraphLayout.start(profile: .computerModern, trackDVIBoxes: trackBoxes)
        let expected = try unchanged.build(result)
        let expectedTransitions = unchanged.takeStandardOutputTransitions()
        var lines: [NativeParagraphLineMaterial] = []
        var layout = try ParagraphLayout.start(profile: .computerModern, trackDVIBoxes: trackBoxes)
        layout.captureNativeParagraphLine = { lines.append($0) }
        let captured = try layout.build(result)
        let transitions = layout.takeStandardOutputTransitions()
        XCTAssertEqual(try Baren.json(captured), try Baren.json(expected))
        XCTAssertEqual(transitions.flatMap(\.writes).map(\.id), expectedTransitions.flatMap(\.writes).map(\.id))
        return (captured, lines, transitions)
    }

    private func page(_ line: NativeParagraphLineMaterial, id: Int = 1000) throws -> BarenPage {
        var layout = try ParagraphLayout.start(profile: .computerModern)
        let box = try line.install(as: id, in: &layout)
        XCTAssertEqual(box.width, line.width)
        XCTAssertEqual(box.height, line.height)
        XCTAssertEqual(box.depth, line.depth)
        XCTAssertEqual(box.horizontalShift, line.shift)
        XCTAssertEqual(box.writes, line.deferredOperations)
        return try layout.storedBoxPage(box, role: "body")
    }

    func testCapturedLinePreservesGlyphsDimensionsAndSourceWithoutRepainting() throws {
        let (document, lines, _) = try replay(#"\noindent Ag office ffi."#)
        let line = try XCTUnwrap(lines.first)
        XCTAssertEqual(lines.count, 1)
        let actual = try page(line)
        let original = document.pages[line.pageIndex].runs.filter { $0.role == "body" }
        XCTAssertEqual(actual.runs.map(\.texSlot), original.map(\.texSlot))
        XCTAssertEqual(actual.runs.map(\.advanceSP), original.map(\.advanceSP))
        XCTAssertEqual(actual.runs.map(\.source), original.map(\.source))
        XCTAssertEqual(actual.runs.map(\.xSP), original.map { $0.xSP - line.originX })
        XCTAssertEqual(actual.runs.map(\.ySP), original.map { $0.ySP - line.baseline })
    }

    func testNativeColumnKeepsAdjustedMarginsAndExpandedGlyphsInThePackedLine() throws {
        let body = #"""
        \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
        \efcode\F65=1000 \pdfadjustspacing=2 \pdfprotrudechars=2
        \lpcode\F65=40 \rpcode\F65=60 \spaceskip=3pt plus 4000sp minus 4000sp
        \tolerance=10000 \pretolerance=100 \parfillskip=0pt plus 1fil
        \parshape 2 1pt 1134798sp 3pt 1126198sp\relax
        \noindent A A A A A A A\par
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let (doc, lines, _) = try replay(body, engine: engine)
            XCTAssertEqual(lines.map(\.width), [1_134_798, 1_126_198, 1_126_198, 1_126_198])
            XCTAssertEqual(lines.map(\.shift), [65_536, 196_608, 196_608, 196_608])
            for (index, line) in lines.enumerated() {
                let actual = try page(line)
                let original = doc.pages[line.pageIndex].runs.filter { $0.ySP == line.baseline && $0.role == "body" }
                XCTAssertEqual(actual.runs.first?.xSP, -26_214)
                XCTAssertEqual(actual.runs.map(\.xSP), original.map { $0.xSP - line.originX })
                XCTAssertEqual(actual.runs.map(\.advanceSP), original.map(\.advanceSP))
                XCTAssertEqual(actual.runs.map(\.horizontalPermille), original.map(\.horizontalPermille))
                var target = try ParagraphLayout.start(profile: .computerModern)
                let box = try line.install(as: 10, in: &target)
                XCTAssertEqual(box.marginKerns?.left, -26_214)
                XCTAssertEqual(box.marginKerns?.right, index == lines.count - 1 ? 0 : -39_322)
                XCTAssertThrowsError(try target.consume(.unpackHorizontalBox(box.material, writes: [:], line.source))) {
                    XCTAssertTrue(String(describing: $0).contains("Missing unpacked horizontal box material"), "\($0)")
                }
            }
        }
    }

    func testOnlyTheCurrentLineRetainsExpandedLeadersAndWrites() throws {
        for (command, copies) in [("leaders", 3), ("cleaders", 4), ("xleaders", 4)] {
            let body = #"""
            \noindent A\par
            \noindent L\\#(command)\hbox{\vrule width3pt height5pt depth2pt X}\hskip43pt
            R\write16{LINE:middle}\par
            \noindent B\par
            """#
            let (document, lines, transitions) = try replay(body)
            XCTAssertEqual(lines.count, 3, command)
            let stored = try lines.map { try page($0) }
            XCTAssertEqual(stored.first?.runs.map(\.text).joined(), "A", command)
            XCTAssertEqual(stored.last?.runs.map(\.text).joined(), "B", command)
            XCTAssertEqual(stored.map { $0.rules.compactMap(\.deferredIO).count }, [0, 1, 0], command)
            XCTAssertEqual(transitions.flatMap(\.writes).count, 1, command)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("LINE:") }, ["LINE:middle"], command)
            let middle = try XCTUnwrap(lines.dropFirst().first)
            let runs = document.pages[middle.pageIndex].runs.filter { $0.ySP == middle.baseline && $0.role == "body" }
            XCTAssertEqual(runs.filter { $0.text == "X" }.count, copies, command)
            let rules = document.pages[middle.pageIndex].rules.filter { $0.widthSP == 3 * 65536 }
            let saved = stored[1].rules.filter { $0.widthSP > 0 }
            XCTAssertEqual(saved.count, copies, command)
            XCTAssertEqual(saved.map { [$0.xSP, $0.ySP, $0.widthSP, $0.heightSP] }, rules.map {
                [$0.xSP - middle.originX, $0.ySP - middle.baseline, $0.widthSP, $0.heightSP]
            }, command)
            XCTAssertEqual(stored[1].runs.map(\.text), runs.map(\.text), command)
            XCTAssertEqual(stored[1].runs.map(\.xSP), runs.map { $0.xSP - middle.originX }, command)
        }
    }

    func testPackedLeadersAndAdjustmentsSurviveOneUnboxing() throws {
        for (command, copies) in [("leaders", 3), ("cleaders", 4), ("xleaders", 4)] {
            let body = #"""
            \noindent A\par
            \setbox0=\vbox{\hsize=100pt\noindent L\\#(command)\hbox{\vrule width3pt height5pt depth2pt X}\hskip43pt
            R\vadjust{\hbox{V}\write16{LINE:adjust}}\par}\unvbox0
            \noindent B\par
            """#
            let (document, lines, transitions) = try replay(body, trackBoxes: true)
            let runs = document.pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertEqual(runs.map(\.text).joined(), "AL" + String(repeating: "X", count: copies) + "RVB", command)
            XCTAssertEqual(document.pages.flatMap(\.rules).filter { $0.widthSP == 3 * 65536 }.count, copies, command)
            XCTAssertEqual(transitions.flatMap(\.writes).count, 1, command)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("LINE:") }, ["LINE:adjust"], command)
            XCTAssertEqual(try lines.map { try page($0).runs.map(\.text).joined() }, ["A", "B"], command)
        }
    }

    func testTrackingRetainsTheInnerGlyphAndRuleInOneDVIBox() throws {
        let body = #"\noindent A\hbox{\vrule width3pt height5pt X}B\par"#
        let (document, lines, _) = try replay(body, trackBoxes: true)
        let page = try XCTUnwrap(document.pages.first)
        let text = page.runs.filter { $0.role == "body" }
        XCTAssertEqual(text.map(\.text), ["A", "X", "B"])
        let tag = try XCTUnwrap(text.first(where: { $0.text == "X" })?.dviBox)
        let rule = try XCTUnwrap(page.rules.first(where: { $0.widthSP == 3 * 65536 }))
        XCTAssertTrue(rule.dviBox === tag)
        XCTAssertNil(text.first?.dviBox)
        XCTAssertNil(text.last?.dviBox)
        XCTAssertEqual(lines.count, 1)
    }

    func testCaptureRetainsEachLineEndHyphenOnceAtItsPaintedPosition() throws {
        let (document, lines, _) = try replay(#"\hyphenation{abc-def-ghi-jkl}\noindent X abcdefghijkl Y\par"#,
            preamble: #"\textwidth=27pt\relax\rightskip=0pt plus1fil\pretolerance=-1"#)
        let expected = ["X", "abc-", "def-", "ghijkl", "Y"]
        XCTAssertEqual(lines.count, expected.count)
        for (line, spelling) in zip(lines, expected) {
            let captured = try page(line).runs
            let printed = document.pages[line.pageIndex].runs.filter { $0.ySP == line.baseline && $0.role == "body" }
            XCTAssertEqual(captured.map(\.text).joined(), spelling)
            XCTAssertEqual(captured.map(\.text), printed.map(\.text))
            XCTAssertEqual(captured.map(\.xSP), printed.map { $0.xSP - line.originX })
            XCTAssertEqual(captured.map(\.source), printed.map(\.source))
        }
    }

    func testPackedAndUnboxedLinesKeepEachHyphenAndDelayedWriteOnce() throws {
        let preamble = #"\textwidth=27pt\relax\rightskip=0pt plus1fil\pretolerance=-1"#
        let text = #"\noindent X\write16{LINE:once} abcdefghijkl Y\par"#
        let setup = #"\hyphenation{abc-def-ghi-jkl}"#
        let box = #"\setbox2=\vbox{\hsize=27pt "# + text + "}"
        let expected = ["X", "abc-", "def-", "ghijkl", "Y"]
        for (contents, reusingBox) in [(text, false), (box + #"\box2"#, true), (box + #"\unvbox2"#, true)] {
            let (document, lines, transitions) = try replay(setup + contents, preamble: preamble)
            let printed = document.pages.flatMap(\.runs).filter { $0.role == "body" }
            let grouped = Dictionary(grouping: printed, by: \.ySP)
            XCTAssertEqual(grouped.keys.sorted().map { (grouped[$0] ?? []).map(\.text).joined() }, expected, contents)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("LINE:") }, ["LINE:once"], contents)
            XCTAssertEqual(transitions.flatMap(\.writes).count, 1, contents)
            if reusingBox {
                // The outer list uses the existing box material. Capturing
                // additional native lines here would duplicate its contents.
                XCTAssertTrue(lines.isEmpty, contents)
                continue
            }
            let stored = try lines.map { try page($0) }
            XCTAssertEqual(stored.flatMap(\.runs).map(\.text).joined(), expected.joined(), contents)
            XCTAssertEqual(stored.flatMap(\.rules).compactMap(\.deferredIO).count, 1, contents)
        }
    }

    func testCaptureKeepsEachLineAtItsSelectedPageAndUsesIndependentMaterialIDs() throws {
        let (_, lines, _) = try replay(Array(repeating: "Alpha bravo charlie delta echo.", count: 8).joined(separator: " "),
                                     preamble: #"\textwidth=70pt\textheight=42pt"#)
        XCTAssertGreaterThan(lines.count, 5)
        XCTAssertGreaterThan(Set(lines.map(\.pageIndex)).count, 1)
        var layout = try ParagraphLayout.start(profile: .computerModern)
        let job = EngineJob(project: .memory([:]))
        let boxes = try lines.map { try $0.install(as: job.allocateBoxID(), in: &layout) }
        XCTAssertEqual(Set(boxes.map(\.material)).count, boxes.count)
        for (line, box) in zip(lines, boxes) {
            let material = try layout.storedBoxPage(box, role: "body")
            XCTAssertEqual(material.runs.map(\.texSlot), try page(line).runs.map(\.texSlot))
        }
    }

    func testLineShiftIsSeparateFromTheRealLineBoxWidth() throws {
        let (_, lines, _) = try replay(Array(repeating: "Alpha beta gamma delta.", count: 6).joined(separator: " "),
                                     preamble: #"\parshape=2 10pt 60pt 20pt 50pt"#)
        XCTAssertGreaterThan(lines.count, 2)
        XCTAssertEqual(lines[0].shift, 10 * 65536)
        XCTAssertEqual(lines[0].width, 60 * 65536)
        XCTAssertEqual(lines[1].shift, 20 * 65536)
        XCTAssertEqual(lines[1].width, 50 * 65536)
        var layout = try ParagraphLayout.start(profile: .computerModern)
        let first = try lines[0].install(as: 1000, in: &layout)
        let second = try lines[1].install(as: 1001, in: &layout)
        XCTAssertEqual(first.horizontalShift, 10 * 65536)
        XCTAssertEqual(second.horizontalShift, 20 * 65536)
        XCTAssertEqual(first.width, 60 * 65536)
        XCTAssertEqual(second.width, 50 * 65536)
    }

    func testSignedFractionalIndentIsAPlacementAndDoesNotShiftTheStoredGlyphs() throws {
        let (document, lines, _) = try replay(Array(repeating: "Alpha beta gamma delta.", count: 6).joined(separator: " "),
            preamble: #"\parshape=2 -7.125pt 60pt 9.375pt 50pt"#)
        XCTAssertGreaterThan(lines.count, 2)
        XCTAssertEqual(lines[0].shift, -466944)
        XCTAssertEqual(lines[1].shift, 614400)
        for line in lines {
            let content = try page(line)
            let original = document.pages[line.pageIndex].runs.filter { $0.ySP == line.baseline && $0.role == "body" }
            XCTAssertEqual(content.runs.map(\.texSlot), original.map(\.texSlot))
            XCTAssertEqual(content.runs.map(\.xSP), original.map { $0.xSP - line.originX })
        }
    }

    func testInlineMathRulesAndRaisedBoxesRetainTheirLocalCoordinates() throws {
        let (document, lines, _) = try replay(#"\noindent A $\frac{x}{y}$ \raise2pt\hbox{B}\rule{4pt}{2pt} C"#)
        let line = try XCTUnwrap(lines.first)
        XCTAssertEqual(lines.count, 1)
        let actual = try page(line)
        let original = document.pages[0]
        XCTAssertEqual(actual.runs.map(\.xSP), original.runs.map { $0.xSP - line.originX })
        XCTAssertEqual(actual.runs.map(\.ySP), original.runs.map { $0.ySP - line.baseline })
        XCTAssertEqual(actual.rules.map(\.xSP), original.rules.map { $0.xSP - line.originX })
        XCTAssertEqual(actual.rules.map(\.ySP), original.rules.map { $0.ySP - line.baseline })
        XCTAssertEqual(actual.rules.map(\.widthSP), original.rules.map(\.widthSP))
        XCTAssertEqual(actual.rules.map(\.heightSP), original.rules.map(\.heightSP))
    }

    func testWritesStayInsideLineMaterialAndMarksMigrateOnlyOnce() throws {
        let (document, lines, transitions) = try replay(#"\noindent A\mark{one}\write16{LINE:one} B\par C\write16{LINE:two}"#)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("LINE:") }, ["LINE:one", "LINE:two"])
        XCTAssertEqual(lines.flatMap(\.deferredOperations).count, 2)
        XCTAssertEqual(lines.flatMap(\.migrations).count, 1)
        let writes = transitions.flatMap(\.writes).map(\.id)
        for line in lines {
            let stored = try page(line)
            let ids = stored.rules.compactMap(\.deferredIO)
            XCTAssertEqual(ids, line.deferredOperations)
            for id in ids { XCTAssertEqual(writes.filter { $0 == id }.count, 1) }
        }
    }

    func testInsertionOrderSurvivesMarkTiesWithoutMovingWritesOrLeakingToNextLine() throws {
        let preamble = #"""
        \makeatletter
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \def\footnoterule{}\paperwidth=8.5in\paperheight=11in\textheight=550pt\onecolumn
        """#
        let note = #"\insert\footins{\hbox{Y}}"#
        let figure = #"\begin{figure}[p]F\end{figure}"#
        for (pair, order) in [(figure + note, "MFNMF"), (note + figure, "MNFMF")] {
            let body = #"\noindent B\mark{first}"# + pair
                + #"\write16{LINE:body}\mark{last}\begin{figure}[p]G\end{figure}\par\noindent C\par\clearpage"#
            let (document, lines, transitions) = try replay(body, preamble: preamble)
            let line = try XCTUnwrap(lines.first { !$0.deferredOperations.isEmpty })
            let kinds = line.migrations.map { mark -> String in
                switch mark {
                case .float: return "F"
                case .footnote: return "N"
                case .pageMark: return "M"
                default: return "?"
                }
            }
            XCTAssertEqual(kinds.joined(), order)
            XCTAssertEqual(lines.flatMap(\.migrations).count, kinds.count)
            XCTAssertEqual(try page(line).rules.compactMap(\.deferredIO), line.deferredOperations)
            XCTAssertEqual(line.deferredOperations.count, 1)
            let write = try XCTUnwrap(line.deferredOperations.first)
            XCTAssertEqual(transitions.flatMap(\.writes).filter { $0.id == write }.count, 1)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("LINE:") }, ["LINE:body"])
            XCTAssertTrue(try lines.contains { try page($0).runs.map(\.text).joined() == "C" && $0.migrations.isEmpty })
        }
    }

    func testInstallingALineKeepsTheDestinationFontAndSizeForFollowingText() throws {
        let (_, lines, _) = try replay(#"\noindent\itshape A"#)
        let line = try XCTUnwrap(lines.first)
        var layout = try ParagraphLayout.start(profile: .computerModern)
        try layout.consume(.fontFace(.bold))
        try layout.consume(.fontSelection(sizeSP: 12 * scaledPointsPerPoint, baselineSP: 14 * scaledPointsPerPoint))
        let box = try line.install(as: 40, in: &layout)
        let installed = try layout.storedBoxPage(box, role: "body")
        XCTAssertEqual(installed.runs.map(\.texFont), ["cmti10"])
        let next = try layout.build(EngineResult(events: [.text("B", line.source), .paragraph], inputs: [], messages: []))
        let body = next.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.texFont), ["cmbx12"])
        XCTAssertEqual(body.map(\.sizeSP), [12 * scaledPointsPerPoint])
    }

    func testAnInstalledLineCannotReplaceAnotherMaterialOrChangeItsFontProfile() throws {
        let (_, lines, _) = try replay("Ag")
        let line = try XCTUnwrap(lines.first)
        var layout = try ParagraphLayout.start(profile: .computerModern)
        _ = try line.install(as: 40, in: &layout)
        XCTAssertThrowsError(try line.install(as: 40, in: &layout)) {
            XCTAssertTrue(String(describing: $0).contains("material ID is already in use"))
        }
        var other = try ParagraphLayout.start(profile: .bundled)
        XCTAssertThrowsError(try line.install(as: 41, in: &other)) {
            XCTAssertTrue(String(describing: $0).contains("font profile does not match"))
        }
    }

    func testRawHorizontalUnpackingRemainsAnExplicitBoundary() throws {
        let (_, lines, _) = try replay("Ag")
        let line = try XCTUnwrap(lines.first)
        var layout = try ParagraphLayout.start(profile: .computerModern)
        let box = try line.install(as: 40, in: &layout)
        XCTAssertThrowsError(try layout.consume(.unpackHorizontalBox(box.material, writes: [:], line.source))) {
            XCTAssertTrue(String(describing: $0).contains("Missing unpacked horizontal box material"))
        }
    }

    func testPageCutsSelectOnlyTheirOwnLineMaterialsAndRebaseCarriedLines() throws {
        let source = #"\documentclass{baren}\pagestyle{empty}\raggedbottom\textwidth=80pt\textheight=36pt\begin{document}"#
            + Array(repeating: "Alpha bravo charlie delta echo foxtrot.", count: 9).joined(separator: " ")
            + #"\end{document}"#
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]), fontProfile: .computerModern)
        let events = try job.run("main.tex")
        var columns: [NativeColumnLineSlice] = []
        var layout = try ParagraphLayout.start(profile: .computerModern)
        layout.captureNativeColumnLines = { columns.append($0) }
        let document = try layout.build(events)
        XCTAssertEqual(columns.count, document.pages.count)
        XCTAssertGreaterThan(columns.count, 2)
        for (index, column) in columns.enumerated() {
            XCTAssertFalse(column.containsUnrepresentedBoxes)
            XCTAssertEqual(Set(column.lines.map(\.pageIndex)), [index])
            let original = document.pages[index].runs.filter { $0.role == "body" }
            var materialRuns: [GlyphRun] = []
            for line in column.lines {
                materialRuns += try page(line).runs.map { $0.offset(byX: line.originX, y: line.baseline) }
            }
            XCTAssertEqual(materialRuns.map(\.texSlot), original.map(\.texSlot), "page \(index)")
            XCTAssertEqual(materialRuns.map(\.xSP), original.map(\.xSP), "page \(index)")
            XCTAssertEqual(materialRuns.map(\.ySP), original.map(\.ySP), "page \(index)")
        }
    }

    func testOuterHBoxRetainsItsMaterialAndOuterVBoxRemainsExplicitlyIncomplete() throws {
        for (outer, complete) in [(#"\hbox{Outer}"#, true), (#"\vbox{\hbox{Outer}}"#, false)] {
            let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + outer
                + #"\noindent Body\end{document}"#
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source]), fontProfile: .computerModern)
            let events = try job.run("main.tex")
            var columns: [NativeColumnLineSlice] = []
            var layout = try ParagraphLayout.start(profile: .computerModern)
            layout.captureNativeColumnLines = { columns.append($0) }
            _ = try layout.build(events)
            let column = try XCTUnwrap(columns.first)
            XCTAssertEqual(column.selectedBoxCount, 2)
            XCTAssertEqual(column.lines.count, complete ? 2 : 1)
            XCTAssertEqual(column.containsUnrepresentedBoxes, !complete)
            if complete {
                let box = try XCTUnwrap(column.lines.first)
                let paragraph = try XCTUnwrap(column.lines.dropFirst().first)
                XCTAssertLessThan(box.width, paragraph.width)
                XCTAssertEqual(try page(box).runs.compactMap(\.texSlot), [79, 117, 116, 101, 114])
            }
        }
    }
}
