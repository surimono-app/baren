import Foundation
import XCTest
@testable import BarenCore

final class BalancedArgumentGroupTests: XCTestCase {
    private func job() -> EngineJob { EngineJob(project: .memory(["main.tex": .text("")])) }
    private func token(_ symbol: TeXSymbol, column: Int = 1, file: String = "body.tex") -> TeXToken {
        TeXToken(symbol: symbol, point: SourcePoint(file: file, line: 9, column: column))
    }
    private func character(_ value: Unicode.Scalar, category: Int = 11, column: Int = 1) -> TeXToken {
        token(.character(value, category), column: column)
    }
    private func parameter(_ index: Int) -> [TeXToken] {
        [character("#", category: 6), character(Unicode.Scalar(48 + index)!, category: 12)]
    }
    private func braces(_ contents: [TeXToken]) -> [TeXToken] {
        [character("{", category: 1)] + contents + [character("}", category: 2)]
    }
    private func same(_ actual: [TeXToken], _ expected: [TeXToken], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (a, b) in zip(actual, expected) {
            XCTAssertEqual(a.symbol, b.symbol, file: file, line: line)
            XCTAssertEqual(a.point, b.point, file: file, line: line)
            XCTAssertEqual(a.protected, b.protected, file: file, line: line)
            XCTAssertEqual(a.frozenRelax, b.frozenRelax, file: file, line: line)
            XCTAssertEqual(a.spelling, b.spelling, file: file, line: line)
            XCTAssertEqual(a.alignmentEnd, b.alignmentEnd, file: file, line: line)
            XCTAssertEqual(a.alignmentRead, b.alignmentRead, file: file, line: line)
        }
    }
    private func prepare(body: [TeXToken], arguments: [[TeXToken]], isLong: Bool = false,
                         delimiters: [[TeXToken]]? = nil) throws -> EngineJob {
        let engine = job()
        var input: [TeXToken] = []
        let separators = delimiters ?? arguments.map { _ in [] }
        for (argument, delimiter) in zip(arguments, separators) {
            input += delimiter.isEmpty ? braces(argument) : argument + delimiter
        }
        engine.frames = [TeXFrame(input)]
        try engine.macroCall(TeXMacro(prefix: [], delimiters: separators, body: body,
                                     optionalFirst: nil, isLong: isLong))
        return engine
    }
    private func flattenedCopy(of engine: EngineJob) throws -> EngineJob {
        let flat = job(), frame = try XCTUnwrap(engine.frames.last)
        flat.frames = [TeXFrame((0..<frame.tokenCount).map { frame.token(at: $0) })]
        return flat
    }
    private func readGroup(_ engine: EngineJob, allowParagraph: Bool = true,
                           prefix: [TeXToken] = []) throws -> [TeXToken] {
        XCTAssertEqual(try engine.raw()?.symbol.category, 1)
        return try engine.groupBody(allowParagraph: allowParagraph, startingWith: prefix)
    }

    private func checkDelimiterScan(_ value: [TeXToken], _ delimiter: [TeXToken],
                                    suffix: [TeXToken] = [], consumed: Int = 0,
                                    replay: Bool = false, forwarded: Bool = false) throws {
        let tail = suffix + delimiter + [character("!")]
        let indexed = try prepare(body: parameter(1) + (forwarded ? [] : tail), arguments: [value])
        if forwarded {
            let macro = TeXMacro(prefix: [], delimiters: [[character("~")]],
                                 body: parameter(1) + tail, optionalFirst: nil)
            indexed.frames.insert(TeXFrame([character("~")]), at: 0)
            try indexed.macroCall(macro)
        }
        let flat = try flattenedCopy(of: indexed)
        for engine in [indexed, flat] {
            engine.restrictedScanDepth = 1
            for _ in 0..<consumed {
                let token = try engine.take("first token")
                if replay { try engine.push([token]) }
            }
        }
        same(try indexed.delimitedArgument(delimiter, allowParagraph: false),
             try flat.delimitedArgument(delimiter, allowParagraph: false))
        XCTAssertEqual(indexed.point, flat.point)
        while let expected = try flat.raw() {
            let actual = try XCTUnwrap(indexed.raw())
            same([actual], [expected])
        }
        XCTAssertNil(try indexed.raw())
    }

    func testFixedListDelimitersMatchSequentialReadsAcrossFrameBoundaries() throws {
        let comma = character(",", category: 12)
        let a = token(.control("A")), b = token(.control("B")), end = token(.control("stop"))
        let list = Array(repeating: [a, comma, b, comma], count: 15).flatMap { $0 }
        for delimiter in [[end], [comma, end], [comma, end, comma], [comma, b, comma, end],
                          [a, comma, b], [character(",", category: 11), end]] {
            for extra in 0..<delimiter.count {
                let value = list + delimiter.prefix(extra)
                for consumed in [0, 1, 11, 52] {
                    let fast = try indexed(value)
                    XCTAssertNotNil(fast.frames.last?.fixedList)
                    let slow = try flattenedCopy(of: fast)
                    for engine in [fast, slow] {
                        engine.frames.insert(TeXFrame(Array(delimiter.dropFirst(extra)) + [character("!")]), at: 0)
                        for _ in 0..<consumed { _ = try engine.take("prefix") }
                    }
                    same(try fast.delimitedArgument(delimiter, allowParagraph: false),
                         try slow.delimitedArgument(delimiter, allowParagraph: false))
                    XCTAssertEqual(fast.point, slow.point)
                    while let token = try slow.raw() { same([try XCTUnwrap(fast.raw())], [token]) }
                    XCTAssertNil(try fast.raw())
                }
            }
        }
    }

    func testFixedListPreservesAlignmentMarksAndChecksLiveMeanings() throws {
        var letter = character("a")
        letter.alignmentRead = 5
        let comma = character(",", category: 12), end = token(.control("stop"))
        let body = Array(repeating: [letter, comma], count: 8).flatMap { $0 }
        let engine = try indexed(body + [end])
        let before = engine.steps
        same(try engine.delimitedArgument([end], allowParagraph: false), body)
        XCTAssertEqual(engine.steps - before, 2)
        let changed = token(.active("!"), column: 89)
        for pickup in [false, true] {
            let live = try indexed(body + [changed, end])
            XCTAssertNotNil(live.frames.last?.fixedList)
            live.restrictedScanDepth = 1
            if pickup {
                beginPickup(live)
                live.assign(changed.symbol, .alias(.control("baren@nfssbodyselected")), global: false)
            } else {
                live.assign(changed.symbol, .macro(TeXMacro(prefix: [], delimiters: [], body: [],
                            optionalFirst: nil, isOuter: true)), global: false)
            }
            XCTAssertThrowsError(try live.delimitedArgument([end], allowParagraph: false))
            XCTAssertEqual(live.point, changed.point)
        }
    }

    func testFixedListPickupReadsOnlyTheIndexedPrefix() throws {
        let comma = character(",", category: 12), end = token(.control("stop"))
        let plain = Array(repeating: [character("a"), comma], count: 20).flatMap { $0 }
        let distinct = (0..<141).map { token(.control("item\($0)"), column: $0 + 1) }
        for list in [plain, plain + distinct] {
            let engine = try indexed(list + [end])
            let slow = try flattenedCopy(of: engine)
            beginPickup(engine)
            beginPickup(slow)
            let index = try XCTUnwrap(engine.frames.last?.fixedList)
            let before = engine.steps
            same(try engine.delimitedArgument([end], allowParagraph: false),
                 try slow.delimitedArgument([end], allowParagraph: false))
            XCTAssertEqual(engine.point, slow.point)
            XCTAssertNotNil(engine.nfssBodyAcquisition)
            if list.count == plain.count {
                XCTAssertEqual(engine.steps - before, 2)
            } else {
                XCTAssertEqual(index.positions.limit, plain.count + 126)
                XCTAssertEqual(engine.steps - before, list.count - index.positions.limit + 2)
            }
        }
    }

    func testThreeTokenDelimiterCanStraddleAForwardedArgumentAndItsCaller() throws {
        let a = character("a"), b = character("b"), c = character("c")
        let filler = Array(repeating: character("x"), count: 16)
        for cut in [1, 2] {
            let body = filler + [a, b, c].prefix(cut)
            let tail = Array([a, b, c].dropFirst(cut))
            for forwarded in [false, true] {
                try checkDelimiterScan(body, [a, b, c], suffix: tail, forwarded: forwarded)
                try checkDelimiterScan(body, [a, b, c], suffix: tail, consumed: 1,
                                       replay: true, forwarded: forwarded)
            }
        }
    }

    func testFixedListIndexExcludesGroupingAndFollowsBodyReplacement() throws {
        let body = Array(repeating: [character("a"), character(",", category: 12)], count: 6).flatMap { $0 }
        var macro = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
        let engine = job()
        try macro.validateDefinition(in: engine)
        XCTAssertNotNil(macro.fixedList)
        macro.body = TeXMacroBody(braces(body))
        XCTAssertNil(macro.fixedList)
        try macro.validateDefinition(in: engine)
        XCTAssertNil(macro.fixedList)
        let frame = try XCTUnwrap(try indexed(body).frames.last)
        XCTAssertNotNil(frame.fixedList)
        frame.tokens = [token(.control("par"))]
        XCTAssertNil(frame.fixedList)
        for bad in [body + braces([]), body + parameter(1), body + [token(.control("par"))],
                    Array(repeating: body, count: 22).flatMap { $0 }] {
            XCTAssertNil(FixedListDelimiters(bad))
        }
    }

    func testForwardedDelimiterWithOverlapAtAnOccurrenceOrFrameBoundary() throws {
        let a = character("a"), b = character("b"), x = character("x")
        let text = [x] + braces([a, b]) + [x, x, a, x, a, x, a]
        for delimiter in [[a], [a, b], [a, a], [a, b, a, b], [character("a", category: 12), b]] {
            for forwarded in [false, true] {
                for replay in [false, true] {
                    try checkDelimiterScan(text, delimiter, suffix: [b, x], consumed: 1,
                                           replay: replay, forwarded: forwarded)
                }
            }
        }
        // A lone braced argument is stripped, a sequence of groups is not.
        try checkDelimiterScan(braces(text), [a, b])
        try checkDelimiterScan(braces(text) + braces([a, b]), [a, b])
        try checkDelimiterScan([x] + braces(text), [a, b], consumed: 1)
        try checkDelimiterScan(Array(repeating: a, count: 19), [a, b], suffix: [b])
    }

