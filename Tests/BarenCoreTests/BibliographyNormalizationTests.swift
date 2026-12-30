import XCTest
@testable import BarenCore

final class BibliographyNormalizationTests: XCTestCase {
    private func parts(_ text: String, limit: Int = 1024) throws -> [CanonicalUnicode.Unit] {
        try CanonicalUnicode.collationUnits(text, limit: limit, checkpoint: {})
    }

    func testInitialMarksAndStableOrderWithinSegments() throws {
        let input = "\u{315}\u{323}a\u{315}\u{301}\u{300}\u{323}b\u{350}"
        let units = try parts(input)
        XCTAssertEqual(units.map(\.scalar.value), [0x323, 0x315, 97, 0x323, 0x301, 0x300, 0x315, 98, 0x350])
        XCTAssertEqual(units.map(\.order), [220, 232, 0, 220, 230, 230, 232, 0, 230])
    }

    func testUsesBiberInputVersionAndNotTheXeLineRule() throws {
        let key = "\u{315}\u{323}\u{898}\u{323}"
        // Biber 2.20 uses Perl NFD before UCA. U+0898 was added after DUCET 13.
        let nfd = try parts(key)
        XCTAssertEqual(nfd.map(\.scalar.value), [0x323, 0x323, 0x898, 0x315])
        XCTAssertEqual(nfd.map(\.order), [220, 220, 230, 232])
        let current = try XeCanonical.normalize(key, composing: false, limit: 4, checkpoint: {})
        XCTAssertEqual(current.unicodeScalars.map(\.value), [0x323, 0x323, 0x898, 0x315])
        let xe = try XeCanonical.normalize(key, composing: false, limit: 4, context: .xeInputLine, checkpoint: {})
        XCTAssertEqual(xe.unicodeScalars.map(\.value), [0x315, 0x323, 0x323, 0x898])
    }

    func testDecomposeCanonicalEquivalentsButKeepCompatibilitySymbols() throws {
        let variants = ["\u{212B}", "Å", "A\u{30A}"]
        for s in variants {
            XCTAssertEqual(try parts(s).map(\.scalar.value), [65, 0x30A])
        }
        let eastern = try parts("がガ각Ａ")
        XCTAssertEqual(eastern.map(\.scalar.value), [0x304B, 0x3099, 0x30AB, 0x3099, 0x1100, 0x1161, 0x11A8, 0xFF21])
        XCTAssertEqual(eastern.map(\.order), [0, 8, 0, 8, 0, 0, 0, 0])
    }

    func testDecompositionBoundAndCancellation() throws {
        XCTAssertTrue(try parts("", limit: 0).isEmpty)
        XCTAssertThrowsError(try parts("", limit: -1))
        XCTAssertThrowsError(try parts("Å", limit: 1))
        XCTAssertEqual(try parts("\u{1F82}", limit: 4).count, 4)
        XCTAssertThrowsError(try parts("\u{1F82}", limit: 3))
        var calls = 0
        let marks = String(repeating: "\u{315}\u{323}", count: 1024)
        // Interrupt after scanning the input and while ordering the marks.
        XCTAssertThrowsError(try CanonicalUnicode.collationUnits(marks, limit: 2048) {
            calls += 1
            if calls == 12 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(calls, 12)
    }
}
