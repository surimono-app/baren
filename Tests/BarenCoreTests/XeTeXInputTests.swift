import Foundation
import XCTest
@testable import BarenCore

final class XeTeXInputTests: XCTestCase {
    private typealias Reader = XeTeXInput

    private func read(_ reader: inout Reader, limit: Int = 64, mode: Int64 = 0) throws -> Reader.Line {
        let line = try reader.nextLine(limit: limit, normalization: mode, checkpoint: {})
        return try XCTUnwrap(line)
    }

    private func scalars(_ line: Reader.Line) -> [UInt32] {
        line.text.unicodeScalars.map(\.value)
    }

    func testOpeningEncodingAndOriginalOffsets() throws {
        let samples: [([UInt8], Reader.Encoding, Int)] = [
            ([0xef, 0xbb, 0xbf, 65, 10], .utf8, 3),
            ([0xfe, 0xff, 0, 65, 0, 10], .utf16be, 2),
            ([0xff, 0xfe, 65, 0, 10, 0], .utf16le, 2),
            ([0, 65, 0, 10], .utf16be, 0), ([65, 0, 10, 0], .utf16le, 0),
            ([65, 10], .utf8, 0)
        ]
        for (bytes, mode, start) in samples {
            var reader = try Reader(bytes: bytes, fileLimit: bytes.count)
            let line = try read(&reader)
            XCTAssertEqual(line.encoding, mode)
            XCTAssertEqual(line.bytes, start..<(start + (mode == .utf8 ? 1 : 2)))
            XCTAssertEqual(line.text, "A")
            XCTAssertEqual(reader.decodedByteCount, 2)
            XCTAssertNil(try reader.nextLine(limit: 1, checkpoint: {}))
        }
        // An explicit encoding consumes no signature at open.
        var explicit = try Reader(bytes: [0xef, 0xbb, 0xbf, 88], encoding: .utf8, fileLimit: 4)
        XCTAssertEqual(try scalars(read(&explicit)), [0xfeff, 88])
    }

    func testTabsTrailingSpacesAndMixedLineEndings() throws {
        var reader = try Reader(bytes: Array("A\t  \r\n\rB\nC  ".utf8), fileLimit: 32)
        for (index, item) in [("A\t", 0..<4), ("", 6..<6), ("B", 7..<8), ("C", 9..<12)].enumerated() {
            let line = try read(&reader)
            XCTAssertEqual(line.text, item.0)
            XCTAssertEqual(line.bytes, item.1)
            XCTAssertEqual(line.number, index + 1)
        }
        XCTAssertEqual(reader.decodedByteCount, 12)
        XCTAssertNil(try reader.nextLine(limit: 8, checkpoint: {}))
        XCTAssertEqual(reader.nextLineNumber, 5)
    }

    func testEncodingSwitchTakesEffectOnTheNextLine() throws {
        let bytes: [UInt8] = [65, 10, 0xd8, 0x3d, 0xde, 0x42, 0, 10, 0xe9]
        var reader = try Reader(bytes: bytes, fileLimit: 16)
        XCTAssertEqual(try read(&reader).text, "A")
        XCTAssertThrowsError(try reader.select(Reader.mode("auto"))) {
            XCTAssertEqual($0 as? Reader.Failure, .autoForOpenFile)
        }
        XCTAssertEqual(reader.encoding, .utf8)
        XCTAssertEqual(reader.position, 2)
        try reader.select(Reader.mode("UTF16be"))
        XCTAssertEqual(try scalars(read(&reader)), [0x1f642])
        try reader.select(Reader.mode("ISO-8859-1"))
        XCTAssertEqual(try scalars(read(&reader)), [0xe9])
        XCTAssertEqual(reader.decodedByteCount, 9)
    }

