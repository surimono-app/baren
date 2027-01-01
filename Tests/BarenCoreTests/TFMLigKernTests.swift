import Foundation
import XCTest
import BarenParagraph

final class TFMLigKernTests: XCTestCase {
    private let tenPoints: Int64 = 655_360

    func testAllLigatureOperationsContinueAtTheExpectedPair() throws {
        let cases: [(operation: UInt8, output: String, origins: [String], kernBefore: Int?)] = [
            (0, "W", ["ABC"], nil),
            (1, "VC", ["AB", "C"], nil),
            (2, "UC", ["AB", "C"], nil),
            (3, "UBC", ["A", "B", "C"], 2),
            (5, "XBC", ["A", "B", "C"], 2),
            (6, "AW", ["A", "BC"], nil),
            (7, "AVC", ["A", "B", "C"], nil),
            (11, "AXBC", ["A", "", "B", "C"], 3),
        ]
        for example in cases {
            let font = try metrics(entries: ["A": 0, "X": 2, "B": 4], ligKern: [
                lig("B", example.operation, "X", skip: 0), lig("X", 0, "U"),
                lig("B", 0, "V", skip: 0), lig("C", 0, "W"), kern("C", 0),
            ], kerns: [0x0000_8000])
            let message = "ligature operation \(example.operation)"
            XCTAssertEqual(font.pairAction(after: slot("A"), before: slot("B")),
                           .ligature(operation: example.operation, replacement: slot("X")), message)
            let input = Array("ABC".utf8)
            let result = try font.shapeLigKern(input, at: tenPoints)
            let output = glyphs(result)
            let expectedSlots = Array(example.output.utf8)
            XCTAssertEqual(output.map(\.slot), expectedSlots, message)
            XCTAssertEqual(output.map { String(decoding: $0.source.map(\.slot), as: UTF8.self) }, example.origins, message)
            XCTAssertEqual(output.flatMap { $0.source.map(\.index) }, [0, 1, 2], message)
            XCTAssertEqual(output.map(\.ligature), expectedSlots.map { !input.contains($0) }, message)
            let advance: Int64 = 327_680
            let gap: Int64 = 20_480
            let xs = expectedSlots.indices.map { index in
                Int64(index) * advance + (example.kernBefore.map { index >= $0 } == true ? gap : 0)
            }
            XCTAssertEqual(output.map(\.xSP), xs, message)
            XCTAssertEqual(output.map(\.advanceSP), Array(repeating: advance, count: xs.count), message)
            XCTAssertEqual(kerns(result), example.kernBefore == nil ? [] : [gap], message)
            XCTAssertEqual(result.widthSP, Int64(xs.count) * advance + (example.kernBefore == nil ? 0 : gap), message)
        }
    }

    func testBoundaryProgramsAndNoBoundaryFlags() throws {
        let font = try metrics(entries: ["A": 3, "U": 4], ligKern: [
            instruction(255, slot("Z"), 0, 0),
            kern("A", 0, skip: 0), lig("B", 2, "U"),
            kern("Z", 1), lig("Z", 1, "W"),
            instruction(255, 0, 0, 1),
        ], kerns: [0x0001_0000, 0xffff_8000])
        XCTAssertEqual(font.rightBoundaryCharacter, slot("Z"))
        let cases: [(left: Bool, right: Bool, x: Int64, width: Int64, kerns: [Int64])] = [
            (true, true, 40_960, 348_160, [40_960, -20_480]),
            (false, true, 0, 307_200, [-20_480]),
            (true, false, 40_960, 368_640, [40_960]),
            (false, false, 0, 327_680, []),
        ]
        for example in cases {
            let result = try font.shapeLigKern([slot("A")], at: tenPoints,
                                               leftBoundary: example.left, rightBoundary: example.right)
            XCTAssertEqual(glyphs(result).map(\.xSP), [example.x])
            XCTAssertEqual(result.widthSP, example.width)
            XCTAssertEqual(kerns(result), example.kerns)
        }

        let boundaryGlyphs = try glyphs(font.shapeLigKern([slot("B")], at: tenPoints))
        XCTAssertEqual(boundaryGlyphs.count, 1)
        let ligature = try XCTUnwrap(boundaryGlyphs.first)
        XCTAssertEqual(ligature.slot, slot("W"))
        XCTAssertTrue(ligature.ligature)
        XCTAssertEqual(ligature.boundaryHits, [.left, .right])
        XCTAssertEqual(ligature.source.map(\.slot), [slot("B")])

        let realBoundarySlot = try font.shapeLigKern(Array("AZ".utf8), at: tenPoints)
        XCTAssertEqual(glyphs(realBoundarySlot).map(\.slot), Array("AZ".utf8))
        XCTAssertEqual(glyphs(realBoundarySlot).map(\.xSP), [40_960, 348_160])
        XCTAssertEqual(glyphs(realBoundarySlot).map(\.boundaryHits), [[], []])
        XCTAssertEqual(realBoundarySlot.widthSP, 675_840)
    }

