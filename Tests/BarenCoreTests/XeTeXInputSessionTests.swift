import Foundation
import XCTest
@testable import BarenCore

final class XeTeXInputSessionTests: XCTestCase {
    private typealias Session = XeTeXInputSession
    private typealias File = Session.File

    private func source(_ bytes: [UInt8], _ path: String = "main.tex") -> ResolvedInput {
        ResolvedInput(path: path, file: .bytes(Data(bytes)), origin: path)
    }

    private func read(_ file: File, _ budget: inout TeXInputBudget, _ normalization: Int64 = 0) throws -> XeTeXInput.Line? {
        try file.nextLine(budget: &budget, normalization: normalization, checkpoint: {})
    }

    func testWarningCountsDependOnInputBytes() throws {
        let cases: [([UInt8], [UInt32], Int)] = [
            ([0xf7, 0xbf, 0xbf, 0xbf], [0xfffd], 1),
            ([0xff], [0xfffd], 1), ([0xbf], [0xbf], 0),
            ([0, 0], [0, 0], 0), ([0xef, 0xbb], [0xfffd], 1),
            ([0xef, 0xbf, 0xbd, 0xef, 0xbf, 0xbd], [0xfffd, 0xfffd], 0),
            ([0xe2, 0x82, 0xef, 0xbf, 0xbd], [0xfffd, 0xfffd], 1),
            ([0xe2, 0x82, 0xe2, 0x82], [0xfffd, 0xfffd], 2)
        ]
        for (bytes, expected, count) in cases {
            var budget = TeXInputBudget()
            let session = Session()
            let file = try session.open(source(bytes), budget: &budget)
            let line = try XCTUnwrap(read(file, &budget))
            XCTAssertEqual(line.encoding, .utf8)
            XCTAssertEqual(line.text.unicodeScalars.map(\.value), expected)
            XCTAssertEqual(line.utf8Warnings, count)
            XCTAssertEqual(session.replacements, count)
            XCTAssertEqual(session.warnings, count == 0 ? [] :
                           [.init(file: "main.tex", line: 1, firstByte: 0, count: count)])
            XCTAssertNil(try read(file, &budget))
        }
    }

    func testSignatureAloneHasNoPhysicalLine() throws {
        var budget = TeXInputBudget()
        let session = Session()
        for bytes: [UInt8] in [[], [0xef, 0xbb, 0xbf], [0xff, 0xfe], [0xfe, 0xff]] {
            let file = try session.open(source(bytes), budget: &budget)
            XCTAssertNil(try read(file, &budget))
            XCTAssertEqual(file.input.position, bytes.count)
            XCTAssertEqual(file.input.nextLineNumber, 1)
        }
        XCTAssertEqual(budget.bytesRead, 7)
        XCTAssertEqual(session.decodedBytes, 0)
        XCTAssertEqual(session.lines, 0)
    }

    func testUTF16CRLFConsumesOneBreakInBothByteOrders() throws {
        for little in [false, true] {
            var budget = TeXInputBudget()
            let session = Session()
            let codes: [UInt8] = [65, 13, 10, 66, 13, 10]
            let bytes = codes.flatMap { n -> [UInt8] in little ? [n, 0] : [0, n] }
            let file = try session.open(source(bytes), budget: &budget)
            for (i, text) in ["A", "B"].enumerated() {
                let line = try XCTUnwrap(read(file, &budget))
                XCTAssertEqual(line.text, text)
                XCTAssertEqual(line.encoding, little ? .utf16le : .utf16be)
                XCTAssertEqual(line.number, i + 1)
                XCTAssertEqual(line.bytes, (6 * i)..<(6 * i + 2))
            }
            XCTAssertNil(try read(file, &budget))
            XCTAssertEqual(session.lines, 2)
            XCTAssertEqual(session.decodedBytes, 6)
            XCTAssertEqual(budget.bytesRead, 12)
        }
    }

    func testDecodedHostTextCannotReplaceTheOriginalBytes() throws {
        let file = TeXInputFile.decodedUTF8("longer", Data([0x22, 0x6f]))
        let source = ResolvedInput(path: "a", file: file, origin: "a")
        var budget = TeXInputBudget()
        let session = Session()
        session.defaultEncoding = .utf16le
        let input = try session.open(source, budget: &budget)
        XCTAssertEqual(try read(input, &budget)?.text, "漢")
        XCTAssertEqual(session.decodedBytes, 3)
        XCTAssertEqual(budget.bytesRead, 6)
    }