    func testDelimiterCrossesAdjacentOccurrencesOfTheSameArgument() throws {
        let a = character("a"), b = character("b"), x = character("x")
        let value = [b, x, x, x, x, x, a]
        let job = try prepare(body: parameter(1) + parameter(1), arguments: [value])
        let flat = try flattenedCopy(of: job)
        for engine in [job, flat] {
            same(try engine.delimitedArgument([a, b], allowParagraph: false), Array(value.dropLast()))
            XCTAssertEqual(try engine.raw()?.symbol, x.symbol)
        }
    }

    func testScannedRunsKeepLiteralAndOuterDelimiterPositions() throws {
        let a = character("a"), b = character("b"), x = character("x")
        let run = [x, x, a, b, x, x, a, b]
        let named = try prepare(body: parameter(1), arguments: [run])
        XCTAssertEqual(named.frames.last?.literalName, "xxabxxab")
        for value in [run, [x, x] + braces([a, b]) + run] {
            let job = try prepare(body: parameter(1), arguments: [value])
            let proof = try XCTUnwrap(job.frames.last?.argumentDelimiters)
            XCTAssertEqual(proof.prefix(before: [a, b], in: value), value.count - 6)
            same(try job.delimitedArgument([a, b], allowParagraph: false), Array(value.dropLast(6)))
        }
    }

    func testDelimiterTableSurvivesBracedAndBackedUpHandoffs() throws {
        let a = character("a"), b = character("b"), x = character("x"), stop = character("!")
        let value = [x, x, x] + braces([a, b]) + [x, x, x, a, b]
        for withGroup in [true, false] {
            let input = withGroup ? braces(parameter(1)) : parameter(1) + [stop]
            let job = try prepare(body: input, arguments: [value])
            if !withGroup {
                let token = try job.take("optional argument probe")
                try job.push([token])
            }
            let inner = TeXMacro(prefix: [], delimiters: [withGroup ? [] : [stop]],
                                 body: parameter(1) + [stop], optionalFirst: nil)
            try job.macroCall(inner)
            let proof = try XCTUnwrap(job.frames.last?.argumentDelimiters)
            XCTAssertEqual(proof.prefix(before: [a, b], in: value), value.count - 2)
            let before = job.steps
            same(try job.delimitedArgument([a, b], allowParagraph: false), Array(value.dropLast(2)))
            XCTAssertEqual(job.steps - before, 3)
            XCTAssertEqual(try job.raw()?.symbol, stop.symbol)
        }
    }

    func testUndelimitedArgumentReusesOnlyTheBodyInsideItsFirstPairOfBraces() throws {
        let item = token(.control("item"), column: 43, file: "nested.tex")
        for allowed in [false, true] {
            let body = [item] + braces([item, item]) + [allowed ? token(.control("par")) : item]
            let value = braces(body) + [character("Z", column: 33)]
            for separator in [[], [character("!")]] {
                let engine = try prepare(body: parameter(1), arguments: [value], isLong: allowed,
                                         delimiters: [separator])
                let flat = try flattenedCopy(of: engine)
                let before = engine.steps, prior = flat.steps
                for job in [engine, flat] { job.cancellationCheckAt = job.steps + 3 }
                let result = try engine.argument(allowParagraph: allowed)
                same(result, try flat.argument(allowParagraph: allowed))
                same(result, body)
                XCTAssertEqual(engine.point, flat.point)
                XCTAssertEqual(engine.frames.last?.cursor, flat.frames.last?.cursor)
                // Both read the opening. The complete verified slice
                // includes the close, saving a further token dispatch.
                XCTAssertEqual(engine.steps - before, 2)
                XCTAssertEqual(flat.steps - prior - (engine.steps - before), body.count)
                XCTAssertEqual(engine.cancellationCheckAt - engine.steps, flat.cancellationCheckAt - flat.steps)
                same(try engine.argument(), try flat.argument())
                XCTAssertEqual(engine.point, value.last?.point)
            }
        }
    }

    func testNestedGroupLengthsBelongToTheirArgumentOccurrence() throws {
        let stop = token(.control("stop"))
        let item = token(.control("item"), column: 42, file: "original.tex")
        let hidden = [item, stop] + braces([item, item, item]) + [item]
        let value = braces(hidden) + [character("Z")]
        for separator in [[], [character("!")]] {
            let body = parameter(1) + [stop] + parameter(1) + [stop]
            let engine = try prepare(body: body, arguments: [value], delimiters: [separator])
            let frame = try XCTUnwrap(engine.frames.last)
            let flat = try flattenedCopy(of: engine)
            for index in [0, 1] {
                let start = index * (value.count + 1)
                frame.cursor = start + 1
                XCTAssertEqual(frame.verifiedGroupLength(allowParagraph: false), hidden.count)
                frame.cursor = start + 2
                XCTAssertNil(frame.verifiedGroupLength(allowParagraph: true))
                frame.cursor = start
                let before = engine.steps, prior = flat.steps
                let result = try engine.delimitedArgument([stop], allowParagraph: false)
                same(result, try flat.delimitedArgument([stop], allowParagraph: false))
                same(result, value)
                XCTAssertEqual(engine.point, flat.point)
                XCTAssertEqual(frame.cursor, flat.frames.last?.cursor)
                XCTAssertEqual(flat.steps - prior - (engine.steps - before), hidden.count - 1)
            }
            frame.tokens = value
            frame.cursor = 1
            XCTAssertNil(frame.verifiedGroupLength(allowParagraph: true))
        }
    }

    func testNestedGroupCopyPreservesBraceStrippingAndPollingAcrossChunks() throws {
        let stop = token(.control("stop")), x = token(.active("!"), column: 23)
        let interval = EngineJob.cancellationInterval
        for size in [3, 4, interval - 1, interval, interval + 1, 2 * interval + 3] {
            let value = Array(repeating: x, count: size)
            let engine = try prepare(body: parameter(1) + [stop], arguments: [braces(value)])
            let frame = try XCTUnwrap(engine.frames.last)
            let flat = try flattenedCopy(of: engine)
            let before = engine.steps
            engine.cancellationCheckAt = before + 3
            flat.cancellationCheckAt = flat.steps + 3
            same(try engine.delimitedArgument([stop], allowParagraph: false), value)
            same(try flat.delimitedArgument([stop], allowParagraph: false), value)
            XCTAssertEqual(frame.cursor, value.count + 3)
            XCTAssertEqual(engine.point, stop.point)
            let copies = size < 4 ? size : (size + interval - 1) / interval
            XCTAssertEqual(engine.steps - before, copies + 3)
            XCTAssertEqual(engine.cancellationCheckAt - engine.steps, flat.cancellationCheckAt - flat.steps)
        }
    }

    func testNestedGroupsRemainBoundedAfterTheDelimiterTableIsFull() throws {
        let contents = Array(repeating: token(.control("fixed")), count: 6)
        let group = braces(contents)
        let lead = (0..<50).map { token(.control("key\($0)")) }
        let value = lead + Array(repeating: group, count: 130).flatMap { $0 }
        let engine = try prepare(body: parameter(1), arguments: [value])
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertEqual(frame.argumentDelimiters?.limit, 48)
        XCTAssertEqual(frame.argumentDelimiters?.nested.count, 128)
        for i in [0, 127, 128, 129] {
            frame.cursor = lead.count + i * group.count + 1
            XCTAssertEqual(frame.verifiedGroupLength(allowParagraph: true), i < 128 ? contents.count : nil)
        }
    }

    func testNestedGroupSpanningFramesRechecksParagraphAndNewOuterMeaning() throws {
        let stop = token(.control("stop"))
        let word = token(.control("word"))
        for name in ["par", "late"] {
            let special = token(.control(name), column: 74)
            let value = [word, word, special, word, word]
            let engine = job(), input = braces(braces(value))
            engine.frames = [TeXFrame(Array(input.dropFirst(4))), TeXFrame(Array(input.prefix(4)))]
            let macro = TeXMacro(prefix: [], delimiters: [[]], body: parameter(1) + [stop],
                                 optionalFirst: nil, isLong: true)
            try engine.macroCall(macro)
            let frame = try XCTUnwrap(engine.frames.last)
            frame.cursor = 1
            XCTAssertEqual(frame.verifiedGroupLength(allowParagraph: true), value.count)
            XCTAssertNil(frame.verifiedGroupLength(allowParagraph: false))
            frame.cursor = 0
            if name == "late" {
                let outer = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
                engine.assign(.control(name), .macro(outer), global: false)
            }
            let consumer = TeXMacro(prefix: [], delimiters: [[stop]], body: [], optionalFirst: nil, isLong: name == "late")
            XCTAssertThrowsError(try engine.macroCall(consumer))
            XCTAssertEqual(engine.point, special.point)
        }
    }

    func testNestedDelimitersAndCategoryCodesMatchAnUnindexedScan() throws {
        var seed: UInt64 = 0xD311
        func draw(_ limit: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return Int((seed >> 24) % UInt64(limit))
        }
        let alphabet = [character("a"), character("a", category: 12), character("水"),
                        character("b"), token(.control("split")), character("β", category: 13)]
        for _ in 0..<120 {
            let delimiter = (0...draw(3)).map { _ in alphabet[draw(alphabet.count)] }
            var value = [character("X")]
            for i in 0..<(7 + draw(48)) {
                var t = alphabet[draw(alphabet.count)]
                t.point = SourcePoint(file: "replacement.tex", line: 6, column: i + 1)
                t.protected = draw(5) == 0
                value += draw(5) == 0 ? braces([t] + braces(delimiter)) : [t]
            }
            try checkDelimiterScan(value, delimiter, consumed: draw(2),
                                   replay: draw(2) == 1, forwarded: draw(2) == 1)
        }
    }

    func testBoundedFirstOccurrenceTableEndsBeforeTheFirstUnknownOuterToken() throws {
        let unique = (0..<48).map { token(.control("key\($0)")) }
        let split = token(.control("stop"))
        let group = braces([split] + braces([split]))
        let value = unique + group + [character("a"), split, character("b")]
        try checkDelimiterScan(value, [character("a"), split], forwarded: true)
        try checkDelimiterScan(value, [split])
        let indexed = try prepare(body: parameter(1), arguments: [value])
        XCTAssertEqual(indexed.frames.last?.argumentDelimiters?.limit, 48 + group.count)
    }

