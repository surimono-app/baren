import Foundation
import XCTest
@testable import BarenCore

final class ControlNameFragmentTests: XCTestCase {
    private func token(_ symbol: TeXSymbol, _ column: Int = 1) -> TeXToken {
        TeXToken(symbol: symbol, point: SourcePoint(file: "key.tex", line: 8, column: column))
    }

    private func chars(_ text: String) -> [TeXToken] {
        text.unicodeScalars.enumerated().map { offset, c in
            token(.character(c, c == " " ? 10 : c == ":" ? 12 : 11), offset + 1)
        }
    }

    private var stop: TeXToken { token(.control("endcsname"), 99) }
    private var marker: TeXToken { token(.character("#", 6)) }

    private func prepared(_ body: [TeXToken], args: [[TeXToken]] = [], index: Bool = true) throws -> EngineJob {
        let job = EngineJob(project: .memory(["main.tex": .text("")]))
        var macro = TeXMacro(prefix: [], delimiters: args.map { _ in [] }, body: body, optionalFirst: nil)
        try macro.validateDefinition(in: job, indexLiterals: index)
        let input = args.flatMap { [token(.character("{", 1))] + $0 + [token(.character("}", 2))] }
        job.frames = [TeXFrame(input)]
        try job.macroCall(macro)
        return job
    }

    func testNameReadsAreBoundedAndLeaveInputPositionAndPollDistanceUnchanged() throws {
        for length in [4, 7, 8, 17, 64, 65, 4096] {
            let word = String(repeating: "a", count: length)
            let body = chars(word) + [stop, token(.control("after"))]
            let indexed = body.count >= 8 && (4...64).contains(length)
            for distance in [1, 3, length, length + 1, 1024] {
                let fast = try prepared(body)
                let slow = try prepared(body, index: false)
                XCTAssertEqual(fast.frames.last?.verifiedGroups?.names[0], indexed ? word : nil)
                XCTAssertNil(slow.frames.last?.verifiedGroups?.names[0])
                let before = fast.steps, ordinary = slow.steps
                for job in [fast, slow] {
                    job.cancellationCheckAt = job.steps + distance
                    let origin = job.point
                    let result = try job.scanControlName(deferBranchAt: nil)
                    XCTAssertEqual(result.symbol, .control(word))
                    XCTAssertEqual(result.spelling, .single)
                    XCTAssertEqual(result.point, origin)
                    XCTAssertEqual(job.point, stop.point)
                    XCTAssertEqual(job.frames.last?.cursor, length + 1)
                    XCTAssertEqual(try job.take("tail").symbol, .control("after"))
                }
                XCTAssertEqual(fast.steps - before, (indexed ? 1 : length) + 2)
                XCTAssertEqual(slow.steps - ordinary, length + 2)
                XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
            }
        }
    }

    func testLiteralOffsetsFollowRepeatedEmptyAndEscapedParameters() throws {
        let first = [marker, token(.character("1", 12))]
        let second = [marker, token(.character("2", 12))]
        var body = first + chars("name:") + second + [marker, marker]
        body += chars(" with space") + first + chars("Tail") + [stop]
        for str in ["", "x", "another", String(repeating: "P", count: 600)] {
            let arguments = [chars(str), chars("suffix")]
            let job = try prepared(body, args: arguments)
            let names = try XCTUnwrap(job.frames.last?.verifiedGroups?.names)
            XCTAssertEqual(names, [str.count: "name:", str.count + 12: " with space", 2 * str.count + 23: "Tail"])
            let value = try job.scanControlName(deferBranchAt: nil)
            XCTAssertEqual(value.symbol, .control(str + "name:suffix# with space" + str + "Tail"))
            let slow = try prepared(body, args: arguments, index: false)
            XCTAssertEqual(try slow.scanControlName(deferBranchAt: nil).symbol, value.symbol)
            XCTAssertEqual(job.point, slow.point)
            XCTAssertEqual(job.allocated, slow.allocated)
        }
    }

    func testOnlyLiteralASCIIIsSharedWhileAliasesAndActiveTokensStayLive() throws {
        var utf = token(.character("\u{00e9}", 12), 21)
        utf.spelling = .utf8Scalar
        let alias = token(.control("late"), 34), active = token(.active("!"), 19)
        let body = chars("prefix") + [active, utf] + chars("tail") + [alias] + chars("next")
        for expansion in ["", "new", "old"] {
            let engine = try prepared(body)
            engine.assign(active.symbol, .macro(TeXMacro(prefix: [], delimiters: [], body: chars(expansion),
                                                         optionalFirst: nil)), global: false)
            engine.assign(alias.symbol, .alias(.control("endcsname")), global: false)
            let name = try engine.scanControlName(deferBranchAt: nil)
            XCTAssertEqual(name.symbol, .control("prefix" + expansion + "\u{00e9}tail"))
            XCTAssertEqual(name.spelling, .utf8ControlName)
            XCTAssertEqual(engine.point, alias.point)
            XCTAssertEqual(try engine.raw()?.symbol, .character("n", 11))
        }
    }