    func testNestedInputCanDenyEvenTheFinalDeferredLF() throws {
        for spare in 0...1 {
            var budget = TeXInputBudget()
            XCTAssertTrue(budget.charge(ProjectInputs.jobLimit - 5 - spare, for: .data))
            let session = Session()
            let parent = try session.open(source([0xff, 13, 10]), budget: &budget)
            XCTAssertEqual(try read(parent, &budget)?.replacements, 1)
            let child = try session.open(source([65], "inner.tex"), budget: &budget)
            XCTAssertEqual(try read(child, &budget)?.text, "A")
            XCTAssertEqual(session.decodedBytes, 5)
            XCTAssertEqual(budget.bytesRead, ProjectInputs.jobLimit - spare)
            if spare == 0 {
                XCTAssertThrowsError(try read(parent, &budget)) {
                    XCTAssertEqual($0 as? Session.Failure, .jobLimit)
                }
                XCTAssertEqual(parent.input.position, 2)
                XCTAssertEqual(session.decodedBytes, 5)
            } else {
                XCTAssertNil(try read(parent, &budget))
                XCTAssertEqual(parent.input.position, 3)
                XCTAssertEqual(session.decodedBytes, 6)
            }
            XCTAssertEqual(budget.bytesRead, ProjectInputs.jobLimit)
            XCTAssertEqual(session.lines, 2)
            XCTAssertEqual(session.replacements, 1)
            XCTAssertEqual(session.warnings.count, 1)
        }
    }

    func testGrowthDeniedBeforeAWarningCanBeRetriedWithAnotherEncoding() throws {
        var budget = TeXInputBudget()
        XCTAssertTrue(budget.charge(ProjectInputs.jobLimit - 2, for: .data))
        let session = Session()
        let file = try session.open(source([255]), budget: &budget)
        XCTAssertThrowsError(try read(file, &budget)) {
            XCTAssertEqual($0 as? Session.Failure, .jobLimit)
        }
        XCTAssertEqual(budget.bytesRead, ProjectInputs.jobLimit - 1)
        XCTAssertEqual(file.input.position, 0)
        XCTAssertEqual(session.lines, 0)
        XCTAssertEqual(session.decodedBytes, 0)
        XCTAssertTrue(session.warnings.isEmpty)
        try file.select(.bytes)
        XCTAssertEqual(try read(file, &budget)?.text, "ÿ")
        XCTAssertEqual(session.replacements, 0)
        XCTAssertEqual(budget.bytesRead, ProjectInputs.jobLimit)
    }

    func testGrowthAndReopeningNeverBuyExtraSteps() throws {
        var budget = TeXInputBudget()
        XCTAssertTrue(budget.charge(262_144, for: .source("base.tex")))
        let session = Session()
        session.defaultEncoding = .utf16be
        for i in 1...2 {
            let file = try session.open(source([0x6f, 0x22]), budget: &budget)
            XCTAssertEqual(try read(file, &budget)?.text, "漢")
            XCTAssertEqual(budget.stepLimit, TeXInputBudget.baseStepLimit + 8)
            XCTAssertEqual(budget.bytesRead, 262_144 + i * 3)
            XCTAssertEqual(session.decodedBytes, i * 3)
        }
        XCTAssertEqual(budget.loadedTeXSources, ["base.tex", "main.tex"])
    }

    func testDecodingCanBeCancelledBeforeASecondLineIsCommitted() throws {
        enum Stop: Error { case now }
        let bytes = Array(("A\r\n" + String(repeating: "é", count: 3_000)).utf8)
        var budget = TeXInputBudget()
        let session = Session()
        let file = try session.open(source(bytes), budget: &budget)
        XCTAssertEqual(try read(file, &budget)?.text, "A")
        // First interrupt the byte scan, then the start of normalization.
        for stopAt in [2, 4] {
            var calls = 0
            XCTAssertThrowsError(try file.nextLine(budget: &budget, normalization: 2) {
                calls += 1
                if calls == stopAt { throw Stop.now }
            }) { XCTAssertTrue($0 is Stop) }
            XCTAssertEqual(file.input.position, 2)
            XCTAssertEqual(file.input.nextLineNumber, 2)
            XCTAssertEqual(session.lines, 1)
            XCTAssertEqual(session.decodedBytes, 2)
            XCTAssertEqual(budget.bytesRead, bytes.count)
        }
        let line = try XCTUnwrap(read(file, &budget, 2))
        XCTAssertEqual(line.number, 2)
        XCTAssertEqual(line.bytes, 3..<bytes.count)
        XCTAssertEqual(line.text.unicodeScalars.count, 6_000)
        XCTAssertEqual(session.decodedBytes, 9_003)
        XCTAssertEqual(budget.bytesRead, 9_003)
    }