    func testRepeatedFieldsStartAtTheirOwnOuterOffsetsIncludingAfterRewind() throws {
        let split = character(",", category: 12), x = character("水")
        let left = [x, x, x] + braces([split, x, x]) + [x, x]
        let right = [x, x, x, x, x, x, x, x]
        let value = left + [split] + right + [split] + left + [split]
        let indexed = try prepare(body: parameter(1) + [character("!")], arguments: [value])
        let frame = try XCTUnwrap(indexed.frames.last)
        for _ in 0...1 {
            frame.cursor = 0
            for field in [left, right, left] {
                let before = indexed.steps
                indexed.cancellationCheckAt = before + 3
                same(try indexed.delimitedArgument([split], allowParagraph: false), field)
                XCTAssertEqual(indexed.steps - before, 2)
                XCTAssertEqual(indexed.cancellationCheckAt - indexed.steps, EngineJob.cancellationInterval + 2 - field.count)
            }
            XCTAssertEqual(frame.cursor, value.count)
        }
    }

    func testOffsetProofSurvivesAPartialHandoffWithoutUsingEarlierSeparators() throws {
        let a = character("a"), b = character("b"), x = character("水"), stop = character("!")
        let field = [x, x, x, x, x, x] + braces([a, b]) + [x, a, b]
        let prefix = [x, a, b, stop]
        for replay in [false, true] {
            let value = prefix + field + [stop] + Array(repeating: x, count: 9)
            let engine = try prepare(body: parameter(1), arguments: [value])
            for _ in prefix { _ = try engine.take("previous field") }
            if replay {
                let initial = try engine.take("lookahead")
                try engine.push([initial])
            }
            let next = TeXMacro(prefix: [], delimiters: [[stop]], body: parameter(1) + [stop], optionalFirst: nil)
            try engine.macroCall(next)
            let proof = try XCTUnwrap(engine.frames.last?.argumentDelimiters)
            XCTAssertEqual(proof.limit, field.count)
            XCTAssertEqual(proof.prefix(before: [a, b], in: field), field.count - 2)
            let before = engine.steps
            same(try engine.delimitedArgument([a, b], allowParagraph: false), Array(field.dropLast(2)))
            XCTAssertEqual(engine.steps - before, 3)
            XCTAssertEqual(try engine.raw()?.symbol, stop.symbol)
            XCTAssertEqual(try engine.raw()?.symbol, x.symbol)
        }
    }

    func testInteriorGroupCursorCannotUseTheOuterFieldIndex() throws {
        let x = character("水"), stop = character("!")
        let body = Array(repeating: x, count: 12) + [stop, x, x]
        let value = [x, x, stop] + braces(body) + [x, x, stop]
        for skipped in [4, 5, 9, 15] {
            let engine = try prepare(body: parameter(1), arguments: [value])
            for _ in 0..<skipped { _ = try engine.take("into nested group") }
            same(try engine.delimitedArgument([stop], allowParagraph: false), Array(value[skipped..<16]))
            XCTAssertEqual(engine.frames.last?.cursor, 17)
        }
    }

    func testLookaheadRetainsAnAbsentSeparatorBeyondTheRepeatWindow() throws {
        let x = character("水"), stop = character("!")
        let value = Array(repeating: x, count: 3_000)
        let engine = try prepare(body: parameter(1) + [stop], arguments: [value])
        let initial = try engine.take("lookahead")
        try engine.push([initial])
        let macro = TeXMacro(prefix: [], delimiters: [[stop]], body: parameter(1) + [stop], optionalFirst: nil)
        let before = engine.steps
        try engine.macroCall(macro)
        XCTAssertEqual(engine.steps - before, 6) // replay, pop, three bounded copies and delimiter
        let proof = try XCTUnwrap(engine.frames.last?.argumentDelimiters)
        XCTAssertEqual(proof.limit, value.count)
        let again = engine.steps
        same(try engine.delimitedArgument([stop], allowParagraph: false), value)
        XCTAssertEqual(engine.steps - again, 4)
    }

    func testGroupHandoffRebasesRepeatedOffsetsTwice() throws {
        let x = character("水"), split = character(","), stop = character("!")
        let a = Array(repeating: x, count: 9)
        let earlier = [split, x, stop]
        let later = [x, split, x]
        let field = a + [split] + a
        let value = earlier + later + field + [stop]
        let engine = try prepare(body: parameter(1), arguments: [value])
        for _ in earlier { _ = try engine.take("first field") }
        let pass = TeXMacro(prefix: [], delimiters: [[stop]], body: braces(parameter(1)), optionalFirst: nil)
        try engine.macroCall(pass)
        let wrap = TeXMacro(prefix: [], delimiters: [[]], body: parameter(1) + [stop], optionalFirst: nil)
        try engine.macroCall(wrap)
        for _ in later { _ = try engine.take("second field") }
        try engine.macroCall(pass)
        try engine.macroCall(wrap)
        let proof = try XCTUnwrap(engine.frames.last?.argumentDelimiters)
        XCTAssertEqual(proof.limit, field.count)
        XCTAssertEqual(proof.prefix(before: [split], in: field), a.count)
        same(try engine.delimitedArgument([split], allowParagraph: false), a)
        same(try engine.delimitedArgument([stop], allowParagraph: false), a)
    }

    func testResumedScansRespectTheSymbolLimitAndLongerOverlappingSeparators() throws {
        let a = character("a"), b = character("b"), x = character("水")
        let unique = (0..<48).map { token(.control("item\($0)")) }
        let split = [token(.control("unknown"))]
        try checkDelimiterScan(unique + split + [x, x], split, consumed: 9)
        let prefix = [a, a, b, x]
        let run = Array(repeating: x, count: 8)
        for delimiter in [[a, a], [a, a, b], [a, b, a, b]] {
            let field = run + braces(delimiter) + [x, a] + delimiter
            try checkDelimiterScan(prefix + field, delimiter, consumed: prefix.count)
            try checkDelimiterScan(prefix + run + [a], delimiter, suffix: Array(delimiter.dropFirst()),
                                   consumed: prefix.count, forwarded: true)
        }
    }

    func testRepeatedDelimiterWindowCannotEndInTheMiddleOfAGroup() throws {
        let x = character("水"), a = character("a"), b = character("b")
        let lead = [x, a, b]
        for column in [2_044, 2_047, 2_048, 2_049] {
            let run = Array(repeating: x, count: column - lead.count)
            let inner = Array(repeating: x, count: 10) + [a, b] + braces([a, b])
            let value = lead + run + braces(inner) + [x, a, b, x]
            try checkDelimiterScan(value, [a, b], consumed: lead.count)
            try checkDelimiterScan(value, [a], consumed: lead.count, forwarded: true)
        }
    }

    func testResumedTwoTokenSeparatorLeavesACandidateAtTheEndOfTheWindow() throws {
        let x = character("水"), a = character("a"), b = character("b")
        let prefix = [a, b, x]
        let run = Array(repeating: x, count: 2_047 - prefix.count)
        for tail in [[a, b, x], [a, a, b], [a, x, a, b], [a]] {
            let value = prefix + run + tail
            try checkDelimiterScan(value, [a, b], suffix: [b], consumed: prefix.count)
        }
    }

    func testFailedPartialDelimiterNeverCertifiesAnAbsentToken() throws {
        let a = character("a"), b = character("b"), x = character("x")
        let value = [x, x, x, x, x, a, x, x, x, x]
        let engine = try prepare(body: parameter(1) + [a], arguments: [value], delimiters: [[a, b]])
        XCTAssertNil(engine.frames.last?.argumentDelimiters)
        same(try engine.delimitedArgument([a], allowParagraph: false), Array(value.prefix(5)))
    }

    func testBulkDelimiterPreservesLimitsAndRechecksLiveMeanings() throws {
        let stop = token(.control("stop"))
        let value = Array(repeating: character("水"), count: 2_111)
        let body = parameter(1) + [stop]
        let engine = try prepare(body: body, arguments: [value])
        let before = engine.steps
        engine.cancellationCheckAt = before + 18
        same(try engine.delimitedArgument([stop], allowParagraph: false), value)
        XCTAssertEqual(engine.steps - before, 4)
        XCTAssertEqual(engine.cancellationCheckAt - engine.steps, 3 * EngineJob.cancellationInterval + 18 - value.count - 1)
        let limited = try prepare(body: body, arguments: [value])
        limited.steps = EngineJob.baseStepLimit - 2
        XCTAssertThrowsError(try limited.delimitedArgument([stop], allowParagraph: false))
        XCTAssertEqual(limited.frames.last?.cursor, EngineJob.cancellationInterval)
        for name in ["par", "Later"] {
            let special = token(.control(name), column: 29)
            let test = try prepare(body: body, arguments: [Array(value.prefix(10)) + [special]], isLong: true)
            test.restrictedScanDepth = 1
            if name == "Later" {
                let macro = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
                test.assign(.control(name), .macro(macro), global: false)
            }
            XCTAssertThrowsError(try test.delimitedArgument([stop], allowParagraph: name == "Later"))
            XCTAssertEqual(test.point, special.point)
        }
    }

    func testRepeatedArgumentsLiteralHashAndNestedGroupsRetainEveryTokenAttribute() throws {
        var unusual = token(.active("!"), column: 13, file: "argument.tex")
        unusual.protected = true; unusual.frozenRelax = true; unusual.spelling = .utf8Scalar
        unusual.alignmentRead = 71
        let first = [character("A"), unusual] + braces([character("B")])
        let second = [character("X", column: 7), character("Y", column: 8)]
        let body = braces([character("P")] + parameter(1) + braces(parameter(2))
                          + parameter(1) + [character("#", category: 6), character("#", category: 6)])
        let shared = try prepare(body: body, arguments: [first, second])
        let flat = try flattenedCopy(of: shared)
        XCTAssertEqual(shared.expansion.allocated, try XCTUnwrap(shared.frames.last).tokenCount)
        let before = shared.steps
        same(try readGroup(shared), try readGroup(flat))
        XCTAssertLessThan(shared.steps - before, flat.steps)
        XCTAssertEqual(shared.point, flat.point)
        XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
    }

    func testForwardingAndSingleSpliceUseTheSameVerifiedArguments() throws {
        for body in [parameter(1), [character("P")] + parameter(1) + [character("Q")]] {
            // Plain letters also have a bulk reader. Use controls to isolate
            // the saving from the balanced substitution itself.
            let contents = Array(repeating: token(.control("relax")), count: 32)
            let shared = try prepare(body: body, arguments: [contents])
            let flat = try flattenedCopy(of: shared)
            let closing = TeXFrame([character("}", category: 2)])
            shared.frames.insert(closing, at: 0)
            flat.frames.insert(TeXFrame([character("}", category: 2)]), at: 0)
            let before = shared.steps
            same(try shared.groupBody(), try flat.groupBody())
            XCTAssertLessThan(shared.steps - before, flat.steps)
            XCTAssertEqual(shared.expansion.allocated, 0)
        }
    }

