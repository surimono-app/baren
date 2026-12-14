import XCTest
@testable import BarenCore

final class EPSArtworkTests: XCTestCase {
    private let special = #"\special{PSfile="band.eps" llx=-6 lly=-3 urx=42 ury=21 rwi=480 }"#
    private let body = """
    %!PS-Adobe-3.0 EPSF-3.0
    %%BoundingBox: -6 -3 42 21
    %%Title: Narrow band
    %%EndComments
    .21 0.375 .75 setrgbcolor
    -4 0 44 18 rectfill
    0 setgray 1.25 setlinewidth
    -4 0 44 18 rectstroke
    showpage
    %%EOF
    """

    func testVirtualPDFKeepsBoundsDrawingAndCrossReferences() throws {
        let point = SourcePoint(file: "band.eps", line: 1, column: 1)
        let art = try EPSArtwork(body, at: point)
        let image = try ConvertedEPS(art, at: point)
        XCTAssertEqual(image.widthSP, 3_157_524)
        XCTAssertEqual(image.heightSP, 1_578_762)
        XCTAssertEqual(image.commands, try art.placed([-6,-3,42,21], width: 48, height: 24, clip: true, at: point))
        let bytes = image.pdf
        XCTAssertTrue(bytes.hasPrefix("%PDF-1.4\n"))
        XCTAssertTrue(bytes.contains("/MediaBox [0 0 48 24]"))
        XCTAssertFalse(bytes.contains("Narrow band"))
        let stream = try XCTUnwrap(bytes.range(of: "\nstream\n"))
        let end = try XCTUnwrap(bytes.range(of: "\nendstream"))
        let content = String(bytes[stream.upperBound..<end.lowerBound])
        XCTAssertTrue(bytes.contains("/Length \(content.utf8.count) >>"))
        XCTAssertEqual(try PDFDrawing.parse(content, at: point), image.commands)
        let rows = bytes.split(separator: "\n")
        let start = try XCTUnwrap(rows.firstIndex(of: "xref"))
        let endPointer = try XCTUnwrap(rows.firstIndex(of: "startxref"))
        let offset = try XCTUnwrap(Int(rows[endPointer + 1]))
        XCTAssertTrue(bytes.dropFirst(offset).hasPrefix("xref\n0 5\n"))
        for i in 1...4 {
            let pos = try XCTUnwrap(Int(rows[start + 2 + i].prefix(10)))
            XCTAssertTrue(bytes.dropFirst(pos).hasPrefix("\(i) 0 obj\n"))
        }
    }

    func testConvertedSizeUsesPDFTeXRoundingAndRejectsUnsupportedBoxes() throws {
        let point = SourcePoint(file: "band.eps", line: 1, column: 1)
        func image(_ box: String) throws -> ConvertedEPS {
            try ConvertedEPS(EPSArtwork(body.replacingOccurrences(of: "-6 -3 42 21", with: box), at: point), at: point)
        }
        let full = try image("0 0 120 60")
        XCTAssertEqual(full.widthSP, 7_893_811)
        XCTAssertEqual(full.heightSP, 3_946_906)
        XCTAssertEqual(try image("12 7 13 9").widthSP, 65_782)
        XCTAssertThrowsError(try image("0 0 1.5 2"))
        XCTAssertThrowsError(try image("0 0 16384 2"))
        XCTAssertThrowsError(try image("-65536 0 65536 2"))
        XCTAssertThrowsError(try image("0 0 999999999999999999999999 2"))
    }

