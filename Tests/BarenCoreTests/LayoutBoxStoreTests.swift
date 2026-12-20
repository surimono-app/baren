import XCTest
@testable import BarenCore

final class LayoutBoxStoreTests: XCTestCase {
    func testSnapshotsIsolateRewritesRemovalsAndNewMaterial() throws {
        let ids = [Int.min, -33, -32, -1, 0, 1, 31, 32, 33, 63, 64, Int.max]
        var source: LayoutBoxStore = [:]
        for (i, id) in ids.enumerated() { source[id] = ParagraphWord(width: Int64(i)) }
        var child = source
        child[-1]?.width = 50
        child[0] = nil
        child[31] = nil
        child[1] = nil
        child[96] = ParagraphWord(width: 71)
        source[32] = nil
        XCTAssertEqual(child[-1]?.width, 50)
        XCTAssertEqual(source[-1]?.width, 3)
        XCTAssertEqual(source[0]?.width, 4)
        XCTAssertEqual(child[32]?.width, 7)
        XCTAssertNil(source[96])
        XCTAssertEqual(Set(child.entries.map(\.key)), Set(ids).subtracting([0, 1, 31]).union([96]))
        XCTAssertEqual(Set(source.entries.map(\.key)), Set(ids).subtracting([32]))
        child[0] = ParagraphWord(width: 12)
        XCTAssertEqual(child[0]?.width, 12)
        XCTAssertNil(child[1])
    }

    func testSmallOrAlreadyPackedBuffersRemainShared() {
        let source = SourcePoint(file: "saved.tex", line: 1, column: 1)
        let glyph = Fragment(text: "A", source: source, link: nil, size: 10, width: 5)
        for small in [true, false] {
            var word = ParagraphWord()
            word.fragments.reserveCapacity(32)
            let count = small ? 7 : word.fragments.capacity - 4
            for _ in 0..<count { word.fragments.append(glyph) }
            let original = word
            word.trimMeasuredFragments()
            original.fragments.withUnsafeBufferPointer { a in
                word.fragments.withUnsafeBufferPointer { b in XCTAssertEqual(a.baseAddress, b.baseAddress) }
            }
        }
    }

    func testDuplicateMaterialDuringPhysicalOutputStillFails() throws {
        let point = SourcePoint(file: "saved.tex", line: 1, column: 1)
        var builder = try ParagraphLayout.start(profile: .bundled)
        try builder.consume(.beginBoxMeasurement(point))
        for _ in 0..<13 {
            try builder.consume(.text("A", point))
            try builder.consume(.textBoundary)
        }
        try builder.consume(.storeMeasuredBox(32))
        let contents = try builder.runningBoxContents([32], allocated: 32..<33, materials: [:])
        builder.applyPhysicalOutput = { _, transfer in
            transfer.additions.append(contents)
            return nil
        }
        let result = EngineResult(events: [.text("Page", point), .paragraph], inputs: [], messages: [])
        XCTAssertThrowsError(try builder.build(result)) {
            XCTAssertEqual(($0 as? BarenError)?.description, "Running box material identity already in use")
        }
    }

    func testTrimmingAMeasurementPreservesEveryFragmentAndItsSource() {
        var value = ParagraphWord()
        value.fragments.reserveCapacity(128)
        for i in 1...13 {
            let point = SourcePoint(file: "a.tex", line: i, column: 3)
            value.fragments.append(Fragment(text: "a", source: point, link: nil, size: 10, width: Int64(i)))
        }
        let old = value
        value.trimMeasuredFragments()
        XCTAssertLessThan(value.fragments.capacity, old.fragments.capacity)
        XCTAssertEqual(value.fragments.map(\.source), old.fragments.map(\.source))
        XCTAssertEqual(value.fragments.map(\.width), old.fragments.map(\.width))
        value.fragments[0].width = 16
        XCTAssertEqual(old.fragments[0].width, 1)
    }
}
