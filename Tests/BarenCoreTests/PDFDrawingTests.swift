import XCTest
@testable import BarenCore

final class PDFDrawingTests: XCTestCase {
    private func compile(_ body: String, profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# + body + "\n" + #"\end{document}"#],
            fontProfile: .computerModern, engineProfile: profile)
    }

    private func scaled(_ bp: Double) -> Int64 {
        Int64((bp * (72.27 / 72 * 65536)).rounded())
    }

    private func paint(_ ops: [PDFDrawing]) throws -> [PagePath] {
        let source = SourcePoint(file: "figure.pdf", line: 1, column: 1)
        let special = PGFSpecial(body: .pdfLiteral(ops), source: source)
        var page = BarenPage(widthSP: 12_000_000, heightSP: 12_000_000)
        page.rules = [PageRule(xSP: 100, ySP: 200, widthSP: 0, heightSP: 0, pgf: special)]
        page.paintOrder = [PaintStep(kind: "rule", index: 0)]
        var pages = [page]
        _ = try PGFDriver.resolve(&pages)
        return try XCTUnwrap(pages[0].paths)
    }

    func testLongCurvesUseOneDispatchAndStillChargePaintedSegments() throws {
        // Each segment is constructed once and charged again when painted.
        // A separate one-element PGF program per segment would count it a
        // third time. Keep the job-wide limit and the per-path limit.
        let curve = PDFDrawing.geometry(.curve([1, 2, 3, 4, 5, 6]))
        var path: [PDFDrawing] = [.geometry(.move([0, 0]))]
        path += Array(repeating: curve, count: 4095)
        path.append(.paint(.stroke, thenStroke: false))
        var ops: [PDFDrawing] = [.save]
        for _ in 0..<42 { ops += path }
        let paths = try paint(ops + [.restore])
        XCTAssertEqual(paths.count, 42)
        XCTAssertTrue(paths.allSatisfy { $0.segments.count == 4096 })
        for _ in 0..<20 { ops += path }
        XCTAssertThrowsError(try paint(ops + [.restore])) {
            XCTAssertTrue(String(describing: $0).contains("drawing work limit exceeded"))
        }
        let long = [.save, PDFDrawing.geometry(.move([0, 0]))] + Array(repeating: curve, count: 8192)
        XCTAssertThrowsError(try paint(long + [.paint(.stroke, thenStroke: false), .restore])) {
            XCTAssertTrue(String(describing: $0).contains("path limit exceeded"))
        }
    }

    func testFillAndStrokeOpacityAreIndependentAndScoped() throws {
        let both: [PDFDrawing] = [.geometry(.rectangle([1, 2, 0, 0])), .paint(.fill, thenStroke: true)]
        var ops: [PDFDrawing] = [.save, .opacity(0.2, stroke: false)]
        ops += both
        ops += [.save, .opacity(0.502, stroke: true), .opacity(0, stroke: false)]
        ops += both
        ops.append(.restore)
        ops += both
        ops.append(.opacity(1, stroke: false))
        ops += both
        ops.append(.restore)
        let paths = try paint(ops)
        XCTAssertEqual(paths.map(\.opacity), [0.2, nil, 0.502, 0.2, nil, nil, nil])
        XCTAssertEqual(paths[2].knockoutFill?.opacity, 0)
        XCTAssertEqual(paths[2].knockoutFill?.evenOdd, false)
        XCTAssertEqual(paths.compactMap(\.knockoutFill).count, 1)
        XCTAssertEqual(paths[0].style, .fill)
        XCTAssertEqual(paths[1].style, .stroke)
        for value in [-0.001, 1.001, .infinity, .nan] {
            XCTAssertThrowsError(try paint([.save, .opacity(value, stroke: false)] + both + [.restore])) {
                XCTAssertTrue(String(describing: $0).contains("Invalid PDF paint opacity"))
            }
        }
        let hatch = PDFDrawing.hatch(1, RGBComponents(packed: 0x004400))
        for stroke in [true, false] {
            XCTAssertThrowsError(try paint([.save, .opacity(0.5, stroke: stroke), hatch] + both + [.restore])) {
                XCTAssertTrue(String(describing: $0).contains("Transparent PDF hatching"))
            }
        }
    }

    func testKnockoutOnlyAppliesToCombinedPaint() throws {
        let rect = PDFDrawing.geometry(.rectangle([1, 2, 0, 0]))
        XCTAssertThrowsError(try compile(#"\pdfliteral{q /GS0 gs 1 2 4 6 re B Q}X"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported PDF drawing operator or operands: /GS0"), "\($0)")
        }
        XCTAssertThrowsError(try paint([.save, .opacity(0.5, stroke: true), rect,
                                        .paint(.fill, thenStroke: true), .restore])) {
            XCTAssertTrue(String(describing: $0).contains("PDF knockout fill"))
        }
        let paths = try paint([.save, .opacity(0.5, stroke: true), .opacity(0.25, stroke: false),
                               .color(RGBComponents(packed: 0xff0000), stroke: false),
                               rect, .paint(.evenOdd, thenStroke: true),
                               rect, .paint(.fill, thenStroke: false), rect, .paint(.stroke, thenStroke: false), .restore])
        XCTAssertEqual(paths.map(\.opacity), [0.5, 0.25, 0.5])
        let fill = try XCTUnwrap(paths.first?.knockoutFill)
        XCTAssertEqual(fill.rgb, 0xff0000)
        XCTAssertTrue(fill.evenOdd)
        XCTAssertEqual(fill.opacity, 0.25)
        XCTAssertEqual(paths.compactMap(\.knockoutFill).count, 1)
    }

    func testPDFPaintOrderStrokeFillAndClip() throws {
        let doc = try compile(#"""
        \pdfliteral{q 0 0 20 12 re W*}\pdfliteral{n}%
        \pdfliteral{0.1 0.2 0.3 rg 0 0 .25 0 K [.5 2] .25 d 1 J 2 j 9 M 1.5 w}%
        \def\rect{1 2 4 6 re B*}\pdfliteral{\rect\space Q}%
        """#)
        let page = doc.pages[0]
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.map(\.style), [.evenOdd, .stroke])
        XCTAssertEqual(paths[0].segments, paths[1].segments)
        XCTAssertEqual(paths[0].rgbComponents, try RGBComponents(red: 0.1, green: 0.2, blue: 0.3))
        XCTAssertEqual(paths[1].rgbComponents, try RGBComponents(red: 1, green: 1, blue: 0.75))
        XCTAssertEqual(paths[0].clips.count, 1)
        XCTAssertEqual(paths[0].clips, paths[1].clips)
        XCTAssertTrue(paths[0].clips[0].evenOdd)
        XCTAssertEqual(paths[0].segments.map(\.kind), [.move, .line, .line, .line, .close])
        let origin = paths[0].clips[0].segments[0].pointsSP
        XCTAssertEqual(paths[0].segments[2].pointsSP, [origin[0] + scaled(5), origin[1] - scaled(8)])
        XCTAssertEqual(paths[1].lineCap, 1)
        XCTAssertEqual(paths[1].lineJoin, 2)
        XCTAssertEqual(paths[1].miterLimit, 9)
        XCTAssertEqual(paths[1].widthSP, scaled(1.5))
        XCTAssertEqual(paths[1].dashSP, [scaled(0.5), scaled(2)])
        XCTAssertEqual(paths[1].dashPhaseSP, scaled(0.25))
        XCTAssertEqual(page.paintOrder?.filter { $0.kind == "path" }.map(\.index), [0, 1])
        XCTAssertFalse(try doc.classicDVI().isEmpty)
    }

    func testFinalEmptyStrokeDoesNotRepeatAMarkOrConsumeTheNextPath() throws {
        let baseline = try compile(#"""
            \pdfliteral{q 0 0 40 40 re W n 1 0 0 rg 0 0 1 RG 1 1 3 5 re B}%
            \pdfliteral{q Q 0 .5 0 RG 6 1 m 11 12 l S Q}X
            """#)
        let repeated = try compile(#"""
            \pdfliteral{q 0 0 40 40 re W n 1 0 0 rg 0 0 1 RG 1 1 3 5 re B}%
            \pdfliteral{S}\pdfliteral{q S Q 0 .5 0 RG 6 1 m 11 12 l S S Q}X
            """#)
        let paths = try XCTUnwrap(repeated.pages.first?.paths)
        XCTAssertEqual(paths, baseline.pages.first?.paths)
        XCTAssertEqual(paths.map(\.style), [.fill, .stroke, .stroke])
        XCTAssertEqual(paths[0].segments, paths[1].segments)
        XCTAssertNotEqual(paths[1].segments, paths[2].segments)
        XCTAssertEqual(paths[0].clips.count, 1)
        XCTAssertEqual(paths[0].clips, paths[2].clips)
        XCTAssertEqual(paths[2].rgbComponents, try RGBComponents(red: 0, green: 0.5, blue: 0))
        XCTAssertFalse(try repeated.classicDVI().isEmpty)
    }

    func testIsolatedStrokeStillRequiresDrawingStateAndACompletedClip() throws {
        let empty = try compile(#"\pdfliteral{q S Q}X"#)
        XCTAssertTrue(empty.pages[0].paths?.isEmpty ?? true)
        for input in ["S", "q S", "q 1 S Q", "q 0 0 1 2 re W* S n Q", "q W S Q",
                      "q S 0 1 l S Q", "q f Q", "q B Q", "q S B* Q"] {
            XCTAssertThrowsError(try compile(#"\pdfliteral{"# + input + "}X"), input)
        }
    }

    func testPGFArrowAndBalancedTextAtDifferentOrigin() throws {
        let page = try compile(#"""
        \pdfliteral{q 0 G 0 g .3985 w q 0 1 -1 0 2 5 cm}%
        \pdfliteral{q .31879 w [ ] 0 d 1 J 1 j -1 1 m -1 .9 0 .1 .3 0 c 0 -.1 -1 -.9 -1 -1 c S Q Q}%
        \setbox0=\hbox{\pdfliteral{q .25 g 1 0 0 1 1 3 cm}\rlap{X}\pdfliteral{Q}}%
        \rlap{\kern5pt\copy0}\pdfliteral{n Q}Y%
        """#).pages[0]
        let path = try XCTUnwrap(page.paths?.first)
        XCTAssertEqual(path.segments.map(\.kind), [.move, .curve, .curve])
        XCTAssertEqual(path.widthSP, scaled(0.31879))
        XCTAssertEqual(page.runs.map(\.text), ["X", "Y"])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0x404040, nil])
        XCTAssertEqual(page.runs[0].xSP - page.runs[1].xSP, 5 * 65536 + scaled(1))
        XCTAssertEqual(page.runs[0].ySP - page.runs[1].ySP, -scaled(3))
    }

    func testQuarterTurnsApplyToGlyphsAndWholeRuleRectanglesAtTheLiteralOrigin() throws {
        let label = #"\rlap{\kern3pt X\vrule width2pt height4pt depth1pt Y}"#
        let flat = try compile(label + "Z").pages[0]
        let origin = try XCTUnwrap(flat.runs.last)
        let rule = try XCTUnwrap(flat.rules.first)
        XCTAssertEqual(flat.runs.map(\.text), ["X", "Y", "Z"])
        for (matrix, turn) in [("0 1 -1 0", QuarterTurn.left), ("-1 0 0 -1", .half), ("0 -1 1 0", .right)] {
            let source = #"\pdfliteral{q "# + matrix + #" 2 5 cm 1 0 0 rg}"# + label + #"\pdfliteral{Q}Z"#
            let doc = try compile(source)
            let page = doc.pages[0]
            XCTAssertEqual(page.runs.map(\.text), ["X", "Y", "Z"])
            XCTAssertEqual(page.runs.map(\.quarterTurns), [turn, turn, nil])
            XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0xff0000, nil])
            func projected(_ x: Int64, _ y: Int64) -> (x: Int64, y: Int64) {
                let dx = x - origin.xSP, dy = y - origin.ySP
                let tx = origin.xSP + scaled(2), ty = origin.ySP - scaled(5)
                switch turn {
                case .left: return (tx + dy, ty - dx)
                case .half: return (tx - dx, ty - dy)
                case .right: return (tx - dy, ty + dx)
                case .zero: return (x, y)
                }
            }
            for i in 0..<2 {
                let expected = projected(flat.runs[i].xSP, flat.runs[i].ySP)
                XCTAssertEqual(page.runs[i].xSP, expected.x)
                XCTAssertEqual(page.runs[i].ySP, expected.y)
                XCTAssertEqual(page.runs[i].advanceSP, flat.runs[i].advanceSP)
            }
            XCTAssertEqual(page.runs[2].xSP, origin.xSP)
            XCTAssertEqual(page.runs[2].ySP, origin.ySP)
            let actual = try XCTUnwrap(page.rules.first)
            let a = projected(rule.xSP, rule.ySP)
            let b = projected(rule.xSP + rule.widthSP, rule.ySP + rule.heightSP)
            XCTAssertEqual(actual.xSP, min(a.x, b.x))
            XCTAssertEqual(actual.ySP, min(a.y, b.y))
            XCTAssertEqual(actual.widthSP, abs(a.x - b.x))
            XCTAssertEqual(actual.heightSP, abs(a.y - b.y))
            XCTAssertEqual(actual.fillRGB, 0xff0000)
            let dvi = String(decoding: try doc.classicDVI(), as: UTF8.self)
            XCTAssertTrue(dvi.contains("\(turn.rawValue * 90) neg rotate"))
        }
    }

    func testRotatedNestedPDFRestoreStillRequiresTheSavedOrigin() throws {
        let source = #"\pdfliteral{q 0 1 -1 0 0 0 cm q}X\pdfliteral{Q}Y\pdfliteral{Q}"#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("must return to its saved origin"), String(describing: $0))
        }
    }

    func testNestedPDFTextMatricesComposeBeforeTranslationAndRestoreIndependently() throws {
        let page = try compile(#"""
        \pdfliteral{q 0 1 -1 0 2 5 cm q 0 -1 1 0 3 4 cm}\rlap{X}%
        \pdfliteral{Q}\rlap{Y}\pdfliteral{Q}Z
        """#).pages[0]
        XCTAssertEqual(page.runs.map(\.quarterTurns), [nil, .left, nil])
        let last = try XCTUnwrap(page.runs.last)
        XCTAssertEqual(page.runs.map { $0.xSP - last.xSP }, [-scaled(2), scaled(2), 0])
        XCTAssertEqual(page.runs.map { $0.ySP - last.ySP }, [-scaled(8), -scaled(5), 0])
    }

    func testGraphicsInkIsRestoredForRulesAndTheLogicalColorStackSurvives() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\vrule width1pt height3pt}\wd0=0pt
        \pdfliteral{q .2 g}\copy0\pdfcolorstack0 push{.5 g .5 G}\copy0\pdfliteral{Q}\copy0%
        \pdfcolorstack0 pop\copy0%
        \pdfsave\pdfcolorstack0 push{.75 g .75 G}\copy0\pdfrestore\copy0\pdfcolorstack0 pop
        """#).pages[0]
        XCTAssertEqual(page.rules.map(\.fillRGB), [0x333333, 0x808080, nil, nil, 0xbfbfbf, nil])
    }

    func testDiscardedGraphicsAndCopiesOnlyPaintAtShipout() throws {
        let page = try compile(#"""
        \setbox1=\hbox{\pdfliteral{q .5 g 1 1 4 1 re f}}%
        \setbox0=\hbox{\pdfliteral{q 0 0 m 2 0 l S Q}}%
        \copy0\kern6pt\copy0%
        """#).pages[0]
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.map(\.style), [.stroke, .stroke])
        XCTAssertEqual(paths[1].segments[0].pointsSP[0] - paths[0].segments[0].pointsSP[0], 6 * 65536)
    }

    func testUnsupportedContentAndMalformedOperandsAreNotDrawn() throws {
        let point = SourcePoint(file: "literal", line: 1, column: 1)
        for text in ["", "q /F1 12 Tf Q", "BT (text) Tj ET", "/I Do", "/X gs", "BI", "q %comment",
                     "q 1e2 w Q", "q 0x1 w Q", "q . w Q", "q .0000000000001 w Q", "q 1.0000000001 g Q",
                     "q 2 g Q", "q 0 w Q", "q .2 J Q", "q 3 j Q", "q -1 M Q", "q 1 2 m 3 Q",
                     "q [1 -1] 0 d Q", "q [0 0] 1 d Q", "q [] [] 0 d Q", "q [-] 1 d Q",
                     "q [1 2] 0 w Q", "q 1 d Q", "q 1 0 0 0 0 0 cm Q", "q 1 2", "q [1 2]"] {
            XCTAssertThrowsError(try PDFDrawing.parse(text, at: point), text)
        }
    }

    func testRejectUnbalancedOrUnrepresentableDrawingState() {
        for value in ["Q", "q", "q 1 2 l S Q", "q 1 2 m Q", "q 0 1 m 1 w Q",
                      "q 1 2 m W Q", "q 0 0 3 4 re W S Q", "q W n Q",
                      "q 1 0 .2 1 0 0 cm 0 0 m 1 1 l S Q", String(repeating: "q ", count: 65)] {
            XCTAssertThrowsError(try compile(#"\pdfliteral{"# + value + "}X"), value)
        }
        for body in [#"\pdfliteral{q}\kern1pt\pdfliteral{Q}"#,
                     #"\pdfliteral{q}\pdfsave\pdfrestore\pdfliteral{Q}"#,
                     #"\pdfliteral{q 0 .99999 -.99999 0 0 0 cm}\rlap{X}\pdfliteral{Q}"#,
                     #"\pdfliteral{q -1 0 0 1 0 0 cm}\rlap{X}\pdfliteral{Q}"#,
                     #"\pdfliteral{q 1 0 .2 1 0 0 cm}\rlap{X}\pdfliteral{Q}"#,
                     #"\pdfliteral{q 0 1 -1 0 0 0 cm 1 2 m}\rlap{X}\pdfliteral{n Q}"#,
                     #"\pdfliteral{q 0 0 1 1 re W n}\rlap{X}\pdfliteral{Q}"#,
                     #"\pdfliteral direct{q Q}"#, #"\pdfliteral page{q Q}"#] {
            XCTAssertThrowsError(try compile(body), body)
        }
        XCTAssertThrowsError(try compile(#"\pdfliteral{q Q}"#, profile: .dvi))
    }
}
