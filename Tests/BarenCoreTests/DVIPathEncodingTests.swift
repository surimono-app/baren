import XCTest
@testable import BarenCore

final class DVIPathEncodingTests: XCTestCase {
    private let move = PagePath.Segment(kind: .move, pointsSP: [1, -2])
    private let line = PagePath.Segment(kind: .line, pointsSP: [3, 40])
    private let curve = PagePath.Segment(kind: .curve, pointsSP: [-4, 5, 6, 7, 8, 9])
    private let close = PagePath.Segment(kind: .close, pointsSP: [])

    private func path(_ style: PagePath.Style = .stroke, rgb: Int? = 0x4080bf,
                      cap: Int = 1, join: Int = 2, limit: Double = 3.25) -> PagePath {
        PagePath(style: style, segments: [move, curve, close], rgb: rgb,
                 widthSP: style == .stroke ? 5000 : 0, lineCap: cap, lineJoin: join, miterLimit: limit,
                 dashSP: style == .stroke ? [1000, 0, 4000] : [], dashPhaseSP: style == .stroke ? -250 : 0,
                 clips: [.init(evenOdd: false, segments: [move, line, close]),
                         .init(evenOdd: true, segments: [move, curve, close])])
    }

    private func encode(_ paths: [PagePath], indices: [Int]? = [0]) throws -> String {
        var page = BarenPage(widthSP: 40_000_000, heightSP: 51_000_000)
        page.paths = paths
        page.paintOrder = indices?.map { PaintStep(kind: "path", index: $0) }
        let document = PageDocument(version: 1, units: "sp", producer: "test", pages: [page],
                                    inputs: [], messages: [])
        return String(decoding: try document.classicDVI(), as: UTF8.self)
    }

    func testClassicDVIDoesNotSilentlyMakeTransparentPathsOpaque() throws {
        var item = path()
        item.opacity = 1
        XCTAssertEqual(try encode([item]), try encode([path()]))
        for opacity in [0.0, 0.2, 0.999] {
            item.opacity = opacity
            XCTAssertThrowsError(try encode([item]))
        }
    }

    func testStrokeKeepsIntegerDimensionsPreciseInkStateAndClipOrder() throws {
        var item = path()
        item.rgbComponents = try RGBComponents(red: 0.25, green: 0.5, blue: 0.75)
        let dvi = try encode([item])
        XCTAssertTrue(dvi.contains("ps: gsave currentpoint translate"
            + " Resolution 4736286.72 div VResolution 4736286.72 div scale DVImag dup scale"
            + " -4736287 -4736287 translate newpath"
            + " 1 -2 moveto 3 40 lineto closepath clip newpath"
            + " 1 -2 moveto -4 5 6 7 8 9 curveto closepath eoclip newpath"
            + " 0.25 0.5 0.75 setrgbcolor"
            + " 5000 setlinewidth 1 setlinecap 2 setlinejoin 3.25 setmiterlimit"
            + " [ 1000 0 4000 ] -250 setdash"
            + " 1 -2 moveto -4 5 6 7 8 9 curveto closepath stroke grestore"))
    }

    func testEachPaintIsIsolatedAndUsesTheExplicitOrder() throws {
        let dvi = try encode([path(.fill), path(.evenOdd), path()], indices: [1, 2, 0])
        let parts = dvi.components(separatedBy: "ps: gsave")
        XCTAssertEqual(parts.count, 4)
        XCTAssertTrue(parts[1].contains("closepath eofill grestore"))
        XCTAssertTrue(parts[2].contains("closepath stroke grestore"))
        XCTAssertTrue(parts[3].contains("closepath fill grestore"))
        XCTAssertFalse(parts[3].contains("setdash"))
        XCTAssertFalse(parts[1].contains("setlinewidth"))
    }

    func testEmptyClipRemainsAnEmptyClippingRegion() throws {
        var item = path(.evenOdd)
        item.clips = [.init(evenOdd: true, segments: [])]
        let output = try encode([item])
        XCTAssertTrue(output.contains("translate newpath eoclip newpath"))
        XCTAssertTrue(output.contains("eofill grestore"))
    }

    func testNoImplicitDuplicateOrMissingPathPaint() {
        XCTAssertNoThrow(try encode([], indices: nil))
        XCTAssertThrowsError(try encode([path()], indices: nil))
        XCTAssertThrowsError(try encode([path()], indices: []))
        XCTAssertThrowsError(try encode([path()], indices: [-1]))
        XCTAssertThrowsError(try encode([path()], indices: [Int.max]))
        XCTAssertThrowsError(try encode([path(), path()], indices: [0, 0]))
        XCTAssertThrowsError(try encode([path(), path()], indices: [1]))
    }

    func testMalformedSegmentsAndClipsFailBeforeDriverUse() {
        var bad = path()
        for segments: [PagePath.Segment] in [[line], [curve], [close],
                [move, .init(kind: .move, pointsSP: [0])],
                [move, .init(kind: .close, pointsSP: [1])],
                [move, .init(kind: .curve, pointsSP: [0, 0])],
                [move, .init(kind: .line, pointsSP: [.min, .max])]] {
            bad = path()
            bad.segments = segments
            XCTAssertThrowsError(try encode([bad]))
            bad = path()
            bad.clips[1].segments = segments
            XCTAssertThrowsError(try encode([bad]))
        }
        bad = path()
        bad.segments = []
        XCTAssertThrowsError(try encode([bad]))
        bad = path()
        bad.clips = Array(repeating: bad.clips[0], count: 33)
        XCTAssertThrowsError(try encode([bad]))
    }

    func testInvalidStylesAndNumericOperandsAreRejected() throws {
        for item in [path(rgb: -1), path(rgb: 0x1000000), path(cap: -1), path(join: 3),
                     path(limit: 0.9), path(limit: .infinity), path(limit: .nan),
                     path(limit: .greatestFiniteMagnitude)] {
            XCTAssertThrowsError(try encode([item]))
        }
        var bad = path()
        bad.rgbComponents = try RGBComponents(red: 0, green: 1, blue: 0)
        XCTAssertThrowsError(try encode([bad]))
        for width: Int64 in [-1, 0, .max] {
            bad = path()
            bad.widthSP = width
            XCTAssertThrowsError(try encode([bad]))
        }
        for dash: [Int64] in [[0, 0], [1, -2], [.max]] {
            bad = path()
            bad.dashSP = dash
            XCTAssertThrowsError(try encode([bad]))
        }
        bad = path()
        bad.dashPhaseSP = .min
        XCTAssertThrowsError(try encode([bad]))
        bad = path(.evenOdd)
        bad.widthSP = 4
        XCTAssertThrowsError(try encode([bad]))
        bad = path(.fill)
        bad.dashSP = [1]
        XCTAssertThrowsError(try encode([bad]))
    }
}