    func testOnlyFutureFilesUseTheNewDefault() throws {
        let session = Session()
        var budget = TeXInputBudget()
        let a = try session.open(source([65, 10, 255]), budget: &budget)
        _ = try read(a, &budget)
        session.defaultEncoding = .mappedUTF8
        let b = try session.open(source([255], "b"), budget: &budget)
        XCTAssertThrowsError(try a.select(nil))
        XCTAssertEqual(try read(b, &budget)?.encoding, .mappedUTF8)
        XCTAssertEqual(try read(a, &budget)?.encoding, .utf8)
        XCTAssertEqual(session.replacements, 2)
        XCTAssertEqual(session.warnings, [.init(file: "main.tex", line: 2, firstByte: 2, count: 1)])
    }

    func testBoundedWarningsCountSuppressedLinesAcrossFiles() throws {
        var budget = TeXInputBudget()
        let session = Session()
        let bytes = (0..<51).flatMap { _ -> [UInt8] in [255, 255, 10] }
        for path in ["a", "b"] {
            let file = try session.open(source(bytes, path), budget: &budget)
            while try read(file, &budget) != nil {}
        }
        XCTAssertEqual(session.lines, 102)
        XCTAssertEqual(session.replacements, 204)
        XCTAssertEqual(session.warnings.count, 100)
        XCTAssertEqual(session.warnings.last, .init(file: "b", line: 49, firstByte: 144, count: 2))
        XCTAssertEqual(session.suppressedWarningLines, 2)
    }

    func testFileLimitsDoNotChargeAnUnopenedSource() throws {
        var budget = TeXInputBudget()
        let session = Session()
        let tooBig = source([UInt8](repeating: 65, count: ProjectInputs.fileLimit + 1))
        XCTAssertThrowsError(try session.open(tooBig, budget: &budget)) {
            XCTAssertEqual($0 as? XeTeXInput.Failure, .fileLimit)
        }
        XCTAssertEqual(budget.bytesRead, 0)
        XCTAssertTrue(budget.loadedTeXSources.isEmpty)
        let long = try session.open(source([UInt8](repeating: 65, count: 65_537)), budget: &budget)
        XCTAssertThrowsError(try read(long, &budget)) {
            XCTAssertEqual($0 as? XeTeXInput.Failure, .lineLimit(65_536))
        }
        XCTAssertEqual(long.input.position, 0)
        XCTAssertEqual(session.lines, 0)
        XCTAssertEqual(budget.bytesRead, 65_537)
    }

    func testRejectedOpenUsesOrdinaryReadAccounting() throws {
        var budget = TeXInputBudget()
        let session = Session()
        XCTAssertTrue(budget.charge(ProjectInputs.jobLimit, for: .data))
        XCTAssertThrowsError(try session.open(source([65]), budget: &budget)) {
            XCTAssertEqual($0 as? Session.Failure, .jobLimit)
        }
        XCTAssertEqual(budget.bytesRead, ProjectInputs.jobLimit + 1)
        XCTAssertTrue(budget.loadedTeXSources.isEmpty)
        XCTAssertEqual(session.decodedBytes, 0)
    }

    func testDecodedLimitAcrossFilesIncludesDiscardedInput() throws {
        var budget = TeXInputBudget()
        let session = Session(decodedLimit: 7)
        let outer = try session.open(source(Array("A \r\nB".utf8)), budget: &budget)
        XCTAssertEqual(try read(outer, &budget)?.text, "A")
        let inner = try session.open(source(Array("\u{ffff}".utf8), "inner.tex"), budget: &budget)
        XCTAssertEqual(try read(inner, &budget, 1)?.text, "")
        XCTAssertEqual(session.removedNoncharacters, 1)
        XCTAssertEqual(session.decodedBytes, 6)
        XCTAssertThrowsError(try read(outer, &budget)) {
            XCTAssertEqual($0 as? Session.Failure, .decodedLimit)
        }
        XCTAssertEqual(session.decodedBytes, 6)
        XCTAssertEqual(session.lines, 2)
        XCTAssertEqual(outer.input.position, 3)
        XCTAssertEqual(outer.input.nextLineNumber, 2)
        XCTAssertEqual(budget.bytesRead, 8)
    }

    func testNarrowLineLimitIsAppliedAfterNormalizationAndCanRetry() throws {
        let session = Session(lineLimit: 1)
        var budget = TeXInputBudget()
        let file = try session.open(source(Array("é".utf8)), budget: &budget)
        XCTAssertThrowsError(try read(file, &budget, 2)) {
            XCTAssertEqual($0 as? XeTeXInput.Failure, .lineLimit(0))
        }
        XCTAssertEqual(file.input.position, 0)
        XCTAssertEqual(session.decodedBytes, 0)
        XCTAssertEqual(try read(file, &budget, 1)?.text.unicodeScalars.map(\.value), [0xe9])
        XCTAssertEqual(budget.bytesRead, 2)
    }