    func testEncodingNamesAreAnExplicitSubset() throws {
        let names: [(String, Reader.Encoding?)] = [
            ("AUTO", nil), ("Utf8", .utf8), ("UTF-8", .mappedUTF8),
            ("utf16le", .utf16le), ("UTF16BE", .utf16be), ("ByTeS", .bytes),
            ("latin1", .latin1), ("iso-8859-1", .latin1)
        ]
        for (name, mode) in names {
            XCTAssertEqual(try Reader.mode(name), mode, name)
        }
        #if _endian(little)
        XCTAssertEqual(try Reader.mode("utf16"), .utf16le)
        #else
        XCTAssertEqual(try Reader.mode("utf16"), .utf16be)
        #endif
        var reader = try Reader(bytes: [0xc3, 0x81], encoding: .utf8, fileLimit: 2)
        for name in ["unknown", "ISO8859-1", "ISO_8859-1", "windows-1252", "utf-16", "utf8 ", "ß", ""] {
            XCTAssertThrowsError(try reader.select(Reader.mode(name)), name) {
                XCTAssertEqual($0 as? Reader.Failure, .unsupportedEncoding)
            }
            XCTAssertEqual(reader.encoding, .utf8)
            XCTAssertEqual(reader.position, 0)
        }
        XCTAssertEqual(try scalars(read(&reader)), [0xc1])
    }

    func testMalformedInputSpellingAndLiteralReplacement() throws {
        let bytes: [UInt8] = [0x80, 0xe3, 0x81, 65, 0xef, 0xbf, 0xbd, 10]
        var builtin = try Reader(bytes: bytes, encoding: Reader.mode("utf8"), fileLimit: 32)
        let a = try read(&builtin)
        XCTAssertEqual(scalars(a), [0x80, 0xfffd, 65, 0xfffd])
        XCTAssertEqual(a.replacements, 1)
        XCTAssertEqual(a.firstReplacement, 1)
        XCTAssertEqual(a.utf8Warnings, 1)
        XCTAssertEqual(a.firstUTF8Warning, 1)
        var mapped = try Reader(bytes: bytes, encoding: Reader.mode("UTF-8"), fileLimit: 32)
        let b = try read(&mapped)
        XCTAssertEqual(scalars(b), [0xfffd, 0xfffd, 65, 0xfffd])
        XCTAssertEqual(b.replacements, 2)
        XCTAssertEqual(b.firstReplacement, 0)
        XCTAssertEqual(b.utf8Warnings, 0)
        XCTAssertNil(b.firstUTF8Warning)
        var overlong = try Reader(bytes: [0xe0, 0x80, 0x80], fileLimit: 16)
        XCTAssertThrowsError(try read(&overlong)) {
            XCTAssertEqual($0 as? Reader.Failure, .unsupportedSequence(0))
        }
        XCTAssertEqual(overlong.position, 0)
    }

    func testTrailingHighSurrogatePointsToMissingUnit() throws {
        for prefix: [UInt8] in [[0xfe, 0xff, 0xd8, 0x00], [0xff, 0xfe, 0x00, 0xd8]] {
            for suffix: [UInt8] in [[], [0]] {
                var reader = try Reader(bytes: prefix + suffix, fileLimit: 16)
                XCTAssertThrowsError(try read(&reader)) {
                    XCTAssertEqual($0 as? Reader.Failure, .truncatedUnit(4))
                }
                XCTAssertEqual(reader.position, 2)
                XCTAssertEqual(reader.nextLineNumber, 1)
                XCTAssertEqual(reader.decodedByteCount, 0)
                try reader.select(.bytes)
                XCTAssertEqual(try scalars(read(&reader)), (Array(prefix.dropFirst(2)) + suffix).map(UInt32.init))
            }
        }
    }

    func testUnpairedSurrogateLeavesFollowingUnitAvailable() throws {
        var reader = try Reader(bytes: [0xfe, 0xff, 0xd8, 0, 0, 65, 0xdc, 0], fileLimit: 16)
        let line = try read(&reader)
        XCTAssertEqual(scalars(line), [0xfffd, 65, 0xfffd])
        XCTAssertEqual(line.firstReplacement, 2)
        XCTAssertEqual(line.replacements, 2)
        XCTAssertEqual(line.utf8Warnings, 0)
        XCTAssertNil(line.firstUTF8Warning)
        var odd = try Reader(bytes: [0xff, 0xfe, 65], fileLimit: 16)
        XCTAssertThrowsError(try read(&odd)) {
            XCTAssertEqual($0 as? Reader.Failure, .truncatedUnit(2))
        }
        XCTAssertEqual(odd.position, 2)
        XCTAssertEqual(odd.decodedByteCount, 0)
    }