    func testRestartSkipHighKernIndexAndScaling() throws {
        var program = [UInt32](repeating: lig("E", 0, "U"), count: 259)
        program[0] = instruction(254, 0, 1, 0) // Restart at 256.
        program[1] = instruction(254, 0, 1, 1) // Restart at 257.
        program[256] = lig("B", 0, "U", skip: 1)
        program[257] = lig("C", 0, "V")
        program[258] = kern("C", 256)
        let font = try metrics(entries: ["A": 0, "D": 1], ligKern: program,
                               kerns: Array(repeating: 0, count: 256) + [0xffff_0000], widths: [0, 0x0008_0000, 0x0005_0000],
                               widthIndices: ["C": 2])
        XCTAssertEqual(font.pairAction(after: slot("A"), before: slot("B")), .ligature(operation: 0, replacement: slot("U")))
        XCTAssertEqual(font.pairAction(after: slot("D"), before: slot("C")), .ligature(operation: 0, replacement: slot("V")))
        XCTAssertEqual(font.pairAction(after: slot("A"), before: slot("C")), .kern(0xffff_0000))
        XCTAssertNil(font.pairAction(after: slot("A"), before: slot("E")))

        let cases: [(size: Int64, kern: Int64, secondX: Int64, width: Int64)] = [
            (655_399, -40_963, 286_736, 491_548),
            (8_388_609, -524_288, 3_670_016, 6_291_456),
        ]
        for example in cases {
            let result = try font.shapeLigKern(Array("AC".utf8), at: example.size)
            XCTAssertEqual(glyphs(result).map(\.slot), Array("AC".utf8))
            XCTAssertEqual(glyphs(result).map(\.xSP), [0, example.secondX])
            XCTAssertEqual(kerns(result), [example.kern])
            XCTAssertEqual(result.widthSP, example.width)
        }
    }

    func testRestartWordHaltsDuringScanningAndAtItsOwnTarget() throws {
        let input = Array("AB".utf8)
        for skip: UInt8 in [129, 254, 255] {
            let halt = instruction(skip, 0, 0, 0)
            for program in [[halt], [kern("C", 0, skip: 0), halt],
                            [kern("C", 0, skip: 1), kern("B", 0), halt],
                            [instruction(skip, 0, 0, 1), halt, kern("B", 0)]] {
                let font = try metrics(entries: ["A": 0], ligKern: program, kerns: [0x0000_8000])
                XCTAssertNil(font.pairAction(after: slot("A"), before: slot("B")))
                let run = try font.shapeLigKern(input, at: tenPoints)
                XCTAssertEqual(glyphs(run).map(\.slot), input)
                XCTAssertEqual(glyphs(run).map(\.xSP), [0, 327_680])
                XCTAssertEqual(run.widthSP, 655_360)
                XCTAssertTrue(kerns(run).isEmpty)
            }
        }
    }

    func testOnlyCharacterEntryFollowsRestart() throws {
        // A and the left boundary both enter at zero. The latter halts,
        // while a pair of printed A slots follows the restart to word 1.
        for skip: UInt8 in [129, 254, 255] {
            let font = try metrics(entries: ["A": 0], ligKern: [
                instruction(skip, 0, 0, 1), kern("A", 0), instruction(255, 0, 0, 0),
            ], kerns: [0x0000_8000])
            let first = try font.shapeLigKern([slot("A")], at: tenPoints)
            XCTAssertEqual(glyphs(first).map(\.xSP), [0])
            XCTAssertTrue(kerns(first).isEmpty)
            XCTAssertEqual(first.widthSP, 327_680)
            let pair = try font.shapeLigKern(Array("AA".utf8), at: tenPoints)
            XCTAssertEqual(kerns(pair), [20_480])
            XCTAssertEqual(glyphs(pair).map(\.xSP), [0, 348_160])
            XCTAssertEqual(pair.widthSP, 675_840)
        }
    }