    func testDelimiterArgumentsRetainGroupsAndOrdinaryTail() throws {
        let delimiter = character("!", category: 12)
        let a = [character("A")] + braces([delimiter, character("B")])
        let body = braces(parameter(1) + parameter(1)) + [character("Z", column: 99)]
        let shared = try prepare(body: body, arguments: [a], delimiters: [[delimiter]])
        let flat = try flattenedCopy(of: shared)
        same(try readGroup(shared), try readGroup(flat))
        same([try XCTUnwrap(shared.raw())], [try XCTUnwrap(flat.raw())])
        XCTAssertEqual(shared.point.column, 99)
    }

    func testLongArgumentParagraphIsRecheckedInANonLongConsumer() throws {
        let paragraph = token(.control("par"), column: 44)
        let body = braces(parameter(1) + parameter(1))
        for allowParagraph in [false, true] {
            let shared = try prepare(body: body, arguments: [[character("A"), paragraph, character("B")]], isLong: true)
            let flat = try flattenedCopy(of: shared)
            if allowParagraph {
                same(try readGroup(shared), try readGroup(flat))
            } else {
                for engine in [shared, flat] {
                    XCTAssertThrowsError(try readGroup(engine, allowParagraph: false)) {
                        XCTAssertTrue(String(describing: $0).contains("Paragraph ended before a non-long macro argument was complete"))
                    }
                    XCTAssertEqual(engine.point, paragraph.point)
                }
                XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
            }
        }
    }

    func testPartialParagraphDelimiterDoesNotClaimParagraphAbsence() throws {
        let paragraph = token(.control("par"), column: 44)
        let delimiter = [paragraph, character("!")]
        let argument = [character("A"), paragraph, character("B")]
        let shared = try prepare(body: braces(parameter(1) + parameter(1)), arguments: [argument], delimiters: [delimiter])
        let flat = try flattenedCopy(of: shared)
        for engine in [shared, flat] {
            XCTAssertThrowsError(try readGroup(engine, allowParagraph: false)) {
                XCTAssertTrue(String(describing: $0).contains("Paragraph ended before a non-long macro argument was complete"))
            }
            XCTAssertEqual(engine.point, paragraph.point)
        }
    }

    func testLaterOuterDefinitionAndSavedAliasAreCheckedAgain() throws {
        for global in [false, true] {
            for throughAlias in [false, true] {
                let value = token(.control(throughAlias ? "Saved" : "Later"), column: 27)
                let shared = try prepare(body: braces(parameter(1) + parameter(1)), arguments: [[character("A"), value]])
                let flat = try flattenedCopy(of: shared)
                for engine in [shared, flat] {
                    engine.beginGroup(.simple, semi: false)
                    engine.state.globalDefinitions = global ? 1 : 0
                    let outer = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
                    engine.assign(.control("Later"), .macro(outer), global: global)
                    if throughAlias {
                        engine.assign(.control("Saved"), engine.getMeaning(engine.controlToken("Later"))!, global: global)
                        engine.assign(.control("Later"), .alias(.control("relax")), global: global)
                    }
                    XCTAssertThrowsError(try readGroup(engine)) {
                        XCTAssertTrue(String(describing: $0).contains("Forbidden outer control sequence while scanning"))
                    }
                    XCTAssertEqual(engine.point, value.point)
                }
                XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
            }
        }
    }

    func testAlignmentBraceReadsStayOnTheOrdinaryPath() throws {
        let shared = try prepare(body: braces(parameter(1) + parameter(1)),
                                 arguments: [[character("A")] + braces([character("B")])])
        let flat = try flattenedCopy(of: shared)
        for engine in [shared, flat] {
            let entry = PrimitiveAlignmentEntry(after: [])
            entry.identifier = 42; entry.begin(group: 0, scan: 0, stream: 0)
            engine.primitiveAlignmentEntry = entry
        }
        same(try readGroup(shared), try readGroup(flat))
        XCTAssertEqual(shared.primitiveAlignmentEntry?.braces, flat.primitiveAlignmentEntry?.braces)
        XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
    }

    func testInternalReplacementHasNoUnverifiedBalanceProof() throws {
        let engine = job(), arg = [character("}", category: 2), character("Z")]
        try engine.installMacroReplacement(braces(parameter(1)), arguments: [arg])
        XCTAssertTrue(try XCTUnwrap(engine.frames.last).balancedArguments.isEmpty)
        XCTAssertTrue(try readGroup(engine).isEmpty)
        XCTAssertEqual(try engine.raw()?.symbol.literal, "Z")
    }

    func testOptionalFallbackAndBraceDelimiterHaveNoBalanceProof() throws {
        let optional = job()
        optional.frames = [TeXFrame([character("Z")])]
        let fallback = [character("}", category: 2), character("A")]
        try optional.macroCall(TeXMacro(prefix: [], delimiters: [[]], body: braces(parameter(1)), optionalFirst: fallback))
        XCTAssertTrue(try XCTUnwrap(optional.frames.last).balancedArguments.isEmpty)
        XCTAssertTrue(try readGroup(optional).isEmpty)

        let opening = character("{", category: 1)
        let delimited = try prepare(body: braces(parameter(1)), arguments: [[character("A"), character("B")]],
                                    delimiters: [[opening]])
        XCTAssertTrue(try XCTUnwrap(delimited.frames.last).balancedArguments.isEmpty)
        XCTAssertEqual(try readGroup(delimited).count, 2)
    }

    func testFrameMutationInvalidatesArgumentProofAndBorrowedStorage() throws {
        let engine = try prepare(body: braces(parameter(1)), arguments: [[character("A"), character("B")]])
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertFalse(frame.balancedArguments.isEmpty)
        frame.tokens = braces([character("Z")]); frame.cursor = 0
        XCTAssertTrue(frame.balancedArguments.isEmpty)
        XCTAssertNil(frame.borrowedTokens)
        XCTAssertEqual(try readGroup(engine).map { $0.symbol.literal ?? "" }.joined(), "Z")
    }

    func testGroupLengthBoundaryFallsBackToTheExactFailingToken() throws {
        let contents = (0..<10).map { character("A", column: $0 + 10) }
        let shared = try prepare(body: braces(parameter(1)), arguments: [contents])
        let flat = try flattenedCopy(of: shared)
        let prefix = Array(repeating: character("P"), count: 249_995)
        for engine in [shared, flat] {
            XCTAssertThrowsError(try readGroup(engine, prefix: prefix)) {
                XCTAssertTrue(String(describing: $0).contains("TeX group is too large"))
            }
        }
        XCTAssertEqual(shared.point, flat.point)
        XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
    }

    func testFragmentedParameterConstructionKeepsTheFiveMillionTokenCharge() throws {
        let engine = job()
        let contents = Array(repeating: character("A"), count: 100)
        engine.frames = [TeXFrame(braces(contents))]
        engine.expansion = .init(allocated: 4_999_999)
        // More than 64 slices retain a real materialized replacement. Its
        // charge is still enforced; bounded shared slices have separate tests.
        let body = (0..<65).flatMap { _ in parameter(1) }
        XCTAssertThrowsError(try engine.macroCall(TeXMacro(prefix: [], delimiters: [[]],
            body: braces(body), optionalFirst: nil))) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(engine.expansion.allocated, 5_006_501)
    }

