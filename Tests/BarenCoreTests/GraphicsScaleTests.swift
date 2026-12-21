import XCTest
@testable import BarenCore

final class GraphicsScaleTests: XCTestCase {
    private func clippedPath(left: Int64 = 20, evenOdd: Bool = false) -> PagePath {
        func rectangle(_ x: Int64) -> [PagePath.Segment] {
            [.init(kind: .move, pointsSP: [x, 10]), .init(kind: .line, pointsSP: [x + 50, 10]),
             .init(kind: .line, pointsSP: [x + 50, 30]), .init(kind: .line, pointsSP: [x, 30]),
             .init(kind: .close, pointsSP: [])]
        }
        return PagePath(style: .fill, segments: rectangle(5), rgb: 0, widthSP: 0, lineCap: 0,
                        lineJoin: 0, miterLimit: 10, dashSP: [], dashPhaseSP: 0,
                        clips: [.init(evenOdd: evenOdd, segments: rectangle(left))])
    }

    private func clippedPage(_ operations: [GraphicsTransformSpecial.Body?],
                             clip: PagePath) throws -> [PagePath] {
        let at = SourcePoint(file: "art.tex", line: 1, column: 1)
        var page = BarenPage(widthSP: 1000, heightSP: 1000, paintOrder: [], paths: [])
        var paths = [PagePath]()
        for operation in operations {
            if let operation {
                let special = PGFSpecial(body: .pageTransform(.init(body: operation, source: at)), source: at)
                page.paintOrder?.append(.init(kind: "rule", index: page.rules.count))
                page.rules.append(PageRule(xSP: 0, ySP: 0, widthSP: 0, heightSP: 0, pgf: special))
            } else {
                page.paintOrder?.append(.init(kind: "path", index: paths.count))
                paths.append(clip)
            }
        }
        page.paths = paths
        var pages = [page]
        try PageRotation.resolve(&pages, imagePaths: [0: Set(paths.indices)])
        return try XCTUnwrap(pages[0].paths)
    }

    func testClipPlacementTracksBothTransformsAndRestores() throws {
        let scale = try XCTUnwrap(GraphicsScale("2"))
        let image = try XCTUnwrap(PDFRasterMatrix("3 0 0 4"))
        var paths = try clippedPage([nil, .beginScale(scale), nil, nil, .endScale(scale), nil,
                                     .pdfSave, .imageMatrix(image), nil, nil, .end, nil], clip: clippedPath())
        XCTAssertEqual(paths.map { $0.clips[0].segments[0].pointsSP },
                       [[20, 10], [40, 20], [40, 20], [20, 10], [60, 40], [60, 40], [20, 10]])
        paths[1].clips[0].segments[0].pointsSP[0] = 99
        XCTAssertEqual(paths[2].clips[0].segments[0].pointsSP, [40, 20])
        XCTAssertThrowsError(try clippedPage([nil, .beginScale(scale), nil, .endScale(scale)],
                                            clip: clippedPath(left: 1 << 30))) { error in
            XCTAssertTrue(String(describing: error).contains("physical coordinate range"))
        }
    }

    func testReaderProjectsEntireClipsIncludingRulesAndCoordinates() throws {
        let frame = try ReaderPageFrame(.init(paperWidthMM: 210, paperHeightMM: 297,
            marginsMM: .init(top: 10.5, right: 12.75, bottom: 11.25, left: 9.5), textScalePercent: 137))
        var empty = clippedPath()
        empty.clips = []
        var nested = clippedPath()
        nested.clips.append(contentsOf: clippedPath(left: 21, evenOdd: true).clips)
        var changed = nested
        changed.clips[1].segments[2].pointsSP[1] = 42
        let inputs = [clippedPath(), clippedPath(), empty, clippedPath(evenOdd: true),
                      clippedPath(left: 21, evenOdd: true), nested, nested, changed]
        let page = BarenPage(widthSP: frame.logicalWidth, heightSP: frame.logicalHeight, paths: inputs)
        let doc = PageDocument(version: 1, units: "sp", producer: "baren-swift",
                               pages: [page], inputs: [], messages: [])
        let paths = try XCTUnwrap(frame.physicalDocument(doc).pages.first?.paths)
        let expected = inputs.map { path in
            path.clips.map { clip in
                PagePath.Clip(evenOdd: clip.evenOdd, segments: clip.segments.map {
                    PagePath.Segment(kind: $0.kind, pointsSP: $0.pointsSP.map(frame.physical))
                })
            }
        }
        XCTAssertEqual(paths.map { $0.clips }, expected)
        XCTAssertEqual(paths.prefix(5).map { $0.clips.first?.segments.first?.pointsSP },
                       [[27, 14], [27, 14], nil, [27, 14], [29, 14]])
    }