    func testUnicode151TableContents() throws {
        let mappings = XeCanonicalTables.decompositions
        let classes = XeCanonicalTables.classes
        XCTAssertEqual(mappings.count, 2061 * 3)
        XCTAssertEqual(classes.count, 388 * 3)
        // The four additional leading-mark pairs share the same table.
        let pairs = stride(from: 2, to: mappings.count, by: 3).filter { mappings[$0] < 0x80000000 }
        XCTAssertEqual(pairs.count, 941 + 4)
        // Both tables, in generator order, with big-endian UInt32 words.
        var data = Data()
        for word in mappings + classes {
            withUnsafeBytes(of: word.bigEndian) { data.append(contentsOf: $0) }
        }
        XCTAssertEqual(DisplayCatalogDigest.sha256(data),
                       "18ddf9e55008bf143f1b7389c1706e34f6d1337001e1e6d8f4a983d08b716ded")
    }

    func testCanonicalOrderBlockingExclusionsAndHangul() throws {
        let cases: [(String, Int64, [UInt32])] = [
            ("か\u{3099}", 1, [0x304c]), ("が", 2, [0x304b, 0x3099]),
            ("か\u{3099}", 0, [0x304b, 0x3099]),
            ("A\u{305}\u{301}", 1, [65, 0x305, 0x301]),
            ("X\u{315}\u{301}\u{300}", 2, [88, 0x301, 0x300, 0x315]),
            ("\u{958}", 1, [0x915, 0x93c]), ("\u{fb01}", 2, [0xfb01]),
            ("\u{1100}\u{1161}\u{11a8}", 1, [0xac01]), ("각", 2, [0x1100, 0x1161, 0x11a8])
        ]
        for (source, mode, expected) in cases {
            var reader = try Reader(bytes: Array(source.utf8), fileLimit: 64)
            XCTAssertEqual(try scalars(read(&reader, mode: mode)), expected)
        }
    }

    func testLimitsAndFailureLeaveTheNextLineUnread() throws {
        XCTAssertThrowsError(try Reader(bytes: [65, 66], fileLimit: 1)) {
            XCTAssertEqual($0 as? Reader.Failure, .fileLimit)
        }
        var reader = try Reader(bytes: Array("A\r\nが".utf8), fileLimit: 6)
        XCTAssertEqual(try read(&reader).text, "A")
        XCTAssertThrowsError(try read(&reader, limit: 1, mode: 2)) {
            XCTAssertEqual($0 as? Reader.Failure, .lineLimit(3))
        }
        XCTAssertThrowsError(try read(&reader, mode: 2)) {
            XCTAssertEqual($0 as? Reader.Failure, .decodedLimit(3))
        }
        XCTAssertEqual(reader.position, 2)
        XCTAssertEqual(reader.decodedByteCount, 2)
        XCTAssertEqual(reader.nextLineNumber, 2)
        let line = try read(&reader, limit: 1)
        XCTAssertEqual(line.bytes, 3..<6)
        XCTAssertEqual(reader.decodedByteCount, 6)
    }