    func testSourceLimitCoversBothViewsOfAHostFile() throws {
        let text = String(repeating: "a", count: ProjectInputs.fileLimit + 1)
        let host = TeXInputFile.decodedUTF8(text, Data([65]))
        let entry = ResolvedInput(path: "a.tex", file: host, origin: "a.tex")
        var budget = TeXInputBudget()
        let session = Session()
        XCTAssertThrowsError(try session.open(entry, budget: &budget)) {
            XCTAssertEqual($0 as? XeTeXInput.Failure, .fileLimit)
        }
        XCTAssertEqual(budget.bytesRead, 0)
        XCTAssertTrue(budget.loadedTeXSources.isEmpty)
    }

    func testCallerLimitsAreClamped() throws {
        var budget = TeXInputBudget()
        let narrow = try Session(lineLimit: .min).open(source([65]), budget: &budget)
        XCTAssertThrowsError(try read(narrow, &budget)) {
            XCTAssertEqual($0 as? XeTeXInput.Failure, .lineLimit(0))
        }
        let large = Session(lineLimit: .max, decodedLimit: .max)
        let long = try large.open(source([UInt8](repeating: 65, count: 65_537)), budget: &budget)
        XCTAssertThrowsError(try read(long, &budget)) {
            XCTAssertEqual($0 as? XeTeXInput.Failure, .lineLimit(65_536))
        }
        let zero = try Session(decodedLimit: .min).open(source([65]), budget: &budget)
        XCTAssertThrowsError(try read(zero, &budget)) {
            XCTAssertEqual($0 as? Session.Failure, .decodedLimit)
        }
        XCTAssertEqual(zero.input.position, 0)
    }

    func testDeferredLFAloneCanExceedTheDecodedLimit() throws {
        var budget = TeXInputBudget()
        let session = Session(decodedLimit: 2)
        let file = try session.open(source([65, 13, 10]), budget: &budget)
        XCTAssertEqual(try read(file, &budget)?.text, "A")
        for _ in 0..<2 {
            XCTAssertThrowsError(try read(file, &budget)) {
                XCTAssertEqual($0 as? Session.Failure, .decodedLimit)
            }
            XCTAssertEqual(file.input.position, 2)
            XCTAssertEqual(file.input.nextLineNumber, 2)
            XCTAssertEqual(session.decodedBytes, 2)
            XCTAssertEqual(session.lines, 1)
            XCTAssertEqual(budget.bytesRead, 3)
        }
    }

    func testDecompositionCanFailTheSharedBudgetAndRetryWithoutNormalization() throws {
        var budget = TeXInputBudget()
        XCTAssertTrue(budget.charge(ProjectInputs.jobLimit - 2, for: .data))
        let session = Session()
        let file = try session.open(source(Array("é".utf8)), budget: &budget)
        XCTAssertThrowsError(try read(file, &budget, 2)) {
            XCTAssertEqual($0 as? Session.Failure, .jobLimit)
        }
        XCTAssertEqual(file.input.position, 0)
        XCTAssertEqual(session.lines, 0)
        XCTAssertEqual(session.decodedBytes, 0)
        let line = try XCTUnwrap(read(file, &budget))
        XCTAssertEqual(line.text.unicodeScalars.map(\.value), [0xe9])
        XCTAssertEqual(session.decodedBytes, 2)
        XCTAssertEqual(budget.bytesRead, ProjectInputs.jobLimit)
    }

    func testInterleavedReadsOfOneSourceHaveSeparatePositions() throws {
        var budget = TeXInputBudget()
        let session = Session()
        let entry = source([65, 10, 66])
        let first = try session.open(entry, budget: &budget)
        let second = try session.open(entry, budget: &budget)
        XCTAssertEqual(try read(first, &budget)?.text, "A")
        XCTAssertEqual(second.input.position, 0)
        XCTAssertEqual(try read(second, &budget)?.text, "A")
        XCTAssertEqual(try read(second, &budget)?.text, "B")
        XCTAssertEqual(first.input.position, 2)
        XCTAssertEqual(try read(first, &budget)?.text, "B")
        XCTAssertEqual(session.lines, 4)
        XCTAssertEqual(session.decodedBytes, 6)
        XCTAssertEqual(budget.bytesRead, 6)
        XCTAssertEqual(budget.loadedTeXSources, ["main.tex"])
    }

    func testOnlyAutomaticDetectionConsumesASignatureInTextInput() throws {
        var budget = TeXInputBudget()
        let entry = ResolvedInput(path: "a", file: .text("\u{feff}A"), origin: "a")
        let session = Session()
        let auto = try session.open(entry, budget: &budget)
        session.defaultEncoding = .utf8
        let explicit = try session.open(entry, budget: &budget)
        XCTAssertEqual(try read(auto, &budget)?.text.unicodeScalars.map(\.value), [65])
        XCTAssertEqual(try read(explicit, &budget)?.text.unicodeScalars.map(\.value), [0xfeff, 65])
        XCTAssertEqual(budget.bytesRead, 8)
    }
}