    private func start(_ x: String, _ y: String? = nil) -> String {
        #"\special{ps: currentpoint currentpoint translate "# + x + " " + (y ?? x)
            + " scale neg exch neg exch translate}"
    }

    private func end(_ x: String, _ y: String? = nil) -> String {
        #"\special{ps: currentpoint currentpoint translate 1 "# + x + " div 1 " + (y ?? x)
            + " div scale neg exch neg exch translate}"
    }

    private let turn = #"\special{ps: gsave currentpoint currentpoint translate 90 neg rotate neg exch neg exch translate}"#
    private let restore = #"\special{ps: currentpoint grestore moveto}"#
    private let body = #"\setbox0=\hbox{A\vrule width2pt height8pt depth2pt B}\wd0=0pt"#

    private func compile(_ fragment: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# + fragment + #"\end{document}"#],
            fontProfile: .computerModern, engineProfile: .dvi, readerLayout: reader)
    }

    func testScalingAroundEachCopyLeavesFollowingInkAndBoxDimensionsAlone() throws {
        let after = #"}\copy1\kern48pt\box1 X"#
        let preamble = body + #"\setbox1=\hbox{"#
        let doc = try compile(preamble + start("2") + #"\copy0"# + end("2.00") + after)
        let reference = try compile(preamble + #"\copy0"# + after).pages[0]
        let page = doc.pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["A","B","A","B","X"])
        XCTAssertEqual(page.rules.count, 2)
        for i in 0..<2 {
            let base = reference.runs[2*i]
            for j in [2*i,2*i+1] {
                let g = page.runs[j], h = reference.runs[j]
                XCTAssertEqual(g.xSP, base.xSP + 2*(h.xSP - base.xSP))
                XCTAssertEqual(g.ySP, base.ySP)
                XCTAssertEqual(g.sizeSP, h.sizeSP*2)
                XCTAssertEqual(g.advanceSP, h.advanceSP*2)
                XCTAssertEqual(g.texFont, h.texFont)
                XCTAssertEqual(g.texSlot, h.texSlot)
            }
            let r = page.rules[i], s = reference.rules[i]
            XCTAssertEqual(r.xSP, base.xSP + 2*(s.xSP - base.xSP))
            XCTAssertEqual(r.ySP, base.ySP + 2*(s.ySP - base.ySP))
            XCTAssertEqual(r.widthSP, s.widthSP*2)
            XCTAssertEqual(r.heightSP, s.heightSP*2)
        }
        XCTAssertEqual(page.runs.last?.xSP, reference.runs.last?.xSP)
        XCTAssertEqual(page.runs.last?.sizeSP, reference.runs.last?.sizeSP)
        XCTAssertFalse(try doc.classicDVI().isEmpty)
    }

    func testExactNestedScaleBeforeRotationAndReaderRounding() throws {
        let material = turn + #"\copy0"# + restore
        let wrapped = start(".5") + start("+2.") + material + end("2") + end("0.50")
        let frame = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
            marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: 137)
        for reader in [nil, frame] {
            let ref = try compile(body + material + "X", reader: reader).pages[0]
            let actual = try compile(body + wrapped + "X", reader: reader).pages[0]
            XCTAssertEqual(actual.runs.map(\.quarterTurns), [.left,.left,nil])
            XCTAssertEqual(actual.runs.map(\.xSP), ref.runs.map(\.xSP))
            XCTAssertEqual(actual.runs.map(\.ySP), ref.runs.map(\.ySP))
            XCTAssertEqual(actual.runs.map(\.sizeSP), ref.runs.map(\.sizeSP))
            XCTAssertEqual(actual.rules.map(\.xSP), ref.rules.map(\.xSP))
            XCTAssertEqual(actual.rules.map(\.widthSP), ref.rules.map(\.widthSP))
            XCTAssertEqual(actual.rules.map(\.heightSP), ref.rules.map(\.heightSP))
        }
    }

    func testRoundingAndRebasedOrigins() throws {
        let half = try XCTUnwrap(GraphicsScale("0.5"))
        let a = try PageGraphicsTransform().followed(by: half, about: 0, 0)
        let p = try a.point(-3, 5)
        XCTAssertEqual(p.x, -2)
        XCTAssertEqual(p.y, 3)
        let b = try a.followed(by: .left, about: 10, 22)
        let q = try b.point(15, 25)
        XCTAssertEqual(q.x, 7)
        XCTAssertEqual(q.y, 9)
        let c = try b.followed(by: XCTUnwrap(GraphicsScale("2")), about: 16, 24)
        let r = try c.point(18, 25)
        XCTAssertEqual(r.x, 7)
        XCTAssertEqual(r.y, 6)
        let glyph = GlyphRun(text: "AB", xSP: 1, ySP: 5, sizeSP: 105, advanceSP: 17, role: "text",
                             link: "a", source: nil, glyphOffsetsSP: [0,1], inkOffsetSP: 1, outlineSizeSP: 99)
        let placed = try a.glyph(glyph)
        XCTAssertEqual(placed.xSP, 1)
        XCTAssertEqual(placed.glyphOffsetsSP, [0,0])
        XCTAssertEqual(placed.inkOffsetSP, 0)
        XCTAssertEqual(placed.outlineSizeSP, 50)
        XCTAssertEqual(placed.link, "a")
        XCTAssertEqual(placed.advanceSP, 9)
    }

    func testScaleAffectsPathsClipsDashesAndDestinations() throws {
        let point = SourcePoint(file: "scope.tex", line: 1, column: 1)
        let factor = try XCTUnwrap(GraphicsScale("1.5"))
        func marker(_ body: GraphicsTransformSpecial.Body) -> PageRule {
            let special = PGFSpecial(body: .pageTransform(.init(body: body, source: point)), source: point)
            return PageRule(xSP: 100, ySP: 200, widthSP: 0, heightSP: 0, pgf: special)
        }
        var p = BarenPage(widthSP: 500, heightSP: 520)
        let segments = [PagePath.Segment(kind: .move, pointsSP: [130,180]), .init(kind: .line, pointsSP: [140,260])]
        p.paths = [PagePath(style: .stroke, segments: segments, rgb: 0x70aa40, widthSP: 10,
                            lineCap: 1, lineJoin: 2, miterLimit: 3, dashSP: [3,4], dashPhaseSP: -3,
                            clips: [.init(evenOdd: true, segments: segments)])]
        p.anchors = [PageAnchor(id: "label", xSP: 120, ySP: 190)]
        p.rules = [marker(.beginScale(factor)),
                   PageRule(xSP: 120, ySP: 190, widthSP: 0, heightSP: 0, rotationAnchorID: "label"),
                   marker(.endScale(factor))]
        p.paintOrder = [.init(kind: "rule", index: 0), .init(kind: "rule", index: 1),
                        .init(kind: "path", index: 0), .init(kind: "rule", index: 2)]
        var pages = [p]
        try PageRotation.resolve(&pages, imagePaths: [:])
        let path = try XCTUnwrap(pages[0].paths?.first)
        XCTAssertEqual(path.segments.map(\.pointsSP), [[145,170],[160,290]])
        XCTAssertEqual(path.clips[0].segments, path.segments)
        XCTAssertEqual(path.dashSP, [5,6])
        XCTAssertEqual(path.widthSP, 15)
        XCTAssertEqual(path.dashPhaseSP, -5)
        XCTAssertEqual(path.rgb, 0x70aa40)
        XCTAssertEqual(pages[0].anchors.first?.xSP, 130)
        XCTAssertEqual(pages[0].anchors.first?.ySP, 185)
        XCTAssertTrue(pages[0].rules.isEmpty)
        XCTAssertEqual(pages[0].paintOrder?.map(\.kind), ["path"])
    }

    func testImplicitDriverKeepsIndependentRotationAndScaleTokenPairs() throws {
        let driver = #"\def\Grot@start{"# + turn + #"}\def\Grot@end{"# + restore
            + #"}\def\Gscale@start{"# + start("2") + #"}\def\Gscale@end{"# + end("2") + "}"
        func run(_ ink: String, replacing: String = "") throws -> PageDocument {
            let package = #"\def\Gin@driver{dvips.def}\input{dvips.def}"# + replacing
                + #"\let\openTurn\Grot@start\let\closeTurn\Grot@end"#
                + #"\let\openScale\Gscale@start\let\closeScale\Gscale@end"#
            let source = #"\documentclass{baren}\usepackage{graphics}\pagestyle{empty}\begin{document}\noindent "#
                + #"\setbox0=\hbox{A}\wd0=0pt"# + ink + #"\end{document}"#
            return try Baren.compile(entry: "main.tex",
                files: ["main.tex": source, "graphics.sty": package, "dvips.def": driver],
                fontProfile: .computerModern, engineProfile: .standard)
        }
        let rotation = #"\openTurn\copy0\closeTurn"#
        let scale = #"\openScale\copy0\closeScale"#
        // Rebinding the driver's macro preserves the alias captured at load.
        // Replacing the driver selector itself must disable that path below.
        let mixed = try run(#"\makeatletter\let\Grot@start\relax"# + rotation + scale)
        XCTAssertEqual(mixed.pages[0].runs.map(\.quarterTurns), [.left, nil])
        XCTAssertEqual(mixed.pages[0].runs.map(\.sizeSP), [10 * 65536, 20 * 65536])
        let sameRotation = #"\let\Grot@end\Grot@start"#
        let sameScale = #"\let\Gscale@end\Gscale@start"#
        XCTAssertEqual(try run(rotation, replacing: sameScale).pages[0].runs.first?.quarterTurns, .left)
        XCTAssertEqual(try run(scale, replacing: sameRotation).pages[0].runs.first?.sizeSP, 20 * 65536)
        for (ink, change) in [(rotation, sameRotation), (scale, sameScale),
                              (#"\makeatletter\def\Gin@driver{other.def}"# + scale, "")] {
            XCTAssertThrowsError(try run(ink, replacing: change)) {
                XCTAssertTrue(String(describing: $0).contains("requires the latex DVI profile"), "\($0)")
            }
        }
    }

    func testOnlyStockGraphicsDriverCanSelectImplicitScale() throws {
        func implicit(_ ink: String, option: String = "") throws -> PageDocument {
            let src = #"\documentclass{baren}\usepackage"# + option + #"{graphics}\pagestyle{empty}\begin{document}\noindent "#
                + body + ink + #"\end{document}"#
            let package = #"\DeclareOption*{}\ProcessOptions\relax \def\Gin@driver{dvips.def}\input{dvips.def}"#
                + #"\let\openScale\Gscale@start\let\closeScale\Gscale@end"#
            let driver = #"\def\Gscale@start{"# + start("2") + #"}\def\Gscale@end{"# + end("2") + "}"
            return try Baren.compile(entry: "main.tex", files: ["main.tex":src, "graphics.sty":package, "dvips.def":driver],
                                    fontProfile: .computerModern, engineProfile: .standard)
        }
        let valid = #"\openScale\copy0\closeScale"#
        XCTAssertEqual(try implicit(valid).pages[0].runs.first?.sizeSP, 20*65536)
        XCTAssertThrowsError(try implicit(valid, option: "[dvips]"))
        for other in [start("2") + #"\copy0\closeScale"#, #"\openScale\copy0"# + end("2"),
                      start("2") + #"\copy0"# + end("2")] {
            XCTAssertThrowsError(try implicit(other)) {
                XCTAssertTrue(String(describing: $0).contains("requires the latex DVI profile"))
            }
        }
    }

    func testTFMLimitsApplyToScaleAndReaderBeforeExport() throws {
        func sample(_ factor: String) -> String { body + start(factor) + #"\copy0"# + end(factor) + "X" }
        let boundary = try compile(sample("204.79999"))
        XCTAssertEqual(boundary.pages[0].runs[0].sizeSP, (1 << 27) - 7)
        XCTAssertFalse(try boundary.classicDVI().isEmpty)
        let frame = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
            marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: 137)
        for (value, reader) in [("204.8", nil), ("300", nil), ("150", frame)] {
            XCTAssertThrowsError(try compile(sample(value), reader: reader)) {
                XCTAssertTrue(String(describing: $0).contains("TFM scaling range"), String(describing: $0))
            }
        }
        let glyph = GlyphRun(text: "A", xSP: 0, ySP: 0, sizeSP: 655360, advanceSP: 422000, role: "text",
                             link: nil, source: nil, outlineSizeSP: 1 << 26)
        let transform = try PageGraphicsTransform().followed(by: XCTUnwrap(GraphicsScale("2")), about: 0, 0)
        XCTAssertThrowsError(try transform.glyph(glyph))
    }

    func testDeepTransformsEitherRoundOnceOrStopAtExactArithmeticBoundary() throws {
        let two = start(".5") + start("3") + start("1.5")
        let material = body + two + #"\copy0"# + end("1.5") + end("3") + end(".5")
        XCTAssertEqual(try compile(material).pages[0].runs[0].sizeSP, 22 * 65536 + 32768)
        let precise = String(repeating: start("1.00001"), count: 3)
        let close = String(repeating: end("1.00001"), count: 3)
        XCTAssertThrowsError(try compile(body + precise + #"\copy0"# + close)) {
            XCTAssertTrue(String(describing: $0).contains("exact arithmetic range"))
        }
    }

    func testInvalidFactorsAndUnpairedScopesCannotLoseInk() throws {
        for value in ["0", "-2", "0.", "+", ".","1.2.0","1e-1","0.0000000000000000001","NaN","9223372036854775808"] {
            XCTAssertNil(GraphicsScale(value))
            XCTAssertThrowsError(try compile(start(value) + "A" + end(value)))
        }
        for invalid in [start("1", "1.01") + "A", start("1") + end("1","2"), end("1"), start("1") + "A",
                        start("1") + end("1.00001"), start("2") + "A" + end("2"), start("2") + restore,
                        turn + end("2"), start("2") + turn + end("2") + restore,
                        start("1000000000") + #"\copy0"# + end("1000000000"),
                        start(".00000001") + #"\copy0"# + end(".00000001")] {
            XCTAssertThrowsError(try compile(body + invalid + "X"), invalid)
        }
    }
}