    func testDecodedLimitWhileReadingBytesAndUTF16() throws {
        let samples: [([UInt8], Reader.Encoding, Int, Int, [UInt32])] = [
            ([0x80, 0x80], .bytes, 2, 1, [0x80, 0x80]),
            ([0x22, 0x6f], .utf16le, 2, 0, [0x6f22]),
            ([0x6f, 0x22], .utf16be, 2, 0, [0x6f22])
        ]
        for (bytes, encoding, budget, offset, expected) in samples {
            var limited = try Reader(bytes: bytes, encoding: encoding, fileLimit: budget)
            XCTAssertThrowsError(try read(&limited)) {
                XCTAssertEqual($0 as? Reader.Failure, .decodedLimit(offset))
            }
            XCTAssertEqual(limited.position, 0)
            XCTAssertEqual(limited.decodedByteCount, 0)
            XCTAssertEqual(limited.nextLineNumber, 1)
            let exact = encoding == .bytes ? 4 : 3
            var reader = try Reader(bytes: bytes, encoding: encoding, fileLimit: exact)
            XCTAssertEqual(try scalars(read(&reader)), expected)
            XCTAssertEqual(reader.decodedByteCount, exact)
        }
    }

    func testCompositionExclusionCanGrowPastEitherLimit() throws {
        // DEVANAGARI LETTER QA decomposes into KA + NUKTA even in NFC.
        let bytes = Array("A\r\n\u{958}".utf8)
        var limited = try Reader(bytes: bytes, fileLimit: 8)
        XCTAssertEqual(try read(&limited).text, "A")
        XCTAssertThrowsError(try read(&limited, limit: 1, mode: 1)) {
            XCTAssertEqual($0 as? Reader.Failure, .lineLimit(3))
        }
        XCTAssertThrowsError(try read(&limited, limit: 2, mode: 1)) {
            XCTAssertEqual($0 as? Reader.Failure, .decodedLimit(3))
        }
        XCTAssertEqual(limited.position, 2)
        XCTAssertEqual(limited.decodedByteCount, 2)
        XCTAssertEqual(limited.nextLineNumber, 2)
        XCTAssertEqual(try scalars(read(&limited, limit: 1)), [0x958])

        var exact = try Reader(bytes: bytes, fileLimit: 9)
        _ = try read(&exact)
        XCTAssertEqual(try scalars(read(&exact, limit: 2, mode: 1)), [0x915, 0x93c])
        XCTAssertEqual(exact.decodedByteCount, 9)
    }

    func testCancellationDuringNormalizationCanRetry() throws {
        enum Interrupted: Error { case stop }
        let text = "A" + String(repeating: "\u{315}\u{300}", count: 1024)
        let bytes = Array(("X\r\n" + text).utf8)
        var reader = try Reader(bytes: bytes, fileLimit: bytes.count)
        XCTAssertEqual(try read(&reader).text, "X")
        var baseline = reader
        var total = 0
        let expected = try XCTUnwrap(baseline.nextLine(limit: 2049, normalization: 1) { total += 1 })
        XCTAssertEqual(scalars(expected),
                       [0xc0] + Array(repeating: 0x300, count: 1023) + Array(repeating: 0x315, count: 1024))
        // Exercise every poll, including the sort comparisons. The exact
        // number of comparisons depends on the standard library.
        guard total > 0 else { return XCTFail("Missing cancellation checkpoints") }
        for target in 1...total {
            var polls = 0
            XCTAssertThrowsError(try reader.nextLine(limit: 2049, normalization: 1) {
                polls += 1
                if polls == target { throw Interrupted.stop }
            }) {
                XCTAssertTrue($0 is Interrupted)
            }
            XCTAssertEqual(polls, target)
            XCTAssertEqual(reader.position, 2)
            XCTAssertEqual(reader.decodedByteCount, 2)
            XCTAssertEqual(reader.nextLineNumber, 2)
        }
        let line = try read(&reader, limit: 2049, mode: 1)
        XCTAssertEqual(line.number, 2)
        XCTAssertEqual(line.bytes, 3..<bytes.count)
        XCTAssertEqual(scalars(line), scalars(expected))
        XCTAssertEqual(reader.decodedByteCount, bytes.count)
    }