    func testChangedFramesInputBoundariesAndExcessiveTablesFallBack() throws {
        let job = try prepared(chars("previous") + [stop])
        let frame = try XCTUnwrap(job.frames.last)
        frame.tokens = chars("changed") + [stop]
        XCTAssertNil(frame.verifiedGroups)
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("changed"))

        let unfinished = try prepared(chars("fragment"))
        let split = try XCTUnwrap(unfinished.frames.last)
        split.endsOptionBody = true
        XCTAssertThrowsError(try unfinished.scanControlName(deferBranchAt: nil)) {
            XCTAssertTrue(String(describing: $0).contains("loader boundary"), String(describing: $0))
        }
        let many = try prepared(Array(repeating: chars("part") + [stop], count: 65).flatMap { $0 })
        XCTAssertNil(many.frames.last?.verifiedGroups?.names[0])
        XCTAssertEqual(try many.scanControlName(deferBranchAt: nil).symbol, .control("part"))

        var flag = token(.character("z", 11))
        flag.protected = true
        let guarded = try prepared(chars("left") + [flag] + chars("right") + [stop])
        XCTAssertEqual(guarded.frames.last?.verifiedGroups?.names, [0: "left", 5: "right"])
        XCTAssertEqual(try guarded.scanControlName(deferBranchAt: nil).symbol, .control("leftzright"))
    }

    func testLimitsApplyBeforeAppendAndBeforeTheFollowingToken() throws {
        let text = chars("abcdefgh")
        for remaining in [1, 2] {
            let job = try prepared(text + [stop])
            job.steps = EngineJob.baseStepLimit - remaining
            job.cancellationCheckAt = Int.max
            let before = job.point
            XCTAssertThrowsError(try job.scanControlName(deferBranchAt: nil)) {
                XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(job.steps, EngineJob.baseStepLimit)
            XCTAssertEqual(job.frames.last?.cursor, remaining == 1 ? 0 : text.count)
            XCTAssertEqual(job.point, remaining == 1 ? before : text.last?.point)
            XCTAssertEqual(job.csNameDepth, 0)
        }
        XCTAssertEqual(EngineJob.maximumStepLimit, 8_000_000)
        let timed = try prepared(text + [stop])
        timed.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try timed.scanControlName(deferBranchAt: nil)
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(timed.frames.last?.cursor, 0)
        XCTAssertEqual(timed.csNameDepth, 0)
    }

    func testDelimitedScansStopBeforeCandidatesAndMatchTheOrdinaryScanner() throws {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let split = [marker, token(.character("1", 12))]
        let real = chars("prefix:abcabcabd")
        let hidden = chars("nested:abcabd tail")
        let wrong = token(.character(":", 11), 46)
        let cases: [([TeXToken], [TeXToken], [[TeXToken]])] = [
            (real, chars("abcabd"), []),
            (chars("name:inside") + [wrong] + chars("ending:"), chars(":"), []),
            (chars("name") + [wrong] + chars("after:"), chars(":"), []),
            ([open] + hidden + [close] + chars(":abcabd"), chars(":abcabd"), []),
            (chars("longprefixabcab") + split + chars("cabd"), chars("abcabd"), [chars("ab")]),
            (chars("left column") + split + [stop], [stop], [chars("right column")]),
            (chars("long enough") + [open, close], [open], [])
        ]
        for (prefix, delimiter, args) in cases {
            for distance in [1, 4, 16, 512] {
                let body = prefix + [token(.control("tail"))]
                let fast = try prepared(body, args: args)
                // A definition with literal indexing disabled can still have
                // a verified group. Use a truly flat reference frame here.
                let slow = EngineJob(project: .memory(["main.tex": .text("")]))
                let frame = try XCTUnwrap(fast.frames.last)
                slow.frames = [TeXFrame((0..<frame.tokenCount).map { frame.token(at: $0) })]
                let before = fast.steps, ordinary = slow.steps
                fast.cancellationCheckAt = before + distance
                slow.cancellationCheckAt = ordinary + distance
                let actual = try fast.delimitedArgument(delimiter, allowParagraph: false)
                let expected = try slow.delimitedArgument(delimiter, allowParagraph: false)
                XCTAssertEqual(actual.map(\.symbol), expected.map(\.symbol))
                XCTAssertEqual(actual.map(\.point), expected.map(\.point))
                XCTAssertEqual(fast.point, slow.point)
                XCTAssertEqual(fast.frames.last?.cursor, slow.frames.last?.cursor)
                XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
                XCTAssertLessThan(fast.steps - before, slow.steps - ordinary, "prefix length \(prefix.count)")
                XCTAssertEqual(try fast.take("tail").symbol, try slow.take("tail").symbol)
            }
        }
    }

    func testParagraphAndRunawayChecksStillApplyToCopiedRuns() throws {
        let paragraph = token(.control("par"), 53)
        let job = try prepared(chars("abcdefgh") + [paragraph, stop])
        XCTAssertThrowsError(try job.delimitedArgument([stop], allowParagraph: false)) {
            XCTAssertTrue(String(describing: $0).contains("Paragraph ended"))
        }
        XCTAssertEqual(job.point, paragraph.point)
        let long = try prepared(chars("abcdefgh") + [paragraph, stop])
        XCTAssertEqual(try long.delimitedArgument([stop], allowParagraph: true).last?.symbol, paragraph.symbol)

        let boundary = try prepared(chars("fragment"))
        boundary.frames.last?.endsOptionBody = true
        XCTAssertThrowsError(try boundary.delimitedArgument([stop], allowParagraph: false)) {
            XCTAssertTrue(String(describing: $0).contains("loader boundary"))
        }
        let repeated = chars("abcdefgh") + [stop]
        let prefix = token(.character("x", 11))
        for count in [249_991, 249_992, 249_995] {
            let limit = try prepared(repeated)
            limit.frames.append(TeXFrame(Array(repeating: prefix, count: count)))
            if count == 249_991 {
                XCTAssertEqual(try limit.delimitedArgument([stop], allowParagraph: false).count, 249_999)
            } else {
                XCTAssertThrowsError(try limit.delimitedArgument([stop], allowParagraph: false)) {
                    XCTAssertTrue(String(describing: $0).contains("Runaway delimited macro argument"))
                }
                XCTAssertEqual(limit.frames.last?.cursor, 250_001 - count)
            }
        }
    }

    func testFixedLiteralAcrossImmutableSlices() throws {
        let body = chars("northsuffix") + [stop, token(.control("tail"))]
        for cut in [1, 4, 10] {
            for useName in [true, false] {
                let fast = try prepared(body)
                let slow = try prepared(body, index: false)
                let frame = TeXFrame(TeXTokenSegments([body[..<cut], body[cut...]]))
                frame.verifiedGroups = try XCTUnwrap(fast.frames.last?.verifiedGroups)
                fast.frames = [frame]
                fast.cancellationCheckAt = fast.steps + 3
                slow.cancellationCheckAt = slow.steps + 3
                if useName {
                    let actual = try fast.scanControlName(deferBranchAt: nil)
                    XCTAssertEqual(actual.symbol, try slow.scanControlName(deferBranchAt: nil).symbol)
                } else {
                    let actual = try fast.delimitedArgument([stop], allowParagraph: false)
                    let expected = try slow.delimitedArgument([stop], allowParagraph: false)
                    XCTAssertEqual(actual.map(\.symbol), expected.map(\.symbol))
                    XCTAssertEqual(actual.map(\.point), expected.map(\.point))
                }
                XCTAssertEqual(fast.point, stop.point)
                XCTAssertEqual(frame.cursor, body.count - 1)
                XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
                XCTAssertEqual(try fast.take("tail").symbol, .control("tail"))
            }
        }
    }

    func testCancellationIsCheckedBeforeBothLiteralOperations() async throws {
        for scanName in [false, true] {
            let task = Task.detached {
                let job = EngineJob(project: .memory(["main.tex": .text("")]))
                let p = SourcePoint(file: "macro.tex", line: 1, column: 1)
                let stop = TeXToken(symbol: .control("endcsname"), point: p)
                let text = Array(repeating: TeXToken(symbol: .character("x", 11), point: p), count: 32)
                var macro = TeXMacro(prefix: [], delimiters: [], body: text + [stop], optionalFirst: nil)
                try macro.validateDefinition(in: job)
                try job.macroCall(macro)
                job.cancellationCheckAt = Int.max
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    if scanName { _ = try job.scanControlName(deferBranchAt: nil) }
                    else { _ = try job.delimitedArgument([stop], allowParagraph: false) }
                    XCTFail("Cancelled scan completed")
                } catch is CancellationError {
                    XCTAssertEqual(job.frames.last?.cursor, 0)
                    XCTAssertEqual(job.csNameDepth, 0)
                }
            }
            try await task.value
        }
    }
}
