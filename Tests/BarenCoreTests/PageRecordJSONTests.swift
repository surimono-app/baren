import Foundation
import XCTest
@testable import BarenCore

final class PageRecordJSONTests: XCTestCase {
    private func reference<T: Encodable>(_ values: [T]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(values)
    }

    private func check<T: Encodable>(_ values: [T], _ write: (T, inout PageRecordJSON) -> Bool,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        // The second batch starts with the first one's buffer and caches.
        var writer = PageRecordJSON()
        for _ in 0..<2 {
            let actual = try XCTUnwrap(writer.batch(values, write: write), file: file, line: line)
            XCTAssertEqual(actual, try reference(values), file: file, line: line)
        }
    }

    // A new stored property must be written and set here before the direct
    // form can be trusted again. The skipped names are never encoded.
    private func checkEveryMemberIsSet<T>(_ value: T, skipping: Set<String> = [], count: Int,
                                          file: StaticString = #filePath, line: UInt = #line) {
        let members = Mirror(reflecting: value).children.filter { !skipping.contains($0.label ?? "") }
        XCTAssertEqual(members.count, count, file: file, line: line)
        for member in members {
            let mirror = Mirror(reflecting: member.value)
            XCTAssertFalse(mirror.displayStyle == .optional && mirror.children.isEmpty,
                           "\(member.label ?? "?") is not covered", file: file, line: line)
        }
    }

    private func fullGlyph() throws -> GlyphRun {
        var run = GlyphRun(text: "ﬁ𝛼", xSP: .min, ySP: .max, sizeSP: -1, advanceSP: 0, role: "math",
                           link: "https://example.test/a?b=\"c\"", source: SourcePoint(file: "章/a\\b.tex", line: 12, column: 0))
        run.fontFace = .computerModern("cmr10")
        run.glyphOffsetsSP = [0, -65_536, 1_234_567_890_123]
        run.texFont = "cmmi10"
        run.texSlot = 255
        run.japaneseFont = "min10"
        run.inkOffsetSP = -7
        run.japaneseDVICharacter = 0x3021
        run.outlineSizeSP = 9
        run.fillRGB = 0xFFFFFF
        run.fillRGBComponents = try RGBComponents(red: 0.1, green: 1.0 / 3, blue: 1)
        run.quarterTurns = .right
        run.glyphMatrix = GlyphMatrix(x: 0.7071067811865476, y: -0.25)
        run.horizontalPermille = 1020
        run.unresolvedLink = true
        return run
    }

    private func fullPath() throws -> PagePath {
        let color = try RGBComponents(red: 0, green: 5e-324, blue: 0.123456789012345678)
        let segments = [PagePath.Segment(kind: .move, pointsSP: [1, -2]), .init(kind: .line, pointsSP: [3, 4]),
                        .init(kind: .curve, pointsSP: [1, 2, 3, 4, 5, 6]), .init(kind: .close, pointsSP: [])]
        var path = PagePath(style: .evenOdd, segments: segments, rgb: 1, widthSP: 26_214, lineCap: 1, lineJoin: 2,
                            miterLimit: 10, dashSP: [3, 0], dashPhaseSP: -1,
                            clips: [.init(evenOdd: true, segments: segments), .init(evenOdd: false, segments: [])])
        path.rgbComponents = color
        path.opacity = 0.5
        path.knockoutFill = .init(evenOdd: false, rgb: 2, rgbComponents: color, opacity: 1e-7)
        return path
    }

    func testEveryMemberMatchesFoundation() throws {
        let glyph = try fullGlyph(), path = try fullPath()
        checkEveryMemberIsSet(glyph, skipping: ["dviBox"], count: 22)
        checkEveryMemberIsSet(try XCTUnwrap(glyph.source), count: 3)
        checkEveryMemberIsSet(try XCTUnwrap(glyph.glyphMatrix), count: 2)
        checkEveryMemberIsSet(try XCTUnwrap(glyph.fillRGBComponents), count: 3)
        checkEveryMemberIsSet(path, count: 13)
        checkEveryMemberIsSet(try XCTUnwrap(path.knockoutFill), count: 4)
        checkEveryMemberIsSet(path.clips[0], count: 2)
        checkEveryMemberIsSet(path.segments[0], count: 2)
        checkEveryMemberIsSet(PaintStep(kind: "run", index: 1), skipping: ["storedInk"], count: 2)

        let plain = GlyphRun(text: "", xSP: 0, ySP: 0, sizeSP: 0, advanceSP: 0, role: "", link: nil, source: nil)
        try check([glyph, plain, glyph], PageRecordJSON.glyph)
        try check([PaintStep(kind: "run", index: 0), PaintStep(kind: "colorSet", index: -3)], PageRecordJSON.paint)
        try check([GlyphRun](), PageRecordJSON.glyph)

        // A shared stack is copied. A changed or empty one is not.
        var other = path
        other.clips = [path.clips[1]]
        other.opacity = nil
        other.rgbComponents = nil
        other.knockoutFill = nil
        var bare = other
        bare.clips = []
        try check([path, path, other, path, bare, bare, other], PageRecordJSON.path)
    }

    func testStringsAndNumbersKeepFoundationsSpelling() throws {
        let texts = ["\"\\/", "</script>", "e\u{301}", "é", "\u{2028}\u{2029}\u{FEFF}", "👩‍👩‍👧", "\u{80}\u{9F}", "a\u{10FFFF}"]
        try check(texts.map { PaintStep(kind: $0, index: 0) }, PageRecordJSON.paint)
        let numbers: [Double] = [0, -0.0, 1, 10, 0.1, 1.5, 1e15, 1e16, 1e17, 1e21, 1e-4, 1e-5, 1e-7,
                                 .greatestFiniteMagnitude, .leastNonzeroMagnitude, 1.0 / 3, 10]
        var path = try fullPath()
        try check(numbers.map { path.opacity = $0; return path }, PageRecordJSON.path)
        // More distinct colors than the writer remembers.
        let glyph = try fullGlyph()
        try check((0..<1500).map { index in
            var run = glyph
            run.glyphMatrix = GlyphMatrix(x: Double(index % 1100) / 1100, y: 0.5)
            return run
        }, PageRecordJSON.glyph)
    }

    func testUnsupportedRecordsReturnToFoundation() throws {
        for text in ["\n", "\u{0}", "\u{1F}", "\u{7F}"] {
            let steps = [PaintStep(kind: "run", index: 1), PaintStep(kind: text, index: 2)]
            var writer = PageRecordJSON()
            XCTAssertNil(writer.batch(steps, write: PageRecordJSON.paint))
            // A refused batch leaves nothing for the next one.
            XCTAssertEqual(writer.batch(steps.prefix(1), write: PageRecordJSON.paint), try reference(Array(steps.prefix(1))))
            var page = BarenPage(widthSP: 7, heightSP: 9)
            page.paintOrder = steps
            let document = PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: [page],
                                        inputs: [], messages: [])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            XCTAssertEqual(try Baren.json(document), try encoder.encode(document))
        }
        var path = try fullPath()
        for value in [Double.nan, .infinity, -.infinity] {
            path.opacity = value
            var writer = PageRecordJSON()
            XCTAssertNil(writer.batch([path], write: PageRecordJSON.path))
        }
    }
}