    func testIncompleteLeadPreservesTheFollowingByteAndLogsAWarning() throws {
        let cases: [([UInt8], [UInt32])] = [
            ([0xc0, 65], [0xfffd, 65]), ([0xc1, 10], [0xfffd]),
            ([0xc0], [0xfffd]), ([0xe2, 0x82], [0xfffd]),
            ([0xf4, 0x90, 0x80, 0x80], [0xfffd]), ([0xf5, 0x80, 0x80, 0x80, 65], [0xfffd, 65]),
            ([0xf8, 0x80, 65], [0xfffd, 0x80, 65])
        ]
        for (bytes, values) in cases {
            var reader = try Reader(bytes: bytes, encoding: .utf8, fileLimit: 16)
            let row = try read(&reader)
            XCTAssertEqual(scalars(row), values)
            XCTAssertEqual(row.utf8Warnings, 1)
            XCTAssertEqual(row.firstUTF8Warning, 0)
            XCTAssertEqual(reader.position, bytes.count)
        }
    }

    func testBuiltinUTF8RejectsOverlongFormsAndSurrogates() throws {
        let cases: [[UInt8]] = [
            [0xc0, 0x80], [0xc1, 0x81], [0xc1, 0xbf],
            [0xe0, 0x80, 0x80], [0xe0, 0x9f, 0xbf],
            [0xed, 0xa0, 0x80], [0xed, 0xbf, 0xbf],
            [0xf0, 0x80, 0x80, 0x80], [0xf0, 0x8f, 0xbf, 0xbf]
        ]
        for bytes in cases {
            var reader = try Reader(bytes: bytes, encoding: .utf8, fileLimit: 16)
            XCTAssertThrowsError(try read(&reader)) {
                XCTAssertEqual($0 as? Reader.Failure, .unsupportedSequence(0))
            }
            XCTAssertEqual(reader.position, 0)
        }
    }

    func testBuiltinAndMappedUTF8ScalarBoundaries() throws {
        let cases: [([UInt8], UInt32)] = [
            ([0xc2, 0x80], 0x80), ([0xdf, 0xbf], 0x7ff),
            ([0xe0, 0xa0, 0x80], 0x800), ([0xed, 0x9f, 0xbf], 0xd7ff),
            ([0xee, 0x80, 0x80], 0xe000), ([0xef, 0xbf, 0xbe], 0xfffe),
            ([0xef, 0xbf, 0xbf], 0xffff),
            ([0xf0, 0x90, 0x80, 0x80], 0x10000), ([0xf4, 0x8f, 0xbf, 0xbf], 0x10ffff)
        ]
        for encoding: Reader.Encoding in [.utf8, .mappedUTF8] {
            for (bytes, scalar) in cases {
                var reader = try Reader(bytes: bytes, encoding: encoding, fileLimit: bytes.count)
                let line = try read(&reader, limit: 1)
                XCTAssertEqual(scalars(line), [scalar])
                XCTAssertEqual(line.replacements, 0)
                XCTAssertNil(line.firstReplacement)
                XCTAssertEqual(line.utf8Warnings, 0)
                XCTAssertEqual(line.bytes, bytes.indices)
                XCTAssertEqual(reader.decodedByteCount, bytes.count)
            }
            var bom = try Reader(bytes: [0xef, 0xbb, 0xbf, 65], encoding: encoding, fileLimit: 4)
            XCTAssertEqual(try scalars(read(&bom)), [0xfeff, 65])
        }
    }

    func testMappedUTF8CountsSubstitutionsWithoutBuiltinWarnings() throws {
        let cases: [([UInt8], Int)] = [
            ([0xc0, 0x80], 2), ([0xc1, 0xbf], 2),
            ([0xe0, 0x80, 0x80], 3), ([0xe0, 0x9f, 0xbf], 3),
            ([0xed, 0xa0, 0x80], 3), ([0xed, 0xbf, 0xbf], 3),
            ([0xf0, 0x8f, 0xbf, 0xbf], 4),
            ([0xf0, 0x80, 0x80, 0x80], 4), ([0xf4, 0x90, 0x80, 0x80], 4),
            ([0xf5, 0x80, 0x80, 0x80], 4), ([0xe2, 0x82], 1)
        ]
        for (bytes, count) in cases {
            var reader = try Reader(bytes: bytes + [13, 10, 65], encoding: .mappedUTF8, fileLimit: 32)
            let line = try read(&reader)
            XCTAssertEqual(scalars(line), Array(repeating: 0xfffd, count: count))
            XCTAssertEqual(line.replacements, count)
            XCTAssertEqual(line.firstReplacement, 0)
            XCTAssertEqual(line.utf8Warnings, 0)
            XCTAssertNil(line.firstUTF8Warning)
            XCTAssertEqual(try read(&reader).text, "A")
        }
    }