    func testOtherSevenBitLigatureBytesReplaceBothAndContinue() throws {
        // A raw TFM can contain values that PLtoTF does not normally emit.
        // The public lookup still describes the exact byte in the file.
        for operation in UInt8(0)...127 where ![1, 2, 3, 5, 6, 7, 11].contains(operation) {
            let font = try metrics(entries: ["A": 0, "X": 1], ligKern: [
                lig("B", operation, "X"), lig("C", 0, "U"),
            ])
            XCTAssertEqual(font.pairAction(after: slot("A"), before: slot("B")),
                           .ligature(operation: operation, replacement: slot("X")))
            let run = try font.shapeLigKern(Array("ABC".utf8), at: tenPoints)
            let out = glyphs(run)
            XCTAssertEqual(out.map(\.slot), [slot("U")])
            XCTAssertEqual(out.map { $0.source.map(\.index) }, [[0, 1, 2]])
            XCTAssertEqual(run.widthSP, 327_680)
        }
    }

    func testEachOpcodeAtAnImplicitBoundary() throws {
        for operation: UInt8 in [0, 1, 2, 3, 5, 6, 7, 11] {
            let left = try metrics(entries: [:], ligKern: [
                lig("A", operation, "X"), instruction(255, 0, 0, 0),
            ])
            let right = try metrics(entries: ["A": 1], ligKern: [
                instruction(255, slot("Z"), 0, 0), lig("Z", operation, "X"),
            ])
            let a = [slot("A")]
            let l = glyphs(try left.shapeLigKern(a, at: tenPoints))
            let r = glyphs(try right.shapeLigKern(a, at: tenPoints))
            let retainAfter = [1, 3, 5, 7, 11].contains(operation)
            let retainBefore = [2, 3, 6, 7, 11].contains(operation)
            XCTAssertEqual(l.map(\.slot), Array((retainAfter ? "XA" : "X").utf8))
            XCTAssertEqual(r.map(\.slot), Array((retainBefore ? "AX" : "X").utf8))
            XCTAssertEqual(l.map(\.boundaryHits), retainAfter ? [[.left], []] : [[.left]])
            XCTAssertEqual(r.map(\.boundaryHits), retainBefore ? [[], [.right]] : [[.right]])
            for output in [l, r] {
                XCTAssertEqual(output.map(\.ligature), output.map { $0.slot == slot("X") })
                XCTAssertEqual(output.flatMap { $0.source.map(\.slot) }, a)
            }
        }
    }

    func testBoundaryMarkIsTransferredOnlyOnceInAChain() throws {
        let left = try metrics(entries: [:], ligKern: [
            lig("A", 2, "U", skip: 0), lig("U", 1, "W"), instruction(255, 0, 0, 0),
        ])
        let right = try metrics(entries: ["A": 1, "U": 2], ligKern: [
            instruction(255, slot("Z"), 0, 0), lig("Z", 1, "U"), lig("Z", 2, "W"),
        ])
        let l = glyphs(try left.shapeLigKern([slot("A")], at: tenPoints))
        let r = glyphs(try right.shapeLigKern([slot("A")], at: tenPoints))
        XCTAssertEqual(l.map(\.slot), Array("WU".utf8))
        XCTAssertEqual(l.map(\.boundaryHits), [[.left], []])
        XCTAssertEqual(l.map { $0.source.map(\.slot) }, [[], [slot("A")]])
        XCTAssertEqual(r.map(\.slot), Array("UW".utf8))
        XCTAssertEqual(r.map(\.boundaryHits), [[], [.right]])
        XCTAssertEqual(r.map { $0.source.map(\.slot) }, [[slot("A")], []])
    }