    func testCopyWorkStillHonorsTheExecutionLimit() throws {
        let engine = try prepare(body: braces(parameter(1)), arguments: [Array(repeating: character("A"), count: 3072)])
        _ = try engine.raw()
        engine.steps = EngineJob.baseStepLimit - 2
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try engine.groupBody()) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(engine.steps, EngineJob.baseStepLimit)
        XCTAssertEqual(engine.frames.last?.cursor, 1025)
    }

    func testArgumentFrameReturnActionsAreNotConsumedByTheCopy() throws {
        // Use a separately scanned argument to retain a real proof while the
        // incomplete enclosing group still owns its option-return boundary.
        let second = try prepare(body: [character("{", category: 1)] + parameter(1),
                                 arguments: [[character("A"), character("B")]])
        let secondFrame = try XCTUnwrap(second.frames.last)
        secondFrame.endsOptionBody = true
        XCTAssertThrowsError(try readGroup(second)) {
            XCTAssertTrue(String(describing: $0).contains("Incomplete balanced group at loader boundary"))
        }
        XCTAssertEqual(secondFrame.cursor, secondFrame.tokenCount)
        XCTAssertFalse(secondFrame.endsOptionBody)
    }

    func testExpiredDeadlineStopsBeforeCopyingAnArgument() throws {
        let engine = try prepare(body: braces(parameter(1)), arguments: [Array(repeating: character("A"), count: 2048)])
        _ = try engine.raw()
        let frame = try XCTUnwrap(engine.frames.last), point = engine.point
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try engine.groupBody()
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(frame.cursor, 1)
        XCTAssertEqual(engine.point, point)
    }

    func testCancellationIsCheckedBeforeAnArgumentCopy() async throws {
        let task = Task.detached {
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            let point = SourcePoint(file: "input.tex", line: 1, column: 1)
            let open = TeXToken(symbol: .character("{", 1), point: point)
            let close = TeXToken(symbol: .character("}", 2), point: point)
            let argument = Array(repeating: TeXToken(symbol: .character("A", 11), point: point), count: 2048)
            engine.frames = [TeXFrame([open] + argument + [close])]
            try engine.macroCall(TeXMacro(prefix: [], delimiters: [[]], body: [open,
                TeXToken(symbol: .character("#", 6), point: point),
                TeXToken(symbol: .character("1", 12), point: point), close], optionalFirst: nil))
            _ = try engine.raw()
            engine.cancellationCheckAt = Int.max
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try engine.groupBody(); XCTFail("Cancelled argument copy completed") }
            catch is CancellationError { XCTAssertEqual(engine.frames.last?.cursor, 1) }
        }
        try await task.value
    }
    func testBalancedSegmentLookupHandlesLiteralGapsAndCursorRewinds() throws {
        let frame = TeXFrame(Array(repeating: character("X"), count: 300))
        let argument = BalancedMacroArgument(tokens: [character("A"), character("B")], paragraphFree: true)
        frame.balancedArguments = [203: argument, 11: argument, 101: argument]
        for (cursor, next) in [(0, 11), (11, 101), (102, 203), (203, 300), (250, 300), (10, 11)] {
            XCTAssertEqual(frame.nextBalancedArgumentStart(after: cursor), next)
        }
        frame.tokens = [character("Z")]
        XCTAssertTrue(frame.balancedArguments.isEmpty)
        XCTAssertEqual(frame.nextBalancedArgumentStart(after: 0), 1)

        // Near the invocation limit, each literal comma separates two-token
        // argument ranges. A range-table rescan per comma would be quadratic.
        let occurrences = 80_000
        var body: [TeXToken] = []
        for _ in 0..<occurrences { body += parameter(1) + [character(",", category: 12)] }
        let shared = try prepare(body: braces(body), arguments: [[character("A"), character("B")]])
        let flat = try flattenedCopy(of: shared)
        XCTAssertEqual(shared.frames.last?.balancedArguments.count, occurrences)
        XCTAssertEqual(shared.expansion.allocated, occurrences * 3 + 2)
        let actual = try readGroup(shared), expected = try readGroup(flat)
        XCTAssertEqual(actual.count, occurrences * 3)
        XCTAssertEqual(actual.count, expected.count)
        XCTAssertTrue(zip(actual, expected).allSatisfy { $0.symbol == $1.symbol && $0.point == $1.point })
        XCTAssertEqual(shared.point, flat.point)
        XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
        XCTAssertEqual(shared.expansion.allocated, occurrences * 3 + 2)
    }


    private func indexed(_ body: [TeXToken], arguments: [[TeXToken]] = [], isLong: Bool = false) throws -> EngineJob {
        let engine = job()
        var macro = TeXMacro(prefix: [], delimiters: arguments.map { _ in [] }, body: body,
                             optionalFirst: nil, isLong: isLong)
        try macro.validateDefinition(in: engine)
        engine.frames = [TeXFrame(arguments.flatMap { braces($0) })]
        try engine.macroCall(macro)
        return engine
    }

    // Two ordinary braced substitutions. The second one has to narrow the
    // first interval and has no body index of its own.
    private func forwarded(_ contents: [TeXToken], tail: [TeXToken] = []) throws -> EngineJob {
        let job = try indexed(braces(braces(braces(contents))))
        for body in [parameter(1), parameter(1) + tail] {
            try job.macroCall(TeXMacro(prefix: [], delimiters: [[]], body: body,
                                      optionalFirst: nil, isLong: true))
        }
        return job
    }

    private func beginPickup(_ engine: EngineJob) {
        let request = NFSSBodyFontRequest(key: "T1/ptm/m/n/10", fields: ["T1", "ptm", "m", "n"],
                                          sizeText: "10", sizeSP: 655_360)
        engine.nfssBodyAcquisition = NFSSBodyAcquisition(request: request, outerDepth: 0,
            fontNameMeaning: .alias(.control("relax")), conditionState: [], stage: .pickup)
    }

    func testPickupCopiesOnlyBoundedVerifiedGroups() throws {
        for count in [18, EngineJob.cancellationInterval, EngineJob.cancellationInterval + 1] {
            let body = (0..<count).map { character("a", column: 1 + $0) }
            let engine = try indexed(braces(body) + [character("!")])
            beginPickup(engine)
            let before = engine.steps
            same(try readGroup(engine), body)
            XCTAssertEqual(engine.steps - before, count <= EngineJob.cancellationInterval ? 3 : count + 2)
            XCTAssertEqual(try engine.raw()?.symbol, character("!").symbol)
        }
    }

    func testPickupCannotCopyDirectOrAliasedContinuationInsideGroups() throws {
        let prefix = Array(repeating: character("a"), count: 17)
        for name in ["baren@nfssbodyloaded", "baren@nfssbodyselected"] {
            for symbol in [TeXSymbol.control(name), .control("alias"), .active("!")] {
                let hidden = token(symbol, column: 83)
                let contents = prefix + [hidden, character("z")]
                let engines = [
                    try indexed(braces(contents)),
                    try indexed(braces(parameter(1)), arguments: [contents]),
                    try forwarded(contents)
                ]
                for engine in engines {
                    // Even a redefined original name is private. Check the
                    // live meaning of aliases after validating the expansion.
                    engine.assign(symbol, .alias(.control(symbol.name == name ? "relax" : name)), global: false)
                    beginPickup(engine)
                    XCTAssertThrowsError(try readGroup(engine)) {
                        XCTAssertTrue(String(describing: $0).contains("Inspecting an NFSS"), "\($0)")
                    }
                    XCTAssertEqual(engine.point, hidden.point)
                }
            }
        }
    }

    func testPickupChecksTheLastTokenOfEachBoundedSubstitution() throws {
        let hidden = token(.control("baren@nfssbodyloaded"), column: 2048)
        let width = EngineJob.cancellationInterval
        let block = Array(repeating: character("a"), count: width)
        let unsafe = Array(block.dropLast()) + [hidden]
        let jobs = [
            try indexed(braces(unsafe)),
            try indexed(braces(parameter(1) + parameter(2)), arguments: [block, unsafe]),
            try indexed(braces(block + unsafe))
        ]
        for engine in jobs {
            beginPickup(engine)
            XCTAssertThrowsError(try readGroup(engine)) {
                XCTAssertTrue(String(describing: $0).contains("Inspecting an NFSS"), "\($0)")
            }
            XCTAssertEqual(engine.point, hidden.point)
        }
    }

    func testPickupLastPageObservationStaysAtTheOrdinaryRead() throws {
        for name in ["PreviousTotalPages", "@abspage@last"] {
            let observer = token(.control(name), column: 30)
            let content = Array(repeating: character("x"), count: 11) + [observer]
            let engine = try indexed(braces(content))
            beginPickup(engine)
            same(try readGroup(engine), content)
            XCTAssertTrue(engine.refs.observedLastPage)

            let limited = try indexed(braces(content))
            beginPickup(limited)
            limited.steps = EngineJob.baseStepLimit - 4
            XCTAssertThrowsError(try readGroup(limited))
            XCTAssertFalse(limited.refs.observedLastPage)
        }
    }

    func testShortGroupOffsetsUseTheBoundLengthsAndLeaveRoomForLongGroups() throws {
        let pair = [token(.control("relax")), character("x")]
        let large = Array(repeating: character("Z"), count: 10)
        let body = Array(repeating: braces(pair), count: 90).flatMap { $0 } + braces(large)
        let engine = try indexed(body)
        let ranges = try XCTUnwrap(engine.frames.last?.verifiedGroups?.lengths)
        XCTAssertEqual(ranges.count, 64)
        XCTAssertEqual(ranges[1], pair.count)
        XCTAssertNil(ranges[89 * 4 + 1])
        XCTAssertEqual(ranges[90 * 4 + 1], large.count)
        for _ in 0..<90 { same(try readGroup(engine), pair) }
        same(try readGroup(engine), large)

        let marker = character("#", category: 6)
        let dynamic = braces([marker, marker] + parameter(1)) + [token(.control("after"))]
        for value in [[], pair, large] {
            let job = try indexed(dynamic, arguments: [value])
            let lengths = job.frames.last?.verifiedGroups?.lengths
            XCTAssertEqual(lengths?[1], value.isEmpty ? nil : value.count + 1)
            same(try readGroup(job), [marker] + value)
            XCTAssertEqual(try job.raw()?.symbol, .control("after"))
        }
    }

    func testShortRangeAfterBindingAndFullLongRangeTable() throws {
        let control = token(.control("relax"), column: 77)
        let short = braces([control, character("x")])
        let long = braces(Array(repeating: control, count: 5))
        let full = try indexed(short + Array(repeating: long, count: 64).flatMap { $0 })
        let table = try XCTUnwrap(full.frames.last?.verifiedGroups?.lengths)
        XCTAssertEqual(table.count, 64)
        XCTAssertNil(table[1])
        XCTAssertTrue(table.values.allSatisfy { $0 == 5 })

        let three = Array(repeating: control, count: 3)
        let bound = try indexed(braces(parameter(1) + three), arguments: [[]])
        XCTAssertEqual(bound.frames.last?.verifiedGroups?.lengths[1], 3)
        same(try readGroup(bound), three)

        let whole = try indexed(short), ordinary = try flattenedCopy(of: whole)
        XCTAssertEqual(whole.frames.last?.verifiedGroups?.lengths, [1: 2])
        XCTAssertTrue(whole.frames.last?.markerFreeRange(count: short.count) == true)
        for job in [whole, ordinary] {
            try surround(job)
            let start = job.steps
            same(try readGroup(job), short)
            XCTAssertEqual(job.point.column, 900)
            // The verified body needs its own frame for the copy.
            // The flat reader enters the first brace on return. Both
            // consume the caller's close as part of the second return.
            XCTAssertEqual(job.steps - start, job === whole ? 4 : 2 + short.count)
            XCTAssertEqual(try job.raw()?.symbol, character("!").symbol)
        }
    }

    func testVerifiedFinalSliceConsumesOnlyItsOwnClosingBrace() throws {
        for length in [2, 3, 1023, 1024, 1025] {
            let body = (1...length).map { token(.control("relax"), column: $0) }
            let close = character("}", category: 2, column: 4000)
            let tokens = [character("{", category: 1)] + body + [close, close, token(.control("after"))]
            for distance in [1, 2, length, length + 1, length + 2] {
                let indexed = try self.indexed(Array(tokens.dropLast(2)))
                indexed.frames.insert(TeXFrame(Array(tokens.suffix(2))), at: 0)
                let flat = try flattenedCopy(of: indexed)
                for job in [indexed, flat] {
                    _ = try job.raw()
                    job.cancellationCheckAt = job.steps + distance
                    let start = job.steps
                    same(try job.groupBody(), body)
                    XCTAssertEqual(job.steps - start, job === indexed ? length / 1024 + 1 : length + 1)
                    XCTAssertEqual(job.point, close.point)
                }
                XCTAssertEqual(indexed.execution.untilPoll, flat.execution.untilPoll)
                XCTAssertEqual(try indexed.raw()?.symbol.category, 2)
                XCTAssertEqual(try indexed.raw()?.symbol, .control("after"))
            }
        }
        let short = [token(.control("relax")), token(.control("relax"), column: 2)]
        let limited = try indexed(braces(short))
        _ = try limited.raw()
        limited.steps = EngineJob.baseStepLimit - 2
        limited.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try limited.groupBody()) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(limited.frames.last?.cursor, 3)
        XCTAssertEqual(limited.point, short.last?.point)
    }

    func testCancellationAtTheVerifiedCloseKeepsTheLastCopiedPoint() async throws {
        let task = Task.detached {
            let last = SourcePoint(file: "copy.tex", line: 7, column: 3)
            let close = SourcePoint(file: "copy.tex", line: 7, column: 4)
            let body = TeXToken(symbol: .control("relax"), point: last)
            let frame = TeXFrame([body, body, TeXToken(symbol: .character("}", 2), point: close)])
            let job = EngineJob(project: .memory(["main.tex": .text("")]))
            job.frames = [frame]
            job.cancellationCheckAt = 3
            try job.spend()
            frame.cursor = 2
            job.point = last
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try job.consumeVerifiedGroupClose(frame, after: 2); XCTFail("Cancelled close was read") }
            catch is CancellationError {
                XCTAssertEqual(job.steps, 2)
                XCTAssertEqual(frame.cursor, 2)
                XCTAssertEqual(job.point, last)
            }
        }
        try await task.value
    }

    func testForwardedGroupsNeedNoNameAndRespectRepeatedOccurrences() throws {
        let tokens = (1...2051).map { token(.control("relax"), column: $0) }
        let job = try forwarded(tokens, tail: parameter(1) + [character("!")])
        let frame = try XCTUnwrap(job.frames.last)
        XCTAssertNil(frame.verifiedGroups)
        let flat = try flattenedCopy(of: job)
        let allocated = job.expansion.allocated
        job.cancellationCheckAt = job.steps + 5
        flat.cancellationCheckAt = 5
        for _ in 0..<2 {
            let start = frame.cursor
            XCTAssertNil(frame.verifiedGroupLength(allowParagraph: true))
            XCTAssertEqual(try job.raw()?.symbol.category, 1)
            XCTAssertEqual(frame.verifiedGroupLength(allowParagraph: false), tokens.count)
            let before = job.steps
            same(try job.groupBody(allowParagraph: false), try readGroup(flat, allowParagraph: false))
            XCTAssertEqual(job.steps - before, 3) // Final bounded copy includes the close.
            XCTAssertEqual(job.point, flat.point)
            XCTAssertEqual(job.cancellationCheckAt - job.steps, flat.cancellationCheckAt - flat.steps)
            XCTAssertEqual(frame.cursor, start + tokens.count + 2)
            XCTAssertEqual(job.expansion.allocated, allocated)
        }
        XCTAssertEqual(try job.raw()?.symbol, character("!").symbol)
        frame.cursor = 1
        XCTAssertEqual(frame.verifiedGroupLength(allowParagraph: true), tokens.count)
        frame.balancedArguments = [:]
        XCTAssertNil(frame.verifiedGroupLength(allowParagraph: true))
    }

    func testForwardedBoundsRequireBothBracesInsideOneOccurrence() throws {
        let tokens = Array(repeating: token(.control("relax")), count: 10)
        let original = try indexed(braces(tokens))
        let source = try XCTUnwrap(original.frames.last)
        for start in [0, 1] {
            for end in [11, 12] {
                let slice = Array(braces(tokens)[start..<end])
                let frame = TeXFrame(slice)
                frame.balancedArguments = [0: BalancedMacroArgument(tokens: slice, parameter: 1, paragraphFree: true)]
                let view = try XCTUnwrap(source.literalView(start: start, count: slice.count))
                frame.bindArgumentLiterals(CapturedArgumentLiterals(views: [1: view]))
                frame.cursor = 1 - start
                XCTAssertEqual(frame.verifiedGroupLength(allowParagraph: true),
                               start == 0 && end == 12 ? tokens.count : nil)
            }
        }
    }

    func testForwardedGroupsStillCheckLiveOuterAndParagraphRestrictions() throws {
        let outer = token(.control("later"), column: 301)
        let par = token(.control("par"), column: 302)
        let prefix = Array(repeating: character("x"), count: 25)
        for restricted in [outer, par] {
            let job = try forwarded(prefix + [restricted])
            if restricted.symbol == outer.symbol {
                let meaning = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
                job.assign(outer.symbol, .macro(meaning), global: false)
            }
            XCTAssertThrowsError(try readGroup(job, allowParagraph: false)) { error in
                let message = restricted.symbol == outer.symbol ? "Forbidden outer" : "Paragraph ended"
                XCTAssertTrue(String(describing: error).contains(message))
            }
            XCTAssertEqual(job.point, restricted.point)
        }
    }

    func testForwardedGroupsChargeWorkBeforeEachChunk() throws {
        let tokens = (1...1025).map { token(.control("relax"), column: $0) }
        for remaining in [1, 2] {
            let job = try forwarded(tokens)
            let open = try XCTUnwrap(job.raw())
            job.steps = EngineJob.baseStepLimit - remaining
            job.cancellationCheckAt = Int.max
            XCTAssertThrowsError(try job.groupBody()) {
                XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(job.steps, EngineJob.baseStepLimit)
            XCTAssertEqual(job.frames.last?.cursor, remaining == 1 ? 1 : 1025)
            XCTAssertEqual(job.point, remaining == 1 ? open.point : tokens[1023].point)
        }
    }

    func testForwardedDelimitedArgumentKeepsItsInnerDelimiterAndPollDistance() throws {
        let stop = token(.control("stop"), column: 200)
        let contents = Array(repeating: stop, count: 1027) + braces([stop])
        let fast = try forwarded(contents, tail: [stop, character("!")])
        let slow = try flattenedCopy(of: fast)
        let before = fast.steps
        fast.cancellationCheckAt = before + 5
        slow.cancellationCheckAt = 5
        same(try fast.delimitedArgument([stop], allowParagraph: false),
             try slow.delimitedArgument([stop], allowParagraph: false))
        XCTAssertLessThan(fast.steps - before, slow.steps)
        XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
        XCTAssertEqual(try fast.raw()?.symbol, character("!").symbol)
    }

    func testForwardedProofsStayLocalToEachCopyWhenTheSuffixHasAMarker() throws {
        let text = Array(repeating: token(.control("relax")), count: 20)
        let marker = character("#", category: 6)
        let job = try forwarded(braces(text))
        let suffix = braces(text + [marker, marker])
        var macro = TeXMacro(prefix: [], delimiters: [[]], body: parameter(1) + suffix, optionalFirst: nil)
        try macro.validateDefinition(in: job)
        try job.macroCall(macro)
        let frame = try XCTUnwrap(job.frames.last)
        XCTAssertEqual(frame.verifiedGroups?.markerFree, false)
        let first = braces(text).count
        XCTAssertTrue(frame.markerFreeRange(count: first))
        XCTAssertFalse(frame.markerFreeRange(count: first + 1))
        // Capturing both groups has to use the frame's own index. A view
        // of the first argument cannot certify a token past its close.
        let whole = try XCTUnwrap(frame.literalView(start: 0, count: frame.tokenCount))
        let all = (0..<frame.tokenCount).map { frame.token(at: $0) }
        let copy = TeXFrame(all)
        copy.balancedArguments = [0: BalancedMacroArgument(tokens: all, parameter: 1, paragraphFree: true)]
        copy.bindArgumentLiterals(CapturedArgumentLiterals(views: [1: whole]))
        copy.cursor = 1
        XCTAssertNil(copy.verifiedGroupLength(allowParagraph: false))
        copy.cursor = first + 1
        XCTAssertEqual(copy.verifiedGroupLength(allowParagraph: false), text.count + 1)
        let payload = try job.unexpandedPayload(allowParagraph: false)
        XCTAssertTrue(payload.markerFree)
        same(payload.tokens, text)
        let next = try job.unexpandedPayload(allowParagraph: false)
        XCTAssertFalse(next.markerFree)
        same(next.tokens, text + [marker])
        frame.cursor = 1
        XCTAssertEqual(frame.verifiedGroupLength(allowParagraph: false), text.count)
        frame.tokens = all
        XCTAssertNil(frame.verifiedGroupLength(allowParagraph: false))
        XCTAssertFalse(frame.markerFreeRange(count: text.count))
    }

    func testForwardedGroupDoesNotHideAnEscapedParameter() throws {
        let marker = character("#", category: 6)
        let tokens = Array(repeating: token(.control("relax")), count: 1100)
        let job = try forwarded(tokens + [marker, marker])
        let payload = try job.unexpandedPayload(allowParagraph: true)
        XCTAssertFalse(payload.markerFree)
        same(payload.tokens, tokens + [marker])
    }

    func testBodyGroupCopiesRespectSourceColumnsAcrossArgumentAndSliceBoundaries() throws {
        var special = token(.active("!"), column: 22, file: "argument.tex")
        special.protected = true
        special.frozenRelax = true
        special.spelling = .utf8Scalar
        special.alignmentRead = 71
        let lead = (0..<19).map { character("a", column: $0 + 1) }
        let tail = braces([special] + lead)
        let marker = [character("#", category: 6), character("#", category: 6, column: 45)]
        let first = lead + parameter(1)
        let repeated = first + marker + parameter(1)
        let literal = Array(repeating: character("Q"), count: 2051)
        let cases: [([TeXToken], [[TeXToken]])] = [
            (literal, []), (first + tail, [literal]), (first + tail, [[]]),
            (repeated + tail, [tail]), (repeated, [[special]]),
            (lead + parameter(1) + parameter(2), [tail, literal])
        ]
        for (contents, arguments) in cases {
            let body = braces(contents) + [token(.control("after"))]
            for distance in [1, 2, 16, 1023, 1024] {
                let fast = try indexed(body, arguments: arguments)
                let ordinary = try prepare(body: body, arguments: arguments)
                let frame = try XCTUnwrap(fast.frames.last)
                XCTAssertNotNil(frame.verifiedGroups)
                XCTAssertEqual(fast.expansion.allocated, ordinary.expansion.allocated)
                for engine in [fast, ordinary] { engine.cancellationCheckAt = engine.steps + distance }
                let beforeRead = fast.steps
                let actual = try readGroup(fast), expected = try readGroup(ordinary)
                if distance == 1 { same(actual, expected) }
                XCTAssertEqual(actual.count, expected.count)
                XCTAssertEqual(fast.point, ordinary.point)
                XCTAssertEqual(frame.cursor, ordinary.frames.last?.cursor)
                // A literal slice and an unindexed ASCII run can now
                // cost the same. A separate scalar scan still inspects
                // the entire flattened value one token at a time.
                XCTAssertLessThanOrEqual(fast.steps, ordinary.steps)
                if distance == 1 {
                    let scalar = try flattenedCopy(of: try indexed(body, arguments: arguments))
                    let outer = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
                    scalar.assign(.control("UnusedOuter"), .macro(outer), global: false)
                    same(actual, try readGroup(scalar))
                    XCTAssertEqual(scalar.steps, actual.count + 2)
                    XCTAssertLessThan(fast.steps - beforeRead, scalar.steps)
                }
                // Existing argument copies are already charged by chunk. Only
                // the reads actually replaced by this index affect the phase.
                XCTAssertEqual(fast.cancellationCheckAt - fast.steps, ordinary.cancellationCheckAt - ordinary.steps)
                XCTAssertEqual(try fast.raw()?.symbol, .control("after"))
            }
        }
    }

    func testNestedOffsetsAccountForRepeatedEmptyAndEscapedParameters() throws {
        let lead = Array(repeating: character("a"), count: 7)
        let marker = [character("#", category: 6), character("#", category: 6)]
        let nested = braces(lead + parameter(2) + marker + lead)
        let outer = braces(parameter(1) + nested + parameter(2))
        let body = parameter(1) + marker + outer
        for value in [[], lead, braces(lead)] {
            let args = [value, lead]
            let fast = try indexed(body, arguments: args)
            let ordinary = try prepare(body: body, arguments: args)
            for engine in [fast, ordinary] {
                for _ in 0..<(value.count + 1) { _ = try engine.raw() }
            }
            let begin = value.count + 1
            let frame = try XCTUnwrap(fast.frames.last)
            let lengths = try XCTUnwrap(frame.verifiedGroups?.lengths)
            XCTAssertEqual(lengths[begin + 1], value.count + 2 + 3 * lead.count + 1 + lead.count)
            XCTAssertEqual(lengths[begin + 1 + value.count + 1], 3 * lead.count + 1)
            same(try readGroup(fast), try readGroup(ordinary))
            for engine in [fast, ordinary] { engine.frames.last?.cursor = begin + 1 + value.count }
            same(try readGroup(fast), try readGroup(ordinary))
            XCTAssertEqual(frame.cursor, ordinary.frames.last?.cursor)
        }
    }

    func testDelimitedGroupMayStartInAnotherFrameWithoutConsumingTheOuterDelimiter() throws {
        let stop = token(.control("stop"), column: 41)
        let next = token(.control("next"), column: 42)
        var group = braces([stop, next])
        group[0].alignmentRead = 14
        group[3].alignmentRead = 14
        let contents = group + [stop, stop]
        // Popping a spent frame and taking the next token is a single
        // call to raw(). The first lower token is therefore a separator.
        let close = character("}", category: 2, column: 19)
        let fast = try indexed([next] + parameter(1) + [close, stop, next], arguments: [contents])
        XCTAssertEqual(fast.frames.last?.balancedArguments[1]?.tokens.count, contents.count)
        let ordinary = try flattenedCopy(of: fast)
        for engine in [fast, ordinary] {
            engine.frames.append(TeXFrame([character("{", category: 1, column: 11)]))
            engine.cancellationCheckAt = engine.steps + 4
        }
        let before = fast.steps
        same(try fast.delimitedArgument([stop], allowParagraph: false), [next] + contents)
        same(try ordinary.delimitedArgument([stop], allowParagraph: false), [next] + contents)
        XCTAssertLessThan(fast.steps - before, ordinary.steps)
        XCTAssertEqual(fast.point, stop.point)
        XCTAssertEqual(fast.cancellationCheckAt - fast.steps, ordinary.cancellationCheckAt - ordinary.steps)
        XCTAssertEqual(try fast.raw()?.point, next.point)
    }

    func testDelimitedGroupDefersAtExactArgumentLimit() throws {
        let stop = token(.control("stop"), column: 51)
        let close = character("}", category: 2, column: 66)
        let tokens = Array(repeating: token(.control("relax")), count: 249_999)
        let engine = try indexed(parameter(1) + [close, stop], arguments: [tokens])
        engine.frames.append(TeXFrame([character("{", category: 1)]))
        let before = engine.steps
        XCTAssertThrowsError(try engine.delimitedArgument([stop], allowParagraph: true)) {
            XCTAssertTrue(String(describing: $0).contains("Runaway delimited macro argument"))
        }
        XCTAssertEqual(engine.point, close.point)
        XCTAssertGreaterThanOrEqual(engine.steps - before, tokens.count)
        XCTAssertEqual(try engine.raw()?.point, stop.point)
    }

    func testDelimitedInteriorCopiesOnlyVerifiedBalancedSpans() throws {
        let stop = token(.control("stop"), column: 217)
        let tail = token(.control("tail"), column: 218)
        var marked = token(.active("!"), column: 27, file: "argument.tex")
        marked.protected = true
        marked.frozenRelax = true
        marked.spelling = .utf8Scalar
        marked.alignmentRead = 44
        let large = Array(repeating: marked, count: 1024 + 5)
        let arg = large + braces([stop]) + [stop, marked]
        let nested = braces([marked, stop] + parameter(1) + [stop, marked, stop])
        let cases: [([TeXToken], [[TeXToken]])] = [
            (braces(parameter(1)) + [stop, tail], [arg]),
            (nested + [stop, tail], [arg]),
            (braces([stop, marked] + braces([marked, stop, marked, stop]) + [stop]) + [stop, tail], []),
            (braces(nested + parameter(2) + nested) + [stop, tail], [arg, [marked, stop]])
        ]
        for (body, arguments) in cases {
            for distance in [1, 5, 1024] {
                let fast = try indexed(body, arguments: arguments)
                let slow = try flattenedCopy(of: fast)
                let start = fast.steps, allocation = fast.expansion.allocated
                fast.cancellationCheckAt = start + distance
                slow.cancellationCheckAt = distance
                let result = try fast.delimitedArgument([stop], allowParagraph: false)
                same(result, try slow.delimitedArgument([stop], allowParagraph: false))
                XCTAssertEqual(fast.point, stop.point)
                XCTAssertEqual(fast.frames.last?.cursor, slow.frames.last?.cursor)
                XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
                XCTAssertLessThan(fast.steps - start, slow.steps)
                XCTAssertEqual(fast.expansion.allocated, allocation)
                XCTAssertEqual(try fast.raw()?.symbol, tail.symbol)
            }
        }
    }

    func testDelimitedGroupHonorsLiveRestrictionsAndOuterDelimiters() throws {
        let stop = token(.control("stop"))
        let later = token(.control("later"), column: 107)
        let par = token(.control("par"), column: 109)
        let prefix = Array(repeating: token(.control("relax")), count: 8)
        let body = braces(prefix + parameter(1) + prefix) + [stop]
        for special in [later, par] {
            let engine = try indexed(body, arguments: [prefix + [special]], isLong: true)
            engine.restrictedScanDepth += 1
            if special.symbol == later.symbol {
                let outer = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
                engine.assign(later.symbol, .macro(outer), global: false)
            }
            XCTAssertThrowsError(try engine.delimitedArgument([stop], allowParagraph: false)) {
                let reason = special.symbol == later.symbol ? "Forbidden outer" : "Paragraph ended"
                XCTAssertTrue(String(describing: $0).contains(reason))
            }
            XCTAssertEqual(engine.point, special.point)
        }
        let ordinary = try indexed(parameter(1) + [stop], arguments: [prefix + [stop, later]])
        same(try ordinary.delimitedArgument([stop], allowParagraph: false), prefix)
        XCTAssertEqual(try ordinary.raw()?.symbol, later.symbol)
    }

    func testDelimitedGroupChargesEveryBoundedCopyBeforeAdvancing() throws {
        let stop = token(.control("stop"))
        let length = 1024
        let source = (1...(length + 1)).map { token(.control("relax"), column: $0) }
        let job = try indexed(braces(source) + [stop])
        job.steps = EngineJob.baseStepLimit - 3
        job.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try job.delimitedArgument([stop], allowParagraph: true)) {
            XCTAssertTrue(String(describing: $0).contains("execution limit exceeded"))
        }
        XCTAssertEqual(job.steps, EngineJob.baseStepLimit)
        XCTAssertEqual(job.frames.last?.cursor, 1 + length)
        XCTAssertEqual(job.point, source[length - 1].point)
    }

    func testIndexedGroupsRecheckLongParagraphsOuterDefinitionsAndAlignment() throws {
        let letters = Array(repeating: character("a"), count: 14)
        let par = token(.control("par"), column: 111)
        let outer = token(.control("later"), column: 222)
        let body = braces(letters + parameter(1) + letters)
        let cases = [
            try indexed(body, arguments: [[par]], isLong: true),
            try indexed(braces(letters + [par])),
            try indexed(braces(letters + [outer]))
        ]
        for (i, engine) in cases.enumerated() {
            XCTAssertNotNil(engine.frames.last?.verifiedGroups)
            if i == 2 {
                let meaning = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
                engine.assign(outer.symbol, .macro(meaning), global: false)
            }
            XCTAssertThrowsError(try readGroup(engine, allowParagraph: false)) { error in
                XCTAssertTrue(String(describing: error).contains(i == 2 ? "Forbidden outer" : "Paragraph ended"))
            }
            XCTAssertEqual(engine.point, i == 2 ? outer.point : par.point)
        }
        let inside = braces(letters + braces(letters))
        let fast = try indexed(inside), ordinary = try prepare(body: inside, arguments: [])
        for engine in [fast, ordinary] {
            let entry = PrimitiveAlignmentEntry(after: [])
            entry.identifier = 42
            entry.begin(group: 0, scan: 0, stream: 0)
            engine.primitiveAlignmentEntry = entry
        }
        same(try readGroup(fast), try readGroup(ordinary))
        XCTAssertEqual(fast.primitiveAlignmentEntry?.braces, ordinary.primitiveAlignmentEntry?.braces)
        XCTAssertEqual(fast.steps, ordinary.steps)
    }

    func testIndexBoundsInputActionsAndMutationUseTheOrdinaryPath() throws {
        let letters = Array(repeating: character("b"), count: 10)
        let engine = job()
        var macro = TeXMacro(prefix: [], delimiters: [], body: braces(letters), optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        let saved = macro
        XCTAssertNotNil(saved.groupIndex)
        var end = token(.control("cr"))
        end.alignmentEnd = true
        let repeated = Array(repeating: braces(letters), count: 65).flatMap { $0 }
        let deep = (0..<33).reduce(letters) { list, _ in braces(list) }
        let big = braces(Array(repeating: character("a"), count: 8191))
        for input in [braces(letters + [end]), braces(letters + [token(.loaderBoundary)]),
                      braces(letters) + [character("{", category: 1)], repeated, deep, big] {
            macro.body = TeXMacroBody(input)
            XCTAssertNil(macro.groupIndex)
            try macro.validateDefinition(in: engine)
            XCTAssertNil(macro.groupIndex)
        }
        try engine.macroCall(saved)
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertNotNil(frame.verifiedGroups)
        frame.tokens = braces([character("Z")])
        XCTAssertNil(frame.verifiedGroups)
        same(try readGroup(engine), [character("Z")])
        let command = try indexed(braces(letters))
        let groupFrame = try XCTUnwrap(command.frames.last)
        groupFrame.endsOptionBody = true
        same(try readGroup(command), letters)
        XCTAssertTrue(groupFrame.endsOptionBody)
        XCTAssertEqual(try command.raw()?.symbol, .loaderBoundary)
    }

    func testUnscannedOptionalValueIsNeverUsedToBindTheGroupIndex() throws {
        let engine = job(), letters = Array(repeating: character("a"), count: 10)
        var macro = TeXMacro(prefix: [], delimiters: [[]], body: braces(letters + parameter(1)),
                             optionalFirst: [character("}", category: 2)])
        try macro.validateDefinition(in: engine)
        XCTAssertNotNil(macro.groupIndex)
        engine.frames = [TeXFrame([token(.control("after"))])]
        try engine.macroCall(macro)
        XCTAssertNil(engine.frames.last?.verifiedGroups)
        same(try readGroup(engine), letters)
        XCTAssertEqual(try engine.raw()?.symbol.category, 2)
    }

    func testIndexedGroupKeepsExactFailureLocationsAndBulkWorkLimits() throws {
        let contents = (0..<2050).map { character("a", column: $0 + 5) }
        let body = braces(contents), limited = try indexed(body)
        let prefix = Array(repeating: character("P"), count: 249_995)
        XCTAssertThrowsError(try readGroup(limited, prefix: prefix)) {
            XCTAssertTrue(String(describing: $0).contains("TeX group is too large"))
        }
        XCTAssertEqual(limited.point, contents[4].point)
        let charged = try indexed(body)
        _ = try charged.raw()
        charged.steps = EngineJob.baseStepLimit - 2
        charged.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try charged.groupBody()) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(charged.frames.last?.cursor, 1025)
        XCTAssertEqual(charged.point, contents[1023].point)
        let timed = try indexed(body)
        _ = try timed.raw()
        timed.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try timed.groupBody()
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(timed.frames.last?.cursor, 1)
    }

    func testShortMaterializedBodyAndSingleTokenArgumentKeepTheirCharges() throws {
        let marker = [character("#", category: 6), character("#", category: 6)]
        let middle = Array(repeating: character("q"), count: 7)
        let body = braces(parameter(1) + marker + middle + parameter(1))
        let argument = [character("X", column: 28)]
        let fast = try indexed(body, arguments: [argument])
        let ordinary = try prepare(body: body, arguments: [argument])
        let frame = try XCTUnwrap(fast.frames.last)
        XCTAssertNil(frame.borrowedTokens)
        XCTAssertNil(frame.segmentedTokens)
        XCTAssertTrue(frame.balancedArguments.isEmpty)
        XCTAssertNotNil(frame.verifiedGroups)
        XCTAssertEqual(fast.expansion.allocated, frame.tokenCount)
        XCTAssertEqual(fast.expansion.allocated, ordinary.expansion.allocated)
        same(try readGroup(fast), try readGroup(ordinary))
        XCTAssertEqual(fast.point, ordinary.point)
        XCTAssertEqual(fast.cancellationCheckAt - fast.steps, ordinary.cancellationCheckAt - ordinary.steps)
    }

    func testBodyIndexDoesNotCertifyAPartialParagraphDelimiter() throws {
        let engine = job(), paragraph = token(.control("par"), column: 42)
        let delimiter = [paragraph, character("!")]
        let filler = Array(repeating: character("b"), count: 8)
        var macro = TeXMacro(prefix: [], delimiters: [delimiter], body: braces(filler + parameter(1)), optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        engine.frames = [TeXFrame([character("x"), paragraph, character("y")] + delimiter)]
        try engine.macroCall(macro)
        XCTAssertEqual(engine.frames.last?.verifiedGroups?.paragraphFree, false)
        XCTAssertThrowsError(try readGroup(engine, allowParagraph: false)) {
            XCTAssertTrue(String(describing: $0).contains("Paragraph ended"))
        }
        XCTAssertEqual(engine.point, paragraph.point)
    }

    // Simulate an opening brace on a one-token frame followed by a
    // replacement, with the closing brace still on its caller.
    private func surround(_ engine: EngineJob, before: [TeXToken] = [], after: [TeXToken] = []) throws {
        let body = try XCTUnwrap(engine.frames.last)
        let close = character("}", category: 2, column: 900)
        engine.frames = [TeXFrame(after + [close, character("!")]), body,
                         TeXFrame([character("{", category: 1, column: 7)] + before)]
    }

    func testWholeReplacementCopiesFromAnotherFrameAtEitherDepth() throws {
        let run = (0..<39).map { character("a", column: $0 + 13) }
        var special = token(.control("x"), column: 77)
        special.protected = true
        let body = run + braces([special] + run) + run
        for nested in [false, true] {
            let opening = nested ? [character("{", category: 1)] : []
            let closing = nested ? [character("}", category: 2)] : []
            let fast = try indexed(body), flat = try flattenedCopy(of: fast)
            for engine in [fast, flat] {
                try surround(engine, before: opening, after: closing)
                engine.cancellationCheckAt = engine.steps + 8
                let start = engine.steps, allocation = engine.expansion.allocated
                same(try readGroup(engine), opening + body + closing)
                // The flattened body has three text runs, two braces
                // and a protected control. The verified body is one slice.
                // Both return directly to the caller's closing brace.
                XCTAssertEqual(engine.steps - start, 3 + (nested ? 2 : 0) + (engine === fast ? 1 : 6))
                XCTAssertEqual(engine.expansion.allocated, allocation)
                XCTAssertEqual(engine.point.column, 900)
                XCTAssertEqual(try engine.raw()?.symbol, character("!").symbol)
            }
            XCTAssertEqual(fast.cancellationCheckAt - fast.steps, flat.cancellationCheckAt - flat.steps)
        }
    }

    func testWholeReplacementRespectsSubstitutionsAndFollowingFrame() throws {
        let run = Array(repeating: character("a"), count: 17)
        let value = braces(run) + [token(.control("z"), column: 89)]
        let body = run + parameter(1) + braces(parameter(1)) + run
        let engine = try indexed(body, arguments: [value])
        let flat = try flattenedCopy(of: engine)
        let first = try indexed(run)
        for item in [engine, flat] { try surround(item) }
        engine.frames.insert(try XCTUnwrap(first.frames.last), at: 1)
        flat.frames.insert(TeXFrame(run), at: 1)
        let start = engine.steps
        same(try readGroup(engine), try readGroup(flat))
        XCTAssertEqual(engine.point, flat.point)
        XCTAssertLessThan(engine.steps - start, run.count)
        XCTAssertEqual(try engine.raw()?.symbol, character("!").symbol)
    }

    func testWholeReplacementNeverCertifiesASuffixOrSkipsALiveCheck() throws {
        let run = Array(repeating: character("a"), count: 11)
        let body = braces(run) + [character("x", column: 27)]
        let suffix = try indexed(body)
        _ = try suffix.raw()
        _ = try suffix.raw()
        same(try suffix.groupBody(), Array(run.dropFirst()))
        XCTAssertEqual(try suffix.raw()?.point.column, 27)
        for name in ["par", "nowOuter"] {
            let stop = token(.control(name), column: 45)
            let engine = try indexed(run + [stop] + run)
            if name != "par" {
                let macro = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
                engine.assign(stop.symbol, .macro(macro), global: false)
            }
            try surround(engine)
            XCTAssertThrowsError(try readGroup(engine, allowParagraph: false)) { error in
                XCTAssertTrue(String(describing: error).contains(name == "par" ? "Paragraph ended" : "Forbidden outer"))
            }
            XCTAssertEqual(engine.point, stop.point)
        }
    }

    func testCompleteFramePreservesSpellingProofsAcrossAMacroCall() throws {
        let word = Array(repeating: character("x"), count: 12)
        let marker = character("#", category: 6)
        let open = character("{", category: 1), close = character("}", category: 2)
        for special in [open, close, marker] {
            XCTAssertNil(special.indexableASCII)
            let text = TeXFrame(word + [special])
            text.indexShortRegisterText()
            XCTAssertNil(text.verifiedGroups)
        }
        for kind in 0...2 {
            let source = try indexed(kind == 0 ? word + [marker, marker] : word)
            let flat = try flattenedCopy(of: source)
            for engine in [source, flat] {
                try surround(engine, before: kind == 1 ? [open] : [], after: kind == 1 ? [close] : [])
                var relay = TeXMacro(prefix: [], delimiters: [[]], body: parameter(1) + word, optionalFirst: nil)
                try relay.validateDefinition(in: engine)
                try engine.macroCall(relay)
                let frame = try XCTUnwrap(engine.frames.last)
                XCTAssertEqual(frame.verifiedGroups?.markerFree, kind != 0)
                switch kind {
                case 0:
                    XCTAssertNil(frame.literalName)
                    XCTAssertEqual(frame.token(at: word.count).symbol, marker.symbol)
                case 1:
                    XCTAssertEqual(frame.token(at: 0).symbol, open.symbol)
                    frame.cursor = 1
                    XCTAssertEqual(frame.verifiedGroupLength(allowParagraph: false), word.count)
                    same(try engine.groupBody(allowParagraph: false), word)
                default:
                    XCTAssertEqual(frame.literalName, String(repeating: "x", count: word.count))
                }
            }
        }
    }

    func testWholeReplacementCannotCrossAGroupOrExecutionLimit() throws {
        let run = (0..<2050).map { character("a", column: $0 + 10) }
        let body = braces(run)
        let limited = try indexed(body)
        try surround(limited)
        let prefix = Array(repeating: character("x"), count: 249_995)
        XCTAssertThrowsError(try readGroup(limited, prefix: prefix)) {
            XCTAssertTrue(String(describing: $0).contains("TeX group is too large"))
        }
        XCTAssertEqual(limited.point, body[4].point)
        let charged = try indexed(body)
        try surround(charged)
        charged.steps = EngineJob.baseStepLimit - 4
        charged.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try readGroup(charged)) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(charged.frames.last?.cursor, 1024)
        XCTAssertEqual(charged.point, body[1023].point)
    }

    func testConsumedPrefixBeforeNestedBodyUsesTheMatchingClose() throws {
        let letters = Array(repeating: character("a"), count: 16)
        let body = braces([character("b")] + braces(letters) + [character("t")])
        let fast = try indexed(body), ordinary = try prepare(body: body, arguments: [])
        for engine in [fast, ordinary] {
            _ = try engine.raw()
            let prefix = try XCTUnwrap(engine.raw())
            let result = try readGroup(engine, prefix: [prefix])
            same(result, [prefix] + letters)
            XCTAssertEqual(try engine.raw()?.symbol, .character("t", 11))
        }
        XCTAssertEqual(fast.frames.last?.cursor, ordinary.frames.last?.cursor)
        XCTAssertEqual(fast.cancellationCheckAt - fast.steps, ordinary.cancellationCheckAt - ordinary.steps)
    }
}