    func testChangingEncodingAfterCRAndRetryingAcrossLF() throws {
        for prefix: [UInt8] in [[], [10, 0]] {
            var reader = try Reader(bytes: [65, 13] + prefix + [0x42, 0xd8, 0, 0xdc], fileLimit: 12)
            XCTAssertEqual(try read(&reader).text, "A")
            try reader.select(.utf16le)
            XCTAssertThrowsError(try read(&reader, limit: 0)) {
                XCTAssertEqual($0 as? Reader.Failure, .lineLimit(2 + prefix.count))
            }
            XCTAssertEqual(reader.position, 2)
            XCTAssertEqual(reader.decodedByteCount, 2)
            XCTAssertEqual(reader.nextLineNumber, 2)
            let next = try read(&reader)
            XCTAssertEqual(next.bytes, (2 + prefix.count)..<(6 + prefix.count))
            XCTAssertEqual(scalars(next), [0x20800])
            XCTAssertEqual(reader.decodedByteCount, 6 + prefix.count / 2)
        }
    }

    func testUTF16SurrogateBeforeNewlineAndAnotherHighUnit() throws {
        var reader = try Reader(bytes: [0xd8, 0, 0, 10, 0, 66], encoding: .utf16be, fileLimit: 16)
        let line = try read(&reader)
        XCTAssertEqual(scalars(line), [0xfffd])
        XCTAssertEqual(line.replacements, 1)
        XCTAssertEqual(line.utf8Warnings, 0)
        XCTAssertEqual(try read(&reader).text, "B")
        var two = try Reader(bytes: [0xd8, 0, 0xd8, 1], encoding: .utf16be, fileLimit: 16)
        XCTAssertThrowsError(try read(&two)) {
            XCTAssertEqual($0 as? Reader.Failure, .unsupportedSequence(2))
        }
        XCTAssertEqual(two.position, 0)
    }

    func testEmptyFileBytesAndSingleZero() throws {
        var empty = try Reader(bytes: [], fileLimit: 0)
        XCTAssertNil(try empty.nextLine(limit: 0, checkpoint: {}))
        var zero = try Reader(bytes: [0], fileLimit: 4)
        XCTAssertEqual(zero.encoding, .utf16be)
        XCTAssertThrowsError(try read(&zero)) {
            XCTAssertEqual($0 as? Reader.Failure, .truncatedUnit(0))
        }
        try zero.select(Reader.mode("bytes"))
        XCTAssertEqual(try scalars(read(&zero)), [0])
        #if _endian(little)
        XCTAssertEqual(try Reader.mode("utf16"), .utf16le)
        #else
        XCTAssertEqual(try Reader.mode("utf16"), .utf16be)
        #endif
    }

    func testNormalizationIsScopedToThePhysicalLine() throws {
        // Unicode 15.1 NormalizationTest, Part 0, and additional initial marks.
        let hebrew = "\u{5b8}\u{5b9}\u{5b1}\u{591}\u{5c3}\u{5b0}\u{5ac}\u{59f}"
        let marks = "\u{315}\u{301}\u{300}"
        for mode: Int64 in [1, 2] {
            var reader = try Reader(bytes: Array((hebrew + "\r\n" + marks).utf8), fileLimit: 64)
            XCTAssertEqual(try scalars(read(&reader, mode: mode)), [1464, 1457, 1465, 1425, 1475, 1456, 1452, 1439])
            XCTAssertEqual(try scalars(read(&reader, mode: mode)), [0x315, 0x301, 0x300])
            let standard = try XeCanonical.normalize(marks, composing: mode == 1, limit: 3, checkpoint: {})
            XCTAssertEqual(standard.unicodeScalars.map(\.value), [0x301, 0x300, 0x315])
        }
        let samples: [(String, [UInt32])] = [
            ("\u{308}\u{301}", [0x308, 0x301]), ("\u{308}\u{334}\u{301}", [0x344, 0x334]),
            ("q\u{308}\u{334}\u{301}", [113, 0x334, 0x308, 0x301]),
            ("\u{f71}\u{334}\u{f72}", [0xf73, 0x334]), ("\u{105d2}\u{307}", [0x105d2, 0x307])
        ]
        for (source, expected) in samples {
            var reader = try Reader(bytes: Array(source.utf8), fileLimit: 64)
            XCTAssertEqual(try scalars(read(&reader, mode: 1)), expected)
        }
    }