    private func compile(_ fragment: String, _ eps: String? = nil, profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# +
                fragment + #"\end{document}"#, "band.eps": eps ?? body
        ], fontProfile: .computerModern, engineProfile: profile, readerLayout: reader)
    }

    private func sp(_ bp: Double) -> Int64 { Int64((bp * 72.27 / 72 * 65536).rounded()) }

    func testArtworkPaintsAtItsOwnOriginInOrderAndExportsOnlyTypedGeometry() throws {
        let doc = try compile("A" + special + "B")
        let page = doc.pages[0], paths = try XCTUnwrap(page.paths)
        let origin = try XCTUnwrap(page.runs.last)
        XCTAssertEqual(page.runs.map(\.text).joined(), "AB")
        XCTAssertEqual(page.paintOrder?.map(\.kind), ["run", "path", "path", "run"])
        XCTAssertNil(origin.fillRGB)
        XCTAssertEqual(paths.map(\.style), [.fill, .stroke])
        XCTAssertEqual(paths[0].segments, paths[1].segments)
        XCTAssertEqual(paths[0].segments.first?.pointsSP, [origin.xSP + sp(2), origin.ySP - sp(3)])
        XCTAssertEqual(paths[0].rgbComponents, try RGBComponents(red: 0.21, green: 0.375, blue: 0.75))
        XCTAssertEqual(paths[1].rgb, 0)
        XCTAssertEqual(paths[1].widthSP, sp(1.25))
        XCTAssertTrue(doc.inputs.contains("band.eps"))
        let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertFalse(bytes.contains("PSfile"))
        XCTAssertFalse(bytes.contains("band.eps"))
        XCTAssertFalse(bytes.contains("rectfill"))
        XCTAssertTrue(bytes.contains("0.21 0.375 0.75 setrgbcolor"))
        XCTAssertEqual(try compile("A" + special + "B", profile: .standard).pages[0].paths, paths)
    }

    func testPlacementScalesClipsAndSurvivesReaderScaling() throws {
        let half = special.replacingOccurrences(of: "rwi=480", with: "rhi=120 clip")
        let page = try compile(half + "X").pages[0]
        let a = try XCTUnwrap(page.paths?.last), origin = try XCTUnwrap(page.runs.first)
        XCTAssertEqual(a.widthSP, sp(0.625))
        XCTAssertEqual(a.clips.count, 1)
        XCTAssertEqual(a.clips[0].segments[0].pointsSP, [origin.xSP, origin.ySP])
        XCTAssertEqual(a.clips[0].segments[2].pointsSP, [origin.xSP + sp(24), origin.ySP - sp(12)])
        let reader = ReaderPageLayout(paperWidthMM: 180, paperHeightMM: 240,
            marginsMM: .init(top: 20.25, right: 18.5, bottom: 22.75, left: 15.125), textScalePercent: 200)
        let result = try compile(half + "X", reader: reader)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(result))
        let b = try XCTUnwrap(decoded.pages[0].paths?.last)
        XCTAssertEqual(b.widthSP, a.widthSP * 2)
        XCTAssertEqual(b.clips.count, 1)
        XCTAssertEqual(decoded.pages[0].paths?.first?.rgbComponents, page.paths?.first?.rgbComponents)
    }

    func testBoxCopiesRetainIndependentPositionsAndDiscardedBoxesHaveNoPaint() throws {
        let saved = #"\setbox0=\hbox{"# + special + "}"
        let untouched = try compile(saved + "X")
        XCTAssertTrue(untouched.pages[0].paths?.isEmpty ?? true)
        let page = try compile(saved + #"\copy0\kern50pt\box0 X"#).pages[0]
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.count, 4)
        XCTAssertEqual(paths[2].segments[0].pointsSP[0] - paths[0].segments[0].pointsSP[0], 50 * 65536)
    }

    func testDvipsOnlyTranslatesTheLowerLeftWhenResizing() throws {
        let artwork = body.replacingOccurrences(of: "1.25 setlinewidth", with: "")
        let plain = special.replacingOccurrences(of: "rwi=480", with: "")
        let page = try compile(plain + "X", artwork).pages[0]
        let origin = try XCTUnwrap(page.runs.first)
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths[0].segments[0].pointsSP, [origin.xSP - sp(4), origin.ySP])
        XCTAssertEqual(paths[1].widthSP, sp(1))
        let half = special.replacingOccurrences(of: "rwi=480", with: "rwi=240")
        XCTAssertEqual(try compile(half + "X", artwork).pages[0].paths?.last?.widthSP, sp(0.5))
    }

    func testSeparateWidthAndHeightScaleFillsButRejectNonuniformStrokes() throws {
        let resized = special.replacingOccurrences(of: "rwi=480", with: "rwi=240 rhi=480")
        XCTAssertThrowsError(try compile(resized + "X")) { error in
            XCTAssertTrue(String(describing: error).contains("Nonuniform PGF stroke"), "\(error)")
        }
        let filled = body.replacingOccurrences(of: "-4 0 44 18 rectstroke", with: "")
        let page = try compile(resized + "X", filled).pages[0]
        let origin = try XCTUnwrap(page.runs.first)
        let path = try XCTUnwrap(page.paths?.first)
        XCTAssertEqual(path.segments.first?.pointsSP, [origin.xSP + sp(1), origin.ySP - sp(6)])
        XCTAssertEqual(path.segments[2].pointsSP, [origin.xSP + sp(23), origin.ySP - sp(42)])
    }

    func testDeviceInputCannotAlsoBeAnOutputFile() throws {
        for write in [#"\immediate\openout1=band.eps "#, #"\openout1=band.eps "#] {
            XCTAssertThrowsError(try compile(special + "X" + write)) { error in
                XCTAssertTrue(String(describing: error).contains("overwrite an included EPS"), "\(error)")
            }
        }
        XCTAssertThrowsError(try compile(#"\immediate\openout1=band.eps "# + special + "X"))
    }

    func testBoundsAndIncompatibleGrammarFailExplicitly() throws {
        func reject(_ source: String, _ needle: String) {
            XCTAssertThrowsError(try compile(special + "A", source)) { error in
                XCTAssertTrue(String(describing: error).contains(needle), "\(error)")
            }
        }
        for (fragment, reason) in [
            ("2 3 moveto", "Unsupported EPS operator"), ("1 0 .2 3 rectfill", "missing explicit ink"),
            ("0 setgray 0 setlinewidth", "Unsupported EPS operator"), ("1.1 setgray", "Invalid EPS color"),
            ("1 2 3 4 5", "Too many EPS operands"), ("showpage 1", "Invalid or oversized EPS"),
            ("1 2 rectstroke", "Unsupported EPS operator"), ("%%BeginData: 12", "Unsupported EPS body"),
            ("1e99 setgray", "Unsupported EPS operator")
        ] {
            reject(body.replacingOccurrences(of: ".21 0.375 .75 setrgbcolor", with: fragment), reason)
        }
        reject(body + "\nA", "Unexpected material")
        reject(body + String(repeating: " ", count: 65_536), "EPS input limit")
        reject(body.replacingOccurrences(of: "%%EOF", with: ""), "Incomplete EPS")
        reject(body.replacingOccurrences(of: "42 21", with: "-7 21"), "Invalid EPS bounding box")
        reject(body.replacingOccurrences(of: "showpage", with: String(repeating: "0 0 2 3 rectfill\n", count: 255)), "Invalid EPS rectangle")
        for token in ["rwi=0", "rwi=NaN", "rwi=100 rwi=200", "clip clip", "angle=60",
                      "rwi=1234 stray"] {
            XCTAssertThrowsError(try compile(special.replacingOccurrences(of: "rwi=480", with: token) + "A"), token)
        }
        for name in ["missing.eps", "../band.eps", "/band.eps", "band.ps", "band.eps:"] {
            XCTAssertThrowsError(try compile(special.replacingOccurrences(of: "band.eps", with: name) + "A"), name)
        }
        XCTAssertThrowsError(try compile(special + "A", profile: .pdfTeX))
    }
}