    func testMalformedProgramsKeepLegacyPairLookupAndFailShaping() throws {
        let invalid = [instruction(254, 0, 0, 1), kern("B", 0)] // Bad restart and a missing kern word.
        for word in invalid {
            let font = try metrics(entries: ["A": 0], ligKern: [word])
            XCTAssertNil(font.pairAction(after: slot("A"), before: slot("B")))
            XCTAssertThrowsError(try font.shapeLigKern(Array("AB".utf8), at: tenPoints)) {
                XCTAssertEqual($0 as? LigKernError, .invalidProgram)
            }
        }

        XCTAssertThrowsError(try metrics(entries: ["A": 1], ligKern: [lig("B", 0, "U")])) {
            XCTAssertEqual($0 as? TeXFontMetrics.ParseError, .invalidCharacterIndex)
        }
        let boundary = try metrics(entries: [:], ligKern: [instruction(255, 0, 0, 1)])
        XCTAssertThrowsError(try boundary.shapeLigKern([slot("A")], at: tenPoints)) {
            XCTAssertEqual($0 as? LigKernError, .invalidProgram)
        }
        let unknown = try metrics(entries: ["A": 0], ligKern: [lig("B", 0, "@")])
        XCTAssertThrowsError(try unknown.shapeLigKern(Array("AB".utf8), at: tenPoints)) {
            XCTAssertEqual($0 as? LigKernError, .missingSlot(self.slot("@")))
        }
        XCTAssertThrowsError(try unknown.shapeLigKern([slot("@")], at: tenPoints)) {
            XCTAssertEqual($0 as? LigKernError, .missingSlot(self.slot("@")))
        }
        XCTAssertThrowsError(try unknown.shapeLigKern([], at: -1)) {
            XCTAssertEqual($0 as? LigKernError, .invalidFontSize)
        }
    }

    func testCancellationDuringLongLigKernScan() throws {
        let program = [UInt32](repeating: lig("B", 0, "U", skip: 0), count: 96) + [lig("C", 0, "W")]
        let font = try metrics(entries: ["A": 0], ligKern: program)
        let input = Array("AC".utf8)
        XCTAssertEqual(glyphs(try font.shapeLigKern(input, at: tenPoints)).map(\.slot), [slot("W")])

        enum Cancelled: Error { case requested }
        var polls = 0
        XCTAssertThrowsError(try font.shapeLigKern(input, at: tenPoints, checkpoint: {
            polls += 1
            if polls == 2 { throw Cancelled.requested }
        })) { XCTAssertEqual($0 as? Cancelled, .requested) }
        XCTAssertEqual(polls, 2)
        XCTAssertThrowsError(try font.shapeLigKern(input, at: tenPoints, limits: LigKernLimits(work: 60))) {
            XCTAssertEqual($0 as? LigKernError, .workLimit)
        }
    }

    func testLongLigaturePreservesEverySourceIndexWithoutRecursion() throws {
        // Appending B to the current A makes another A. Although the
        // result slot is unchanged, each operation consumes one source.
        let font = try metrics(entries: ["A": 0], ligKern: [lig("B", 0, "A")])
        let input = [slot("A")] + Array(repeating: slot("B"), count: 8_191)
        let result = try font.shapeLigKern(input, at: tenPoints, limits: .init(nodes: 1))
        XCTAssertEqual(result.nodes.count, 1)
        let merged = try XCTUnwrap(glyphs(result).first)
        XCTAssertTrue(merged.ligature)
        XCTAssertEqual(merged.slot, slot("A"))
        XCTAssertEqual(merged.source.map(\.index), Array(input.indices))
        XCTAssertEqual(merged.source.map(\.slot), input)
        XCTAssertEqual(result.widthSP, 327_680)
        XCTAssertThrowsError(try font.shapeLigKern(input + [slot("B")], at: tenPoints)) {
            XCTAssertEqual($0 as? LigKernError, .inputLimit)
        }
    }

    func testZeroKernConsumesANodeAndWorkLimitsAreInclusive() throws {
        let font = try metrics(entries: ["A": 0], ligKern: [kern("B", 0)], kerns: [0])
        let input = Array("AB".utf8)
        let result = try font.shapeLigKern(input, at: tenPoints)
        XCTAssertEqual(result.nodes.count, 3)
        XCTAssertEqual(kerns(result), [0])
        XCTAssertEqual(glyphs(result).map(\.xSP), [0, 327_680])
        XCTAssertEqual(result.widthSP, 655_360)
        let exact = LigKernLimits(input: 2, work: result.work, nodes: 3)
        XCTAssertEqual(try font.shapeLigKern(input, at: tenPoints, limits: exact), result)
        XCTAssertThrowsError(try font.shapeLigKern(input, at: tenPoints, limits: .init(nodes: 2))) {
            XCTAssertEqual($0 as? LigKernError, .nodeLimit)
        }
        XCTAssertThrowsError(try font.shapeLigKern(input, at: tenPoints, limits: .init(work: result.work - 1))) {
            XCTAssertEqual($0 as? LigKernError, .workLimit)
        }
        let empty = try font.shapeLigKern([], at: tenPoints, limits: .init(input: 0, nodes: 0))
        XCTAssertTrue(empty.nodes.isEmpty)
        XCTAssertEqual(empty.widthSP, 0)
        XCTAssertEqual(empty.work, 0)
        for limits in [LigKernLimits(work: 0), .init(input: -1), .init(nodes: -1)] {
            XCTAssertThrowsError(try font.shapeLigKern([], at: tenPoints, limits: limits)) {
                XCTAssertEqual($0 as? LigKernError, .invalidLimits)
            }
        }
    }