    func testNormalizationAfterLeadingNoncharactersAndDecomposition() throws {
        let samples: [(String, [UInt32], [UInt32], Int)] = [
            ("\u{ffff}\u{315}\u{300}", [0x315, 0x300], [0x315, 0x300], 1),
            ("\u{315}\u{ffff}\u{300}", [0x315, 0x300], [0x315, 0x300], 1),
            ("\u{344}", [0x308, 0x301], [0x308, 0x301], 0),
            ("\u{344}\u{323}", [0x344, 0x323], [0x308, 0x323, 0x301], 0),
            ("\u{ffff}\u{344}\u{323}", [0x344, 0x323], [0x308, 0x323, 0x301], 1)
        ]
        for (source, composed, decomposed, removed) in samples {
            for mode: Int64 in [0, 1, 2] {
                var reader = try Reader(bytes: Array(source.utf8), fileLimit: 64)
                let row = try read(&reader, mode: mode)
                let raw = source.unicodeScalars.map(\.value)
                let expected = mode == 1 ? composed : decomposed
                XCTAssertEqual(scalars(row), mode == 0 ? raw : expected)
                XCTAssertEqual(row.removedNoncharacters, mode == 0 ? 0 : removed)
                XCTAssertEqual(row.replacements, 0)
                XCTAssertEqual(reader.position, source.utf8.count)
            }
        }
    }

    func testNoncharacterHandlingAndTrailingSpacesStillConsumeLimits() throws {
        let bytes = Array("e\u{ffff}\u{301}  \u{ffff}\n".utf8)
        for mode: Int64 in [-1, 0, 1, 2, 3] {
            var reader = try Reader(bytes: bytes, fileLimit: bytes.count)
            XCTAssertThrowsError(try read(&reader, limit: 4, mode: mode)) {
                XCTAssertEqual($0 as? Reader.Failure, .lineLimit(7))
            }
            XCTAssertEqual(reader.position, 0)
            let line = try read(&reader, limit: 6, mode: mode)
            let raw: [UInt32] = [101, 0xffff, 0x301, 32, 32, 0xffff]
            XCTAssertEqual(scalars(line), mode == 1 ? [0xe9] : mode == 2 ? [101, 0x301] : raw)
            XCTAssertEqual(line.removedNoncharacters, (1...2).contains(mode) ? 2 : 0)
            XCTAssertEqual(line.bytes, 0..<(bytes.count - 1))
            XCTAssertEqual(reader.decodedByteCount, bytes.count)
        }
    }

    func testCancellationDuringDecodingDoesNotConsumeTheLine() throws {
        enum Stop: Error { case now }
        let text = String(repeating: "A", count: 2048)
        var reader = try Reader(bytes: Array(text.utf8), fileLimit: 2048)
        var calls = 0
        XCTAssertThrowsError(try reader.nextLine(limit: 2048) {
            calls += 1
            if calls == 2 { throw Stop.now }
        }) { XCTAssertTrue($0 is Stop) }
        XCTAssertEqual(reader.position, 0)
        XCTAssertEqual(reader.nextLineNumber, 1)
        XCTAssertEqual(reader.decodedByteCount, 0)
        XCTAssertEqual(try read(&reader, limit: 2048).text, text)
    }
}
