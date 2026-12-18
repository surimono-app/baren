import XCTest
@testable import BarenCore

final class RotationTests: XCTestCase {
    private func start(_ angle: String = "90") -> String {
        #"\special{ps: gsave currentpoint currentpoint translate "# + angle
        + #" neg rotate neg exch neg exch translate}"#
    }
    private let end = #"\special{ps: currentpoint grestore moveto}"#
    private func compile(_ body: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# + body + #"\end{document}"#],
            fontProfile: .computerModern, engineProfile: .dvi, readerLayout: reader)
    }

    private func direct(_ body: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# + body + #"\end{document}"#],
            fontProfile: .computerModern, engineProfile: .pdfTeX, readerLayout: reader)
    }

    func testGraphicsStateAliasesUseTheOriginalPrimitiveAndRestoreBeforeText() throws {
        let box = #"\setbox0=\hbox{A\vrule width2pt height8pt depth2pt B}\wd0=0pt"#
        let aliases = #"\let\keep\pdfsave\let\turn\pdfsetmatrix\let\back\pdfrestore"#
        let transform = #"\def\leftturn{0 1 -1 0}\keep\turn{\leftturn}\copy0\back Z"#
        let actual = try direct(box + aliases + transform).pages[0]
        let expected = try direct(box + #"\pdfsave\pdfsetmatrix{0 1 -1 0}\copy0\pdfrestore Z"#).pages[0]
        XCTAssertEqual(actual.runs.map(\.quarterTurns), [.left, .left, nil])
        XCTAssertEqual(actual.runs.map(\.xSP), expected.runs.map(\.xSP))
        XCTAssertEqual(actual.runs.map(\.ySP), expected.runs.map(\.ySP))
        XCTAssertEqual(actual.rules.count, 1)
        XCTAssertEqual(actual.rules.map { [$0.xSP, $0.ySP, $0.widthSP, $0.heightSP] },
                       expected.rules.map { [$0.xSP, $0.ySP, $0.widthSP, $0.heightSP] })
        XCTAssertThrowsError(try direct(aliases + "\n\\keep\n\\turn\n0 1 -1 0\\back")) { error in
            let diagnostic = error as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.reason, "Expected a braced PDF matrix")
            XCTAssertEqual(diagnostic?.point.file, "main.tex")
            XCTAssertEqual(diagnostic?.point.line, 3)
            XCTAssertEqual(diagnostic?.point.column, 1)
        }
    }

    func testDirectGraphicsUseThePhysicalSaveOriginOfEachCopy() throws {
        let box = #"\setbox0=\hbox{A\vrule width2pt height8pt depth2pt B}\wd0=0pt"#
        let operation = #"\pdfsave\pdfsetmatrix{0 1 -1 0}\copy0\pdfrestore"#
        let reference = start() + #"\copy0"# + end
        let repeatBox = #"}\copy1\kern20pt\copy1 Z"#
        let preamble = box + #"\setbox1=\hbox{"#
        let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
            marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: 137)
        for frame in [nil, reader] {
            let actual = try direct(preamble + operation + repeatBox, reader: frame).pages[0]
            let expected = try compile(preamble + reference + repeatBox, reader: frame).pages[0]
            XCTAssertEqual(actual.runs.map(\.quarterTurns), [.left, .left, .left, .left, nil])
            XCTAssertEqual(actual.runs.map(\.xSP), expected.runs.map(\.xSP))
            XCTAssertEqual(actual.runs.map(\.ySP), expected.runs.map(\.ySP))
            XCTAssertEqual(actual.rules.map(\.widthSP), expected.rules.map(\.widthSP))
            XCTAssertEqual(actual.rules.map(\.heightSP), expected.rules.map(\.heightSP))
            XCTAssertEqual(actual.rules.map(\.xSP), expected.rules.map(\.xSP))
            XCTAssertEqual(actual.rules.map(\.ySP), expected.rules.map(\.ySP))
        }
    }

    func testDirectMatrixCompositionAndDiscardedState() throws {
        let page = try direct(#"""
        \setbox0=\hbox{AB}\wd0=0pt\setbox1=\hbox{\pdfsave X}
        \def\leftturn{-.0 +01.0 -1. 00}\pdfsave\pdfsetmatrix{\leftturn}\copy0%
        \pdfsave\pdfsetmatrix{0 -1 1 0}\copy0\pdfrestore%
        \pdfsetmatrix{0 1 -1 0}\copy0\pdfrestore Z
        """#).pages[0]
        XCTAssertEqual(page.runs.map(\.text).joined(), "ABABABZ")
        XCTAssertEqual(page.runs.map(\.quarterTurns), [.left, .left, nil, nil, .half, .half, nil])
        XCTAssertTrue(page.rules.isEmpty)
    }

    func testDirectGraphicsTravelWithAnExplicitlyShippedBox() throws {
        let setup = #"""
        \documentclass{baren}\begin{document}
        \setbox2\hbox{A}\wd2=0pt
        \def\turn{\pdfsave\pdfsetmatrix{0 1 -1 0}\copy2\pdfrestore}
        """#
        for (action, input) in [
            (#"\setbox0=\box255\shipout\vbox{\hbox{\turn}}\shipout\hbox{B}"#, "X"),
            (#"\shipout\copy255\shipout\hbox{B}\setbox0=\box255"#, #"\turn"#)
        ] {
            let source = setup + #"{\output{"# + action + #"}\hbox{"# + input + #"}\penalty-10000}\end{document}"#
            let pages = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                fontProfile: .computerModern, engineProfile: .pdfTeX).pages
            XCTAssertEqual(pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
            XCTAssertEqual(pages.flatMap(\.runs).map(\.quarterTurns), [.left, nil])
        }
    }

    func testDirectGraphicsCannotEscapeVerticalLists() {
        for (body, reason) in [
            (#"\setbox0\vbox{\pdfsave\pdfsetmatrix{0 1 -1 0}\hbox{A}\pdfrestore}\copy0"#, "packed vbox"),
            (#"\pdfsave\hbox{A}\pdfrestore"#, "requires a horizontal list"),
            (#"\output{\shipout\box255}\hbox{Z}\pdfsave\hbox{A}\pdfrestore\penalty-10000"#, "requires a horizontal list"),
            (#"\output{\setbox0=\box255\shipout\hbox{\pdfsave X}}\hbox{A}\penalty-10000"#, "Unclosed graphics rotation")
        ] {
            let source = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                fontProfile: .computerModern, engineProfile: .pdfTeX)) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }

    func testPDFUniformScaleAtMovingOriginAndQuarterTurnMatchDVI() throws {
        let box = #"\setbox0=\hbox{A\vrule width2pt height8pt depth2pt B}\wd0=0pt"#
        let first = box + #"\setbox1=\hbox{"#
        let last = #"}\copy1\kern40pt\copy1 Z"#
        let pdf = #"\pdfsave\kern3pt\pdfsetmatrix{.5 -0 +0. 0.50}\pdfsetmatrix{0 1 -1 0}\copy0\kern-3pt\pdfrestore"#
        let scale = #"\special{ps: currentpoint currentpoint translate 0.5 .5 scale neg exch neg exch translate}"#
        let unscale = #"\special{ps: currentpoint currentpoint translate 1 .5 div 1 .5 div scale neg exch neg exch translate}"#
        let dvi = #"\kern3pt"# + scale + start() + #"\copy0"# + end + unscale + #"\kern-3pt"#
        let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
            marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: 137)
        for frame in [nil, reader] {
            let actual = try direct(first + pdf + last, reader: frame).pages[0]
            let expected = try compile(first + dvi + last, reader: frame).pages[0]
            XCTAssertEqual(actual.runs.map(\.text), ["A", "B", "A", "B", "Z"])
            XCTAssertEqual(actual.runs.map(\.quarterTurns), [.left, .left, .left, .left, nil])
            XCTAssertEqual(actual.runs.map(\.xSP), expected.runs.map(\.xSP))
            XCTAssertEqual(actual.runs.map(\.ySP), expected.runs.map(\.ySP))
            XCTAssertEqual(actual.runs.map(\.sizeSP), expected.runs.map(\.sizeSP))
            XCTAssertEqual(actual.runs.map(\.advanceSP), expected.runs.map(\.advanceSP))
            XCTAssertEqual(actual.rules.map(\.xSP), expected.rules.map(\.xSP))
            XCTAssertEqual(actual.rules.map(\.ySP), expected.rules.map(\.ySP))
            XCTAssertEqual(actual.rules.map(\.widthSP), expected.rules.map(\.widthSP))
            XCTAssertEqual(actual.rules.map(\.heightSP), expected.rules.map(\.heightSP))
        }
    }

    func testPDFNestedScalesUseTheSavedTransformAndRestoreInk() throws {
        let page = try direct(#"""
        \setbox0=\hbox{A}\wd0=0pt
        \pdfsave\pdfsetmatrix{2 0 0 2.}\copy0
        \pdfsave\pdfsetmatrix{.50 0 0 .5}\pdfcolorstack0 push{.5 g .5 G}\copy0\pdfrestore
        \copy0\pdfrestore\copy0\pdfcolorstack0 pop
        """#).pages[0]
        XCTAssertEqual(page.runs.map(\.sizeSP), [20, 10, 20, 10].map { Int64($0) * 65536 })
        XCTAssertEqual(page.runs.map(\.fillRGB), [nil, 0x808080, nil, nil])
    }

    func testDirectGraphicsRejectOtherTransformsAndInvalidScopes() {
        for (body, reason) in [
            (#"\pdfrestore"#, "without a saved rotation"),
            (#"\pdfsave X"#, "Unclosed graphics rotation"),
            (#"\pdfsave X\pdfrestore"#, "different position"),
            (#"\pdfsetmatrix{1 0 0 1}"#, "requires a saved graphics state"),
            (#"\pdfsetmatrix 1"#, "braced PDF matrix"),
            (#"\pdfsetmatrix{.5 0 0 .5}"#, "requires a saved graphics state"),
            (#"\pdfsave\pdfsetmatrix{-.5 0 0 -.5}\pdfrestore"#, "quarter-turn"),
            (#"\pdfsave\pdfsetmatrix{0 0 0 0}\pdfrestore"#, "quarter-turn"),
            (#"\pdfsave\pdfsetmatrix{2 0 0 2.01}\pdfrestore"#, "quarter-turn"),
            (#"\pdfsave\pdfsetmatrix{.1234567890123456789 0 0 .1234567890123456789}\pdfrestore"#, "quarter-turn"),
            (#"\pdfsetmatrix{1 0 0 0.999999999999999999999999}"#, "quarter-turn"),
            (#"\pdfsetmatrix{1 0 1 1}"#, "quarter-turn"),
            (#"\pdfsetmatrix{1 0 0 -1}"#, "quarter-turn"),
            (#"\pdfsetmatrix{0 -1 1 0 0 0}"#, "quarter-turn"),
            (#"\pdfsetmatrix{1 0 0 .}"#, "quarter-turn"),
            (#"\pdfsetmatrix{1 0 0 1e0}"#, "quarter-turn"),
            (#"\pdfsetmatrix{1 0 0 1."# + String(repeating: "0", count: 1025) + "}", "quarter-turn"),
            (String(repeating: #"\pdfsave "#, count: 65), "rotation stack limit"),
            (start() + "X" + end, "DVI specials"),
            (#"\setbox0=\vbox{\special{color push rgb 1 0 0}}X"#, "DVI specials"),
            (#"\pdfoutput=0 X"#, "Changing the pdftex profile")
        ] {
            XCTAssertThrowsError(try direct("Z" + body + " Y")) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }

    func testQuarterTurnsRotateGlyphAxesAndRuleCorners() throws {
        let body = #"A\vrule width2pt height8pt depth2pt B"#
        let plain = try compile(body).pages[0]
        let origin = try XCTUnwrap(plain.runs.first)
        for (angle, turn) in [("90", QuarterTurn.left), ("180", .half), ("-90", .right), ("450", .left)] {
            let page = try compile(start(angle) + body + end).pages[0]
            XCTAssertEqual(page.runs.count, plain.runs.count)
            for (a, b) in zip(plain.runs, page.runs) {
                let expected = turn.vector(a.xSP - origin.xSP, a.ySP - origin.ySP)
                XCTAssertEqual(b.xSP, origin.xSP + expected.x)
                XCTAssertEqual(b.ySP, origin.ySP + expected.y)
                XCTAssertEqual(b.quarterTurns, turn)
                XCTAssertEqual(b.advanceSP, a.advanceSP)
            }
            let rule = try XCTUnwrap(page.rules.first)
            let unrotated = try XCTUnwrap(plain.rules.first)
            XCTAssertEqual(rule.widthSP, turn == .half ? unrotated.widthSP : unrotated.heightSP)
            XCTAssertEqual(rule.heightSP, turn == .half ? unrotated.heightSP : unrotated.widthSP)
            XCTAssertEqual(page.rules.count, 1)
        }
    }

    func testNestedCopiedAndDiscardedBoxesKeepPhysicalScope() throws {
        let box = start() + "A" + start("-90") + "B" + end + "C" + end
        let page = try compile(#"\setbox0=\hbox{"# + box + #"}\setbox1=\hbox{"# + start() + #"X}\copy0\kern20pt\copy0 Z"#).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "A", "B", "C", "Z"])
        XCTAssertEqual(page.runs.map(\.quarterTurns), [.left, nil, .left, .left, nil, .left, nil])
        XCTAssertEqual(page.runs[4].xSP - page.runs[1].xSP, page.runs[3].xSP - page.runs[0].xSP)
        XCTAssertEqual(page.runs[4].ySP, page.runs[1].ySP)
        XCTAssertTrue(page.rules.isEmpty)
        XCTAssertEqual(page.paintOrder?.count, page.runs.count)
    }

    func testNavigationFollowsTheSamePhysicalTransform() throws {
        let body = #"A\kern10pt\hypertarget{target}{B}\href{https://example.org}{CD}"#
        let plainDocument = try compile(body)
        let plain = plainDocument.pages[0]
        let document = try compile(start() + body + end)
        let page = document.pages[0], origin = plain.runs[0]
        let before = try XCTUnwrap(plain.anchors.first), after = try XCTUnwrap(page.anchors.first)
        XCTAssertEqual(after.xSP, origin.xSP + before.ySP - origin.ySP)
        XCTAssertEqual(after.ySP, origin.ySP - before.xSP + origin.xSP)
        XCTAssertEqual(page.runs.filter { $0.link != nil }.map(\.quarterTurns), [.left, .left])
        let dvi = String(decoding: try document.classicDVI(), as: UTF8.self)
        XCTAssertTrue(dvi.contains("/DEST pdfmark"))
        XCTAssertTrue(dvi.contains("/Subtype /Link /ANN pdfmark"))
        XCTAssertEqual(dvi.components(separatedBy: "90 neg rotate").count - 1, page.runs.count)
        func rectangles(_ data: String, heightSP: Int64) throws -> [[Double]] {
            try data.components(separatedBy: "/Rect [").dropFirst().map { record in
                let fields = record.prefix(while: { $0 != "]" }).split(separator: " ")
                let operands = try XCTUnwrap(fields.count == 16 ? fields : nil, "Invalid generated rectangle")
                let indexes = [0, 3, 4, 8, 11, 12]
                let operators = operands.enumerated().filter { !indexes.contains($0.offset) }.map { String($0.element) }
                XCTAssertEqual(operators, ["72", "sub", "sub", "72", "sub", "72", "sub", "sub", "72", "sub"])
                let values = try indexes.map { try XCTUnwrap(Double(operands[$0])) }
                let media = Double(heightSP) * 7200.0 / (7227 * 65536)
                XCTAssertEqual(values[1], media, accuracy: 0.00001)
                XCTAssertEqual(values[4], media, accuracy: 0.00001)
                // Compare the nominal View operands independently of device rounding.
                return [values[0], values[2], values[3], values[5]]
            }
        }
        let unrotated = try XCTUnwrap(rectangles(String(decoding: try plainDocument.classicDVI(), as: UTF8.self),
                                                 heightSP: plain.mediaHeightSP ?? plain.heightSP).first)
        let rotated = try rectangles(dvi, heightSP: page.mediaHeightSP ?? page.heightSP)
        XCTAssertEqual(rotated.count, 2)
        let bp = 7200.0 / (7227 * 65536)
        let ox = Double(origin.xSP) * bp, oy = Double(page.heightSP - origin.ySP) * bp
        let expected = [ox - (unrotated[3] - oy), oy + (unrotated[0] - ox),
                        ox - (unrotated[1] - oy), oy + (unrotated[2] - ox)]
        let union = [rotated.map { $0[0] }.min()!, rotated.map { $0[1] }.min()!,
                     rotated.map { $0[2] }.max()!, rotated.map { $0[3] }.max()!]
        // DVI pdfmark coordinates are serialized to five decimal places.
        for (actual, value) in zip(union, expected) { XCTAssertEqual(actual, value, accuracy: 0.00002) }
    }

    func testUnrotatedAnchorsKeepTheLegacyImplicitPaintOrder() throws {
        for body in [#"\hypertarget{target}{AB}"#,
                     #"\setbox0=\hbox{\hypertarget{target}{AB}}\copy0"#,
                     #"\hypertarget{target}{AB}\write-1{anchor}"#] {
            let page = try compile(body).pages[0]
            XCTAssertEqual(page.anchors.map(\.id), ["target"])
            XCTAssertNil(page.paintOrder)
            XCTAssertTrue(page.rules.isEmpty)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(page)) as? [String: Any])
            XCTAssertNil(json["paintOrder"])
            XCTAssertNil(json["anchorOnlyPaintOrder"])
        }
        // Existing color tracking remains explicit even when its final ink
        // happens to have the default run order.
        let colored = try compile(#"\special{color push rgb 1 0 0}\hypertarget{target}{A}\special{color pop}"#).pages[0]
        XCTAssertNotNil(colored.paintOrder)
        XCTAssertEqual(colored.runs.first?.fillRGB, 0xff0000)
    }

    func testAnchorsBeforeInsideAndAfterCopiedRotationKeepTheirPositions() throws {
        let setup = #"\setbox0=\hbox{B\kern7pt\hypertarget{inside}{C}}"#
        let before = #"\hypertarget{before}{A}\kern10pt"#
        let after = #"\kern10pt\hypertarget{after}{D}"#
        for pageBreak in ["", #"\par\newpage\noindent "#] {
            let plain = try compile(setup + before + pageBreak + #"\copy0"# + after)
            let rotated = try compile(setup + before + pageBreak + start() + #"\copy0"# + end + after)
            XCTAssertEqual(rotated.pages.count, plain.pages.count)
            let origin = try XCTUnwrap(plain.pages.last?.runs.first(where: { $0.text == "B" }))
            let anchors = Dictionary(uniqueKeysWithValues: plain.pages.flatMap(\.anchors).map { ($0.id, $0) })
            for actual in rotated.pages.flatMap(\.anchors) {
                let original = try XCTUnwrap(anchors[actual.id])
                if actual.id == "inside" {
                    XCTAssertEqual(actual.xSP, origin.xSP + original.ySP - origin.ySP)
                    XCTAssertEqual(actual.ySP, origin.ySP - original.xSP + origin.xSP)
                } else {
                    XCTAssertEqual(actual.xSP, original.xSP)
                    XCTAssertEqual(actual.ySP, original.ySP)
                }
            }
            XCTAssertTrue(rotated.pages.allSatisfy { $0.rules.isEmpty })
            if !pageBreak.isEmpty { XCTAssertNil(rotated.pages[0].paintOrder) }
        }
    }

    func testPackedAnchorOrdersSurviveRebasingIntoARotation() throws {
        var child = BarenPage(widthSP: 0, heightSP: 0)
        child.anchors = [PageAnchor(id: "packed", xSP: 10, ySP: 20)]
        child.rules = [PageRule(xSP: 10, ySP: 20, widthSP: 0, heightSP: 0, rotationAnchorID: "packed")]
        child.trackPaintOrder(forAnchorsOnly: true)
        var ordinary = BarenPage(widthSP: 1000, heightSP: 1000)
        ordinary.appendContents(of: child, x: 100, y: 200)
        XCTAssertNotNil(ordinary.paintOrder)
        XCTAssertTrue(ordinary.anchorOnlyPaintOrder)
        var unrotated = [ordinary]
        try PageRotation.resolve(&unrotated, imagePaths: [:])
        XCTAssertNil(unrotated[0].paintOrder)
        XCTAssertTrue(unrotated[0].rules.isEmpty)
        XCTAssertTrue(unrotated[0].runs.isEmpty)
        XCTAssertEqual(unrotated[0].anchors[0].xSP, 110)
        XCTAssertEqual(unrotated[0].anchors[0].ySP, 220)

        let source = SourcePoint(file: "packed.tex", line: 1, column: 1)
        let begin = try XCTUnwrap(PGFSpecial.parse("ps: gsave currentpoint currentpoint translate 90 neg rotate neg exch neg exch translate", at: source))
        let restore = try XCTUnwrap(PGFSpecial.parse("ps: currentpoint grestore moveto", at: source))
        var outer = BarenPage(widthSP: 1000, heightSP: 1000)
        outer.rules = [PageRule(xSP: 100, ySP: 200, widthSP: 0, heightSP: 0, pgf: begin)]
        outer.trackPaintOrder()
        // Use the already rebased, still unresolved material to model another
        // enclosing float/column placement before the physical page is final.
        outer.appendContents(of: ordinary, x: 30, y: 40)
        outer.paintOrder?.append(PaintStep(kind: "rule", index: outer.rules.count))
        outer.rules.append(PageRule(xSP: 100, ySP: 200, widthSP: 0, heightSP: 0, pgf: restore))
        var pages = [outer]
        try PageRotation.resolve(&pages, imagePaths: [:])
        XCTAssertEqual(pages[0].anchors[0].xSP, 160)
        XCTAssertEqual(pages[0].anchors[0].ySP, 160)
        XCTAssertTrue(pages[0].rules.isEmpty)
    }

    func testRollbackToAnEarlierPageCutPreservesAnchorChronologyAndOrderOrigin() throws {
        let anchor = #"\hypertarget{target}{B}"#
        let colored = anchor + #"\special{color push rgb 1 0 0}C\special{color pop}"#
        let cases: [(body: String, explicitOrder: [Bool], color: Bool, rotated: Bool)] = [
            (anchor + "C", [false, false], false, false),
            (colored, [true, true], true, false),
            (#"\setbox0=\hbox{"# + colored + #"}\copy0"#, [true, true], true, false),
            (anchor + #"\write-1{ANCHOR-ROLLBACK}C"#, [true, false], false, false),
            (anchor + start() + "C" + end, [true, true], false, true)
        ]
        for height in [25, 35] {
            for item in cases {
                // Overflow must return to the candidate after A, rather than
                // merely starting a page at an explicit newpage command.
                let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\vsize="#
                    + String(height) + #"pt\noindent A\par\vskip0pt plus1fil\penalty-9999\noindent "#
                    + item.body + #"\par\noindent D\par\noindent E\par\noindent F\par\end{document}"#
                let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                    fontProfile: .computerModern, engineProfile: .dvi)
                XCTAssertEqual(document.pages.map { $0.runs.map(\.text) }, [["A"], ["B", "C", "D", "E", "F"]])
                XCTAssertEqual(document.pages.map { $0.paintOrder != nil }, item.explicitOrder)
                XCTAssertEqual(document.pages.map { $0.anchors.map(\.id) }, [[], ["target"]])
                let target = try XCTUnwrap(document.pages.last?.anchors.first)
                XCTAssertEqual(target.xSP, 25 * 65536)
                XCTAssertEqual(target.ySP, 45 * 65536)
                let c = try XCTUnwrap(document.pages.last?.runs.first { $0.text == "C" })
                XCTAssertEqual(c.fillRGB, item.color ? 0xff0000 : nil)
                XCTAssertEqual(c.quarterTurns, item.rotated ? .left : nil)
                XCTAssertNoThrow(try document.classicDVI())
            }
        }
    }

    func testPGFPathsAndClipsRotateAfterTheirOwnTransform() throws {
        let picture = #"\special{ps: }\special{ps::[begin]}\special{ps:: pgfo 4 8 0 0 pgfe clip newpath [1 0 0 1 2 3] concat 0 0 moveto 5 7 lineto pgfstr pgfc}\special{ps::[end]}"#
        let original = try compile("A" + picture).pages[0]
        let rotated = try compile(start() + "A" + picture + end).pages[0]
        let origin = original.runs[0]
        let path = try XCTUnwrap(original.paths?.first), result = try XCTUnwrap(rotated.paths?.first)
        func transformed(_ segments: [PagePath.Segment]) -> [PagePath.Segment] {
            segments.map { item in
                var copy = item
                for i in stride(from: 0, to: item.pointsSP.count, by: 2) {
                    copy.pointsSP[i] = origin.xSP + item.pointsSP[i+1] - origin.ySP
                    copy.pointsSP[i+1] = origin.ySP - item.pointsSP[i] + origin.xSP
                }
                return copy
            }
        }
        XCTAssertEqual(result.segments, transformed(path.segments))
        XCTAssertEqual(result.clips[0].segments, transformed(path.clips[0].segments))
        XCTAssertEqual(result.widthSP, path.widthSP)
        XCTAssertThrowsError(try compile(#"\special{ps: }\special{ps::[begin]}"# + start() + end + #"\special{ps::[end]}"#))
    }

    func testReaderFrameAndJSONPreserveOrientation() throws {
        let reader = ReaderPageLayout(paperWidthMM: 120, paperHeightMM: 160,
            marginsMM: .init(top: 10, right: 10, bottom: 10, left: 10), textScalePercent: 150)
        let result = try compile(start() + "ABC" + end, reader: reader)
        let copy = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(result))
        XCTAssertEqual(copy.pages[0].runs.map(\.quarterTurns), [.left, .left, .left])
        XCTAssertEqual(copy.pages[0].runs[0].offset(byX: 10, y: 20).quarterTurns, .left)
    }

    func testNonOrthogonalAndUnbalancedScopesAreDiagnostics() throws {
        for (body, message) in [
            (start("45") + "A" + end, "exact multiple of 90"),
            (start("90.0000000000000000000001") + "A" + end, "exact multiple of 90"),
            (start("nan") + "A" + end, "Unsupported graphics rotation"),
            (start("360090") + "A" + end, "Unsupported graphics rotation"),
            (end + "A", "restore without a saved rotation"),
            (start() + "A", "Unclosed graphics rotation"),
            (start() + "A\\newpage B" + end, "Unclosed graphics rotation")
        ] {
            XCTAssertThrowsError(try compile(body)) { XCTAssertTrue(String(describing: $0).contains(message), String(describing: $0)) }
        }
        XCTAssertTrue(try compile(start("0") + "A" + end).pages[0].runs.allSatisfy { $0.quarterTurns == nil })
    }

    func testProtocolUsesASCIIWhitespaceAndBoundsBothMarkers() throws {
        let source = SourcePoint(file: "main.tex", line: 1, column: 1)
        let begin = "ps: gsave currentpoint currentpoint translate 90 neg rotate neg exch neg exch translate"
        let restore = "ps: currentpoint grestore moveto"
        for marker in [begin, restore] {
            for separator in [" ", "\t", "\n", "\r", "\u{000c}", "\r\n"] {
                XCTAssertNotNil(try GraphicsTransformSpecial.parse(marker.replacingOccurrences(of: " ", with: separator), at: source))
            }
            for separator in ["\u{00a0}", "\u{2003}", "\u{2028}", "\u{0085}"] {
                XCTAssertThrowsError(try GraphicsTransformSpecial.parse(marker.replacingOccurrences(of: " ", with: separator), at: source)) {
                    XCTAssertTrue(String(describing: $0).contains("Non-ASCII"))
                }
                // A non-ASCII prefix must not be stripped into a valid marker.
                XCTAssertNil(try GraphicsTransformSpecial.parse(separator + marker, at: source))
            }
            XCTAssertNotNil(try GraphicsTransformSpecial.parse(marker + String(repeating: " ", count: 1024 - marker.utf8.count), at: source))
            XCTAssertThrowsError(try GraphicsTransformSpecial.parse(marker + String(repeating: " ", count: 1025 - marker.utf8.count), at: source)) {
                XCTAssertTrue(String(describing: $0).contains("exceeds size limit"))
            }
        }
    }

    private func compatibilityDriver(_ body: String, options: String = "", global: String = "",
                                     selector: String = #"\def\Gin@driver{dvips.def}"#,
                                     profile: BarenEngineProfile = .standard) throws -> PageDocument {
        let preamble = #"\documentclass"# + global + #"{baren}\usepackage"# + options + #"{graphics}\pagestyle{empty}"#
        let source = preamble + #"\begin{document}\noindent "# + body + #"\end{document}"#
        let graphics = #"\DeclareOption*{}\ProcessOptions\relax "# + selector + #"\input{dvips.def}"#
            + #"\let\turnStart\Grot@start\let\turnEnd\Grot@end"#
        let driver = #"\def\Grot@start{"# + start() + #"}\def\Grot@end{"# + end + "}"
            + #"\def\Gin@PS@raw#1{\special{ps: #1}}"#
        return try Baren.compile(entry: "main.tex",
            files: ["main.tex": source, "graphics.sty": graphics, "dvips.def": driver],
            fontProfile: .computerModern, engineProfile: profile)
    }

    func testStandardProfileAcceptsDriverRotationThroughSavedBoxesAndAliases() throws {
        let doc = try compatibilityDriver(
            #"\let\save\turnStart\setbox0=\hbox{\save AB\turnEnd}\copy0 X\box0"#)
        XCTAssertEqual(doc.inputs, ["main.tex", "graphics.sty", "dvips.def"])
        let runs = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(runs.map(\.text).joined(), "ABXAB")
        XCTAssertEqual(runs.map(\.quarterTurns), [.left, .left, nil, .left, .left])
    }

    func testStandardProfileRequiresTheLiveDriverAndRejectsRawSpecials() throws {
        let pair = #"\turnStart AB\turnEnd"#
        for option in ["[dvips]", "[xdvi]", "[oztex]"] {
            XCTAssertThrowsError(try compatibilityDriver(pair, options: option)) {
                XCTAssertTrue(String(describing: $0).contains("requires the latex DVI profile"), String(describing: $0))
            }
        }
        XCTAssertThrowsError(try compatibilityDriver(pair, global: "[dvips]")) {
            XCTAssertTrue(String(describing: $0).contains("requires the latex DVI profile"), String(describing: $0))
        }
        for selector in [#"\def\Gin@driver{other.def}"#, #"\def\Gin@driver#1{dvips.def}"#,
                         #"\def\Gin@driver{\errmessage{Do not expand}}"#, ""] {
            XCTAssertThrowsError(try compatibilityDriver(pair, selector: selector)) {
                XCTAssertTrue(String(describing: $0).contains("requires the latex DVI profile"), String(describing: $0))
            }
        }
        for raw in [start() + "AB" + end, start() + #"\turnEnd"#, #"\turnStart X"# + end] {
            XCTAssertThrowsError(try compatibilityDriver(raw)) {
                XCTAssertTrue(String(describing: $0).contains("requires the latex DVI profile"), String(describing: $0))
            }
        }
        let viaRawHook = #"\makeatletter\Gin@PS@raw{gsave currentpoint currentpoint translate 90 neg rotate neg exch neg exch translate}AB\Gin@PS@raw{currentpoint grestore moveto}"#
        XCTAssertThrowsError(try compatibilityDriver(viaRawHook)) {
            XCTAssertTrue(String(describing: $0).contains("requires the latex DVI profile"), String(describing: $0))
        }
        XCTAssertEqual(try compatibilityDriver(viaRawHook, profile: .dvi).pages[0].runs.map(\.quarterTurns),
                       [.left, .left])
        XCTAssertThrowsError(try compatibilityDriver(pair, profile: .pdfTeX)) {
            XCTAssertTrue(String(describing: $0).contains("DVI specials are unsupported"))
        }
    }

    // Raw directives in the document never select a graphics driver.
    func testRotationRequiresTheExplicitDVIProfile() throws {
        let source = #"\documentclass{baren}\begin{document}\noindent "# + start() + "AB" + end + #"\end{document}"#
        for profile in [BarenEngineProfile.standard, .pTeX, .upTeX] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                fontProfile: .computerModern, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("requires the latex DVI profile"), String(describing: $0))
            }
        }
        XCTAssertEqual(try compile(start() + "AB" + end).pages[0].runs.map(\.quarterTurns), [.left, .left])
    }
}
