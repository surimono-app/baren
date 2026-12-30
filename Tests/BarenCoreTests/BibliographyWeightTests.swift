import XCTest
@testable import BarenCore

final class BibliographyWeightTests: XCTestCase {
    private func key(_ field: String, upper: Bool = false) throws -> BibliographyKey {
        try BibliographyKey(field, upperFirst: upper, checkpoint: {})
    }

    func testLevelsAndCase() throws {
        let capital = try key("A")
        XCTAssertEqual(capital.primary, [0x1FA2])
        XCTAssertEqual(capital.secondary, [0x20])
        XCTAssertEqual(capital.tertiary, [8])
        XCTAssertEqual(capital.fourth, [])
        XCTAssertEqual(try key("Aa", upper: true).tertiary, [2, 8])
        XCTAssertEqual(try key("a\u{301}"), try key("á"))
        XCTAssertEqual(try key("á").secondary, [0x20, 0x24])
        XCTAssertEqual(try key("a\u{0}"), try key("a"))
        XCTAssertEqual(try key("A").primary, try key("á").primary)
        XCTAssertNotEqual(try key("-a"), try key("a"))
    }

    func testMultipleWeightsPerLetter() throws {
        let ligature = try key("æ")
        XCTAssertEqual(ligature.primary, [0x1FA2, 0x2007])
        XCTAssertEqual(ligature.secondary, [0x20, 0x118, 0x20])
        XCTAssertEqual(ligature.tertiary, [4, 4, 4])
        XCTAssertEqual(try key("ß").primary, [0x21D2, 0x21D2])
        XCTAssertNotEqual(try key("ß"), try key("ss"))
    }

    func testLongestContractionEvenWithoutPairEntry() throws {
        XCTAssertEqual(try key("\u{F71}\u{F72}").primary, [0x332B])
        XCTAssertNil(BibliographyWeights.sequence(0xFB2, 0xF71))
        XCTAssertEqual(try key("\u{FB2}\u{F71}\u{F80}").primary, [0x3331])
        XCTAssertEqual(try key("\u{F71}\u{F72}\u{0}").primary, [0x332B])
    }

    func testUnblockedAndBlockedContractions() throws {
        let unblocked = try key("\u{438}\u{323}\u{306}")
        XCTAssertEqual(unblocked.primary, [0x23F2])
        XCTAssertEqual(unblocked.secondary, [0x20, 0x42])
        XCTAssertEqual(unblocked, try key("й\u{323}"))
        let blocked = try key("\u{438}\u{301}\u{306}")
        XCTAssertEqual(blocked.primary, [0x23E5])
        XCTAssertEqual(blocked.secondary, [0x20, 0x24, 0x26])
        XCTAssertEqual(try key("\u{438}\u{0}\u{306}").primary, [0x23E5])
    }

    func testImplicitRangesAndFourthLevel() throws {
        XCTAssertEqual(try key("あ").primary, [0x42DA])
        XCTAssertEqual(try key("一").primary, [0xFB40, 0xCE00])
        XCTAssertEqual(try key("一").fourth, [0x4E00, 0x4E00])
        XCTAssertEqual(try key("\u{20000}").primary, [0xFB84, 0x8000])
        XCTAssertTrue(try key("\u{20000}").fourth.isEmpty)
        XCTAssertEqual(try key("\u{10FFFF}").primary, [0xFBE1, 0xFFFF])
        XCTAssertEqual(try key("\u{10FFFF}").fourth, [0xFFFF, 0xFFFF])
        XCTAssertEqual(try key("\u{17000}\u{1B170}\u{18B00}").primary,
                       [0xFB00, 0x8000, 0xFB01, 0x8000, 0xFB02, 0x8000])
    }

    func testExpansionLimitAndRepeatedClass() throws {
        let repeated = String(repeating: "\u{F71}", count: BibliographyKey.fieldLimit)
        XCTAssertNoThrow(try key(repeated))
        XCTAssertThrowsError(try key(repeated + "\u{F71}")) { error in
            guard case BibliographyKey.Failure.size = error else { return XCTFail("\(error)") }
        }
        let expanded = String(repeating: "\u{FDFA}", count: BibliographyKey.elementLimit / 18)
        XCTAssertNoThrow(try key(expanded))
        XCTAssertThrowsError(try key(expanded + "\u{FDFA}")) { error in
            guard case BibliographyKey.Failure.size = error else { return XCTFail("\(error)") }
        }
    }

    func testRepeatedDiscontiguousMatchesSkipConsumedMarks() throws {
        // Each U+0F73 decomposes to U+0F71 and U+0F72. NFD groups the
        // matching characters into two separate runs before the scan.
        for count in [256, BibliographyKey.fieldLimit / 2] {
            let input = String(repeating: "\u{F73}", count: count)
            let result = try key(input)
            XCTAssertEqual(result.primary.count, count)
            XCTAssertTrue(result.primary.allSatisfy { $0 == 0x332B })
        }
    }

    func testScanCancellation() throws {
        enum Halt: Error { case stop }
        let field = String(repeating: "\u{F71}", count: 4096)
        var checkpoints = 0
        _ = try CanonicalUnicode.collationUnits(field, limit: BibliographyKey.fieldLimit) { checkpoints += 1 }
        var count = 0
        XCTAssertThrowsError(try BibliographyKey(field, upperFirst: true) {
            count += 1
            if count > checkpoints + 2 { throw Halt.stop }
        }) { error in
            guard case Halt.stop = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(count, checkpoints + 3)
    }
}