    func testRepeatedAndAlternatingPairsCannotRunForever() throws {
        let input = Array("AB".utf8)
        // Retaining the same pair is distinct from consuming a slot.
        for instruction in [lig("B", 1, "A"), lig("B", 2, "B"), lig("B", 3, "B")] {
            let font = try metrics(entries: ["A": 0], ligKern: [instruction])
            XCTAssertThrowsError(try font.shapeLigKern(input, at: tenPoints)) {
                XCTAssertEqual($0 as? LigKernError, .nonProgressingLigature)
            }
        }
        let cycle = try metrics(entries: ["A": 0, "C": 1],
                                ligKern: [lig("B", 1, "C"), lig("B", 1, "A")])
        XCTAssertThrowsError(try cycle.shapeLigKern(input, at: tenPoints, limits: .init(work: 256))) {
            XCTAssertEqual($0 as? LigKernError, .workLimit)
        }
    }

    func testFinalCheckpointCanCancelEvenAnEmptyRun() throws {
        let font = try metrics(entries: [:], ligKern: [])
        enum Stop: Error { case now }
        var calls = 0
        XCTAssertThrowsError(try font.shapeLigKern([], at: tenPoints, checkpoint: {
            calls += 1
            if calls == 2 { throw Stop.now }
        })) { XCTAssertTrue($0 is Stop) }
        XCTAssertEqual(calls, 2)
        XCTAssertThrowsError(try font.shapeLigKern([], at: 1 << 27)) {
            XCTAssertEqual($0 as? LigKernError, .invalidFontSize)
        }
    }

    private func slot(_ character: Character) -> UInt8 { character.asciiValue! }

    private func glyphs(_ result: LigKernResult) -> [LigKernGlyph] {
        result.nodes.compactMap { node in
            guard case .glyph(let glyph) = node else { return nil }
            return glyph
        }
    }

    private func kerns(_ result: LigKernResult) -> [Int64] {
        result.nodes.compactMap { node in
            guard case .kern(let amount) = node else { return nil }
            return amount
        }
    }

    private func instruction(_ skip: UInt8, _ right: UInt8, _ operation: UInt8, _ operand: UInt8) -> UInt32 {
        UInt32(skip) << 24 | UInt32(right) << 16 | UInt32(operation) << 8 | UInt32(operand)
    }

    private func lig(_ right: Character, _ operation: UInt8, _ replacement: Character, skip: UInt8 = 128) -> UInt32 {
        instruction(skip, slot(right), operation, slot(replacement))
    }

    private func kern(_ right: Character, _ index: UInt16, skip: UInt8 = 128) -> UInt32 {
        instruction(skip, slot(right), 128 + UInt8(index >> 8), UInt8(truncatingIfNeeded: index))
    }

    /// Original 8-bit TFM bytes. The fixtures use A...Z with explicit widths
    /// and zero height, depth and italic correction. All numeric literals
    /// describe the constructed metrics, with no font or file dependency.
    private func metrics(entries: [Character: UInt8], ligKern: [UInt32], kerns: [UInt32] = [],
                         widths: [UInt32] = [0, 0x0008_0000], widthIndices: [Character: UInt8] = [:]) throws -> TeXFontMetrics {
        let characters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { character -> UInt32 in
            let width = UInt32(widthIndices[character] ?? 1) << 24
            guard let entry = entries[character] else { return width }
            return width | 0x100 | UInt32(entry)
        }
        let words: [UInt32] = [0, 10 << 20] + characters + widths + [0, 0, 0] + ligKern + kerns
        let counts: [UInt16] = [UInt16(6 + words.count), 2, 65, 90, UInt16(widths.count), 1, 1, 1,
                                UInt16(ligKern.count), UInt16(kerns.count), 0, 0]
        let bytes = counts.flatMap { withUnsafeBytes(of: $0.bigEndian) { Array($0) } }
            + words.flatMap { withUnsafeBytes(of: $0.bigEndian) { Array($0) } }
        return try TeXFontMetrics(data: Data(bytes))
    }
}
