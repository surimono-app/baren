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

    private func registerExpansion(_ value: [TeXToken]) throws -> EngineJob {
        let job = EngineJob(project: .memory(["setup.tex": .text(#"\toksdef\storage=232\bye"#)]))
        _ = try job.run("setup.tex")
        job.state.tokenLists[232] = value
        job.frames = [TeXFrame([job.controlToken("storage"), stop])]
        return job
    }

    func testUnindexedNameStopsForLiveExpansionAndRetainsTheLastInputBoundary() throws {
        let body = chars("abc@12") + [token(.control("insert"))] + chars("tail") + [stop]
        let job = EngineJob(project: .memory(["main.tex": .text("")]))
        job.frames = [TeXFrame(body)]
        job.assign(.control("insert"), .macro(TeXMacro(prefix: [], delimiters: [], body: chars("MID"),
                                                       optionalFirst: nil)), global: false)
        job.cancellationCheckAt = 4
        let result = try job.scanControlName(deferBranchAt: nil)
        XCTAssertEqual(result.symbol, .control("abc@12MIDtail"))
        XCTAssertEqual(job.point, stop.point)
        XCTAssertEqual(job.frames.last?.cursor, body.count)
        XCTAssertEqual(job.csNameDepth, 0)

        let plain = EngineJob(project: .memory(["main.tex": .text("")]))
        let word = String(repeating: "R", count: EngineJob.cancellationInterval + 9)
        plain.frames = [TeXFrame(chars(word) + [stop])]
        plain.cancellationCheckAt = 7
        XCTAssertEqual(try plain.scanControlName(deferBranchAt: nil).symbol, .control(word))
        XCTAssertEqual(plain.steps, 3)
        XCTAssertEqual(plain.execution.untilPoll, EngineJob.cancellationInterval - 3)
    }

    func testShortRegisterExpansionProvesOnlyTheInstalledValueAndChargesItsScan() throws {
        for count in [0, 2, 3, 64, 65] {
            let word = String(repeating: "q", count: count)
            let job = try registerExpansion(chars(word))
            let before = job.steps
            job.cancellationCheckAt = before + 2
            XCTAssertTrue(try job.expandOne(job.controlToken("the")))
            let indexed = (3...64).contains(count)
            XCTAssertEqual(job.steps - before, indexed ? 2 : 1)
            XCTAssertEqual(job.cancellationCheckAt - job.steps, 1)
            XCTAssertEqual(job.frames.count, count > 0 ? 2 : 1)
            XCTAssertEqual(job.frames.last?.literalName, indexed ? word : nil)
            job.state.tokenLists[232] = chars("replacement")
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(word))
            XCTAssertEqual(job.point, stop.point)
            XCTAssertEqual(job.cancellationCheckAt - job.steps, EngineJob.cancellationInterval - count - (count == 0 ? 0 : 1))
        }
    }

    func testShortRegisterRejectsNonliteralAndDecoratedTokensWithoutConsumingThem() throws {
        var special = [token(.character("é", 11)), token(.active("?")), stop,
                       token(.character("#", 6)), token(.character("{", 1))]
        var t = token(.character("a", 11))
        t.protected = true
        special.append(t)
        t.protected = false
        t.spelling = .utf8Scalar
        special.append(t)
        t.spelling = .single
        t.alignmentRead = 1
        special.append(t)
        for last in special {
            let body = chars("family") + [last]
            let job = try registerExpansion(body)
            let before = job.steps
            job.cancellationCheckAt = before + 9
            XCTAssertTrue(try job.expandOne(job.controlToken("the")))
            XCTAssertEqual(job.steps - before, 2)
            XCTAssertEqual(job.cancellationCheckAt - job.steps, 8)
            let frame = try XCTUnwrap(job.frames.last)
            XCTAssertNil(frame.verifiedGroups)
            XCTAssertEqual(frame.cursor, 0)
            XCTAssertEqual(frame.tokens.map(\.symbol), body.map(\.symbol))
        }
    }

    func testRegisterNameAfterTokenBackUpAndNumericExpansion() throws {
        let job = try registerExpansion(chars("family"))
        XCTAssertTrue(try job.expandOne(job.controlToken("the")))
        let frame = try XCTUnwrap(job.frames.last)
        _ = try job.raw()
        let backedUp = try XCTUnwrap(job.raw())
        try job.push([backedUp])
        XCTAssertEqual(frame.literalName, "mily")
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("amily"))
        for (setup, word) in [(#"\countdef\value=47\value=-134"#, "-134"),
                              (#"\skipdef\value=49\value=1pt plus 2fil"#, "1.0pt plus 2.0fil")] {
            let numeric = EngineJob(project: .memory(["count.tex": .text(setup + #"\relax\bye"#)]))
            _ = try numeric.run("count.tex")
            numeric.frames = [TeXFrame([numeric.controlToken("value"), stop])]
            XCTAssertTrue(try numeric.expandOne(numeric.controlToken("the")))
            XCTAssertEqual(numeric.frames.last?.literalName, word)
            XCTAssertEqual(try numeric.scanControlName(deferBranchAt: nil).symbol, .control(word))
        }
    }

    func testRegisterNameInsideDefinitionUsesTheCurrentValue() throws {
        let source = #"""
        \toks0={first}\expandafter\def\csname\the\toks0\endcsname{one}%
        \toks0={second}\expandafter\def\csname\the\toks0\endcsname{two}%
        \message{\first,\second}\bye
        """#
        let job = EngineJob(project: .memory(["use.tex": .text(source)]))
        _ = try job.run("use.tex")
        XCTAssertEqual(job.messages, ["one,two"])
    }

    func testInteriorOffsetOfSeveralLiteralNamesRequiresAnExactStartOrOneByteSkip() {
        let regions = BoundMacroGroups(lengths: [:], names: [0: "first", 6: "second"],
                                       paragraphFree: true, markerFree: true)
        for (base, word) in regions.names {
            XCTAssertEqual(regions.nameFragment(at: base, from: 0, to: 12), word)
            XCTAssertEqual(regions.nameFragment(at: base + 1, from: 0, to: 12), String(word.dropFirst()))
            XCTAssertNil(regions.nameFragment(at: base + 2, from: 0, to: 12))
        }
    }

    func testShortRegisterVerificationStillHonorsTheExecutionLimit() throws {
        let job = try registerExpansion(chars("example"))
        job.steps = EngineJob.baseStepLimit - 2
        job.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try job.expandOne(job.controlToken("the"))) { error in
            XCTAssertTrue(String(describing: error).contains("TeX execution limit exceeded"))
        }
        XCTAssertNil(job.frames.last?.verifiedGroups)
    }

    // Keep a scalar reference reader for the indexed and unindexed
    // paths. Previously read alignment tokens cannot be batched. Their
    // source, category and expansion here are unchanged.
    private func scalarReference(_ tokens: [TeXToken]) -> [TeXToken] {
        tokens.map { var token = $0; token.alignmentRead = 17; return token }
    }

    func testUnindexedExpansionRetainsProtectedControlsBracesAndPolls() throws {
        let word = chars(String(repeating: "Ab: ", count: 300))
        var protected = token(.control("undefined"), 1201)
        protected.protected = true
        let open = token(.character("{", 1), 1202), close = token(.character("}", 2), 1203)
        let body = word + [protected, open] + chars("text") + [close]
        for use in [EngineJob.ExpandedListUse.ordinary, .macroReplacement, .expandedText, .diagnostic, .caseConversion] {
            let fast = EngineJob(project: .memory(["main.tex": .text("")]))
            let plain = EngineJob(project: .memory(["main.tex": .text("")]))
            for job in [fast, plain] {
                job.frames = [TeXFrame((job === fast ? body : scalarReference(body)) + [close, stop])]
                job.cancellationCheckAt = 39
            }
            let observed = try fast.expandedListBody(use: use, balanced: true)
            let expected = try plain.expandedListBody(use: use, balanced: true)
            XCTAssertEqual(observed.map(\.symbol), expected.map(\.symbol))
            XCTAssertEqual(observed.map(\.point), body.map(\.point))
            XCTAssertEqual(observed.map(\.spelling), expected.map(\.spelling))
            XCTAssertEqual(observed.map(\.storedAfterNoexpand), expected.map(\.storedAfterNoexpand))
            XCTAssertEqual(observed.map(\.frozenRelax), expected.map(\.frozenRelax))
            XCTAssertEqual(observed.map(\.protected), expected.map(\.protected))
            XCTAssertEqual(observed.map(\.alignmentEnd), expected.map(\.alignmentEnd))
            XCTAssertEqual(observed.map(\.alignmentRead), body.map(\.alignmentRead))
            XCTAssertFalse(observed[word.count].protected)
            XCTAssertEqual(fast.steps, use == .caseConversion ? plain.steps : 7)
            XCTAssertEqual(fast.execution.untilPoll, plain.execution.untilPoll)
            XCTAssertEqual(try fast.raw()?.symbol, stop.symbol)
        }
    }

    func testUnindexedExpansionDoesNotCrossTheBudgetOrAlignmentEntry() throws {
        let word = chars("prefix")
        let engine = EngineJob(project: .memory(["main.tex": .text("")]))
        engine.frames = [TeXFrame(word)]
        engine.steps = EngineJob.baseStepLimit - 3
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try engine.expandedListBody(use: .ordinary, balanced: false))
        XCTAssertEqual(engine.frames.last?.cursor, 2)
        let aligned = EngineJob(project: .memory(["main.tex": .text("")]))
        aligned.frames = [TeXFrame(word)]
        let entry = PrimitiveAlignmentEntry(after: [])
        entry.identifier = 42
        entry.begin(group: 0, scan: 0, stream: 0)
        aligned.primitiveAlignmentEntry = entry
        let value = try aligned.expandedListBody(use: .ordinary, balanced: false)
        XCTAssertEqual(value.map(\.alignmentRead), Array(repeating: 42, count: word.count))
    }

    func testExpandedListsCopyVerifiedCharactersWithTheirPositionsAndCategories() throws {
        let word = chars("ab c:de")
        for use in [EngineJob.ExpandedListUse.ordinary, .macroReplacement, .expandedText, .diagnostic, .caseConversion] {
            for balanced in [true, false] {
                let engine = try prepared(word)
                let flat = EngineJob(project: .memory(["main.tex": .text("")]))
                flat.frames = [TeXFrame(scalarReference(word))]
                for job in [engine, flat] {
                    if balanced {
                        job.frames.insert(TeXFrame([token(.character("}", 2), 82), stop]), at: 0)
                    }
                    job.frames.append(TeXFrame([]))
                    job.cancellationCheckAt = job.steps + 4
                }
                let prior = flat.steps, before = engine.steps
                let actual = try engine.expandedListBody(use: use, balanced: balanced)
                let expected = try flat.expandedListBody(use: use, balanced: balanced)
                XCTAssertEqual(actual.map(\.point), word.map(\.point))
                XCTAssertEqual(actual.map(\.symbol), expected.map(\.symbol))
                XCTAssertEqual(actual.map(\.point), expected.map(\.point))
                XCTAssertEqual(engine.point, flat.point)
                // The tagged scalar reference can read its first token
                // on return. The real run first exposes the literal index.
                XCTAssertEqual(flat.steps - prior - (engine.steps - before), use == .caseConversion ? 0 : word.count - 2)
                XCTAssertEqual(engine.cancellationCheckAt - engine.steps, flat.cancellationCheckAt - flat.steps)
                XCTAssertEqual(try engine.raw()?.symbol, try flat.raw()?.symbol)
            }
        }
    }

    func testLongLiteralReplacementsRetainCharactersWhileCopyingBoundedSlices() throws {
        var word = chars(String(repeating: "x", count: 2051))
        word[3] = token(.character(" ", 8), 4)
        word[63] = token(.character("é", 12), 64)
        word[63].spelling = .utf8Scalar
        word[64] = token(.character("&", 4), 65)
        for use in [EngineJob.ExpandedListUse.macroReplacement, .expandedText, .caseConversion] {
            let fast = try prepared(word, args: [chars("unused")])
            let flat = try prepared(scalarReference(word), args: [chars("unused")], index: false)
            XCTAssertEqual(fast.frames.last?.literalExpansionCount, 64)
            XCTAssertNil(flat.frames.last?.literalExpansionCount)
            for job in [fast, flat] {
                job.frames.insert(TeXFrame([token(.character("}", 2)), stop]), at: 0)
                job.cancellationCheckAt = job.steps + 39
            }
            let before = fast.steps, prior = flat.steps
            let actual = try fast.expandedListBody(use: use, balanced: true)
            let expected = try flat.expandedListBody(use: use, balanced: true)
            XCTAssertEqual(actual.map(\.symbol), expected.map(\.symbol))
            XCTAssertEqual(actual.map(\.point), word.map(\.point))
            XCTAssertEqual(actual[63].spelling, .utf8Scalar)
            let saved = use == .caseConversion ? 0 : word.count - (word.count + 63) / 64
            XCTAssertEqual(flat.steps - prior - (fast.steps - before), saved)
            XCTAssertEqual(fast.cancellationCheckAt - fast.steps, flat.cancellationCheckAt - flat.steps)
            XCTAssertEqual(try fast.raw()?.symbol, stop.symbol)
        }
    }

    func testLongLiteralProofDoesNotTurnAReplacementIntoAControlName() throws {
        for n in [64, 65, 8193] {
            let text = String(repeating: "q", count: n)
            let fast = try prepared(chars(text))
            let flat = try prepared(chars(text), index: false)
            for job in [fast, flat] {
                job.frames.insert(TeXFrame([stop]), at: 0)
                XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(text))
            }
            XCTAssertEqual(fast.point, flat.point)
        }
        let engine = try prepared(chars("ok"))
        for n in [64, 65, 250_000, 250_001] {
            let word = Array(repeating: token(.character("$", 3)), count: n)
            let check = try engine.validateBody(word, parameters: 0, indexLiterals: true)
            XCTAssertEqual(check.longLiteral, n == 65 || n == 250_000)
        }
        XCTAssertTrue(token(.character("^", 7)).isExpansionLiteral)
        XCTAssertFalse(token(.active("~")).isExpansionLiteral)
        XCTAssertFalse(token(.character("字", 16)).isExpansionLiteral)
    }

    func testLongExpansionProofIsBoundToTheValidatedBody() throws {
        let word = chars(String(repeating: "x", count: 8193))
        let job = try prepared(word)
        var macro = TeXMacro(prefix: [], delimiters: [], body: word, optionalFirst: nil)
        try macro.validateDefinition(in: job)
        let original = macro
        XCTAssertTrue(original.hasLongLiteralBody)
        macro.body = TeXMacroBody([stop])
        XCTAssertFalse(macro.hasLongLiteralBody)
        XCTAssertTrue(original.hasLongLiteralBody)
        let frame = try XCTUnwrap(job.frames.last)
        frame.tokens = [token(.control("missing"))]
        XCTAssertNil(frame.literalExpansionCount)
        XCTAssertThrowsError(try job.expandedListBody(use: .macroReplacement, balanced: false))

        var protected = word[0], alignment = word[0], frozen = word[0], read = word[0]
        protected.protected = true
        alignment.alignmentEnd = true
        frozen.frozenRelax = true
        read.alignmentRead = 1
        for suffix in [[protected], [alignment], [frozen], [read], [stop], [marker, marker],
                       [token(.character("}", 2))], [token(.character("{", 1))], [token(.loaderBoundary)]] {
            macro.body = TeXMacroBody(word + suffix)
            try macro.validateDefinition(in: job)
            XCTAssertFalse(macro.hasLongLiteralBody)
        }
        let limit = try prepared(word)
        limit.steps = EngineJob.baseStepLimit - 2
        limit.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try limit.expandedListBody(use: .macroReplacement, balanced: false))
        XCTAssertEqual(limit.frames.last?.cursor, 64)
    }

    func testExpandedListStopsAtActualControlProtectionAndLoaderBoundaries() throws {
        let word = chars("alpha")
        var protected = token(.control("neverdefined"), 45)
        protected.protected = true
        let engine = try prepared(word + [protected] + chars("end"))
        let result = try engine.expandedListBody(use: .macroReplacement, balanced: false)
        XCTAssertEqual(result.map(\.symbol), (word + [protected] + chars("end")).map(\.symbol))
        XCTAssertFalse(result[word.count].protected)
        for sentinel in [token(.loaderBoundary, 53), token(.control("neverdefined"), 54)] {
            let failure = try prepared(word + [sentinel] + chars("end"))
            XCTAssertThrowsError(try failure.expandedListBody(use: .expandedText, balanced: false))
            XCTAssertEqual(failure.point, sentinel.point)
            XCTAssertEqual(failure.frames.last?.cursor, word.count + 1)
        }
        let pending = try prepared(word)
        pending.frames.last?.endsOptionBody = true
        XCTAssertThrowsError(try pending.expandedListBody(use: .ordinary, balanced: false))
        XCTAssertEqual(pending.frames.last?.endsOptionBody, false)
    }

    func testExpandedListReadsEachSubstitutionAndNeverConsumesAClosingBrace() throws {
        let one = [marker, token(.character("1", 12))]
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let text = chars("first")
        let engine = try prepared([open] + one + [close] + chars("middle") + one, args: [text])
        engine.frames.insert(TeXFrame([close, stop]), at: 0)
        let result = try engine.expandedListBody(use: .macroReplacement, balanced: true)
        let want = [open] + text + [close] + chars("middle") + text
        XCTAssertEqual(result.map(\.symbol), want.map(\.symbol))
        XCTAssertEqual(result.map(\.point), want.map(\.point))
        XCTAssertEqual(try engine.raw()?.point, stop.point)
    }

    func testExpandedListChecksDeadlineAndBudgetBeforeCopy() throws {
        let word = chars("checked")
        let engine = try prepared(word)
        engine.steps = EngineJob.baseStepLimit - 1
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try engine.expandedListBody(use: .ordinary, balanced: false)) { error in
            XCTAssertTrue(String(describing: error).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(engine.frames.last?.cursor, 0)
        let timed = try prepared(word)
        timed.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try timed.expandedListBody(use: .diagnostic, balanced: false)
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(timed.frames.last?.cursor, 0)
    }

    func testExpandedListChecksTheActualFirstExcessToken() throws {
        let end = chars("abc")
        let close = token(.character("}", 2))
        for count in [249_997, 249_998] {
            let engine = try registerExpansion(Array(repeating: end[0], count: count))
            let frame = try XCTUnwrap(prepared(end + [close]).frames.last)
            engine.frames = [frame, TeXFrame([engine.controlToken("the"), engine.controlToken("storage")])]
            if count + end.count == 250_000 {
                let value = try engine.expandedListBody(use: .expandedText, balanced: true)
                XCTAssertEqual(value.count, 250_000)
                XCTAssertEqual(value.suffix(3).map(\.point), end.map(\.point))
                XCTAssertEqual(frame.cursor, 4)
            } else {
                XCTAssertThrowsError(try engine.expandedListBody(use: .expandedText, balanced: true)) { error in
                    XCTAssertTrue(String(describing: error).contains("Expanded token list is too large"))
                }
                XCTAssertEqual(engine.point, end[2].point)
                XCTAssertEqual(frame.cursor, 3)
            }
        }
    }

    func testUnindexedTailReportsTheExactFirstExcessCharacter() throws {
        let word = chars("abc")
        let close = token(.character("}", 2))
        for room in 0...3 {
            for tail in [word, scalarReference(word)] {
                let job = try registerExpansion(Array(repeating: word[0], count: 250_000 - room))
                let frame = TeXFrame(tail + [close])
                job.frames = [frame, TeXFrame([job.controlToken("the"), job.controlToken("storage")])]
                if room == word.count {
                    let output = try job.expandedListBody(use: .expandedText, balanced: true)
                    XCTAssertEqual(output.count, 250_000)
                    XCTAssertEqual(output.suffix(3).map(\.point), word.map(\.point))
                } else {
                    XCTAssertThrowsError(try job.expandedListBody(use: .expandedText, balanced: true)) {
                        XCTAssertTrue(String(describing: $0).contains("Expanded token list is too large"))
                    }
                    XCTAssertEqual(job.point, word[room].point)
                }
                XCTAssertEqual(frame.cursor, room + 1)
            }
        }
    }

    func testExpandedListCopiesOnlyTheCurrentSliceOfAnIndexedWord() throws {
        let word = chars("northsouth")
        for cut in 1..<word.count {
            let engine = try prepared(word)
            let frame = TeXFrame(TeXTokenSegments([word[..<cut], word[cut...]]))
            frame.verifiedGroups = try XCTUnwrap(engine.frames.last?.verifiedGroups)
            engine.frames = [frame]
            let prior = engine.steps
            engine.cancellationCheckAt = prior + 3
            let result = try engine.expandedListBody(use: .ordinary, balanced: false)
            XCTAssertEqual(result.map(\.point), word.map(\.point))
            XCTAssertEqual(result.map(\.symbol), word.map(\.symbol))
            XCTAssertEqual(frame.cursor, word.count)
            XCTAssertEqual(engine.steps - prior, 3) // two slices (possibly one last raw character) and pop
            XCTAssertEqual(engine.cancellationCheckAt - engine.steps, EngineJob.cancellationInterval + 2 - word.count)
        }
    }

    func testCommandBodyIndexesLiteralNamesAndInvalidatesThemOnEditing() throws {
        let job = EngineJob(project: .memory(["main.tex": .text("")]))
        let word = "keyfamily"
        var input = [token(.character("{", 1))] + chars(word)
        input += [stop, token(.character("}", 2))]
        job.frames = [TeXFrame(input)]
        var macro = try job.commandBody(isLong: true)
        XCTAssertEqual(macro.branchLiterals, [0: word.utf8.count])
        try job.macroCall(macro)
        XCTAssertEqual(job.frames.last?.literalName, word)
        let before = job.steps
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(word))
        let flat = EngineJob(project: .memory(["main.tex": .text("")]))
        flat.frames = [TeXFrame(chars(word) + [stop])]
        XCTAssertEqual(try flat.scanControlName(deferBranchAt: nil).symbol, .control(word))
        XCTAssertEqual(job.steps - before, 1)
        XCTAssertEqual(flat.steps, 2) // The unindexed terminator is a separate read.
        try macro.editBody(in: job) { $0[0] = self.token(.character("x", 11)) }
        XCTAssertNil(macro.branchLiterals)
        XCTAssertNil(macro.groupIndex)
        try job.macroCall(macro)
        XCTAssertNil(job.frames.last?.literalName)
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("xeyfamily"))
    }

    func testIndexedStemCanIncludeOneVerifiedCharacterFromThisSubstitution() throws {
        let body = chars("family@") + first + [stop, token(.control("tail"))]
        let digit = token(.character("7", 12), 701)
        for byte in [digit, token(.character("X", 11), 702), token(.character(" ", 10), 703)] {
            let fast = try prepared(body, args: [[byte]])
            let slow = try prepared(body, args: [[byte]], index: false)
            let frame = try XCTUnwrap(fast.frames.last)
            XCTAssertEqual(frame.literalName, "family@" + (byte.symbol.literal ?? ""))
            XCTAssertEqual(frame.token(at: 7).point, byte.point)
            fast.cancellationCheckAt = fast.steps + 3
            slow.cancellationCheckAt = slow.steps + 3
            let start = fast.steps
            let name = try fast.scanControlName(deferBranchAt: nil)
            XCTAssertEqual(name.symbol, try slow.scanControlName(deferBranchAt: nil).symbol)
            XCTAssertEqual(fast.steps - start, 1)
            XCTAssertEqual(fast.point, stop.point)
            XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
            XCTAssertEqual(try fast.raw()?.symbol, .control("tail"))
        }
    }

    func testAdjacentOriginalTerminatorKeepsPointAndPollDistance() throws {
        let ending = token(.control("endcsname"), 200)
        let body = chars("alphabet") + [ending, token(.control("next"))]
        for distance in [1, 2, 8, 9, 10, EngineJob.cancellationInterval] {
            let fast = try prepared(body)
            let slow = try prepared(body, index: false)
            let start = fast.steps
            fast.cancellationCheckAt = start + distance
            slow.cancellationCheckAt = slow.steps + distance
            let origin = fast.point
            let name = try fast.scanControlName(deferBranchAt: nil)
            XCTAssertEqual(name.symbol, try slow.scanControlName(deferBranchAt: nil).symbol)
            XCTAssertEqual(name.point, origin)
            XCTAssertEqual(fast.point, ending.point)
            XCTAssertEqual(fast.steps - start, 1)
            XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
            XCTAssertEqual(try fast.raw()?.symbol, .control("next"))
        }
    }

    func testStoredSuppressionIsNotAnUntouchedTerminator() throws {
        var marked = stop
        marked.protected = true
        let macro = try prepared(chars("prefix") + first, args: [[marked]])
        let frame = try XCTUnwrap(macro.frames.last)
        let saved = frame.token(at: frame.tokenCount - 1)
        XCTAssertEqual(saved.symbol, stop.symbol)
        XCTAssertFalse(saved.protected)
        XCTAssertTrue(saved.storedAfterNoexpand)
        XCTAssertFalse(stop.storedAfterNoexpand)
        let before = macro.steps
        XCTAssertEqual(try macro.scanControlName(deferBranchAt: nil).symbol, .control("prefix"))
        XCTAssertEqual(macro.steps - before, 2)
        XCTAssertEqual(macro.point, stop.point)
    }

    func testMarkedTerminatorsStillGoThroughTheIndividualReader() throws {
        var protected = stop, frozen = stop, alignment = stop, spelled = stop
        protected.protected = true
        frozen.frozenRelax = true
        alignment.alignmentRead = 1
        spelled.spelling = .utf8ControlName
        for end in [protected, frozen, alignment, spelled] {
            let job = try prepared(chars("prefix") + [stop])
            // Supply this marker via the argument, outside the literal
            // whose meaning has already been checked.
            let macro = try prepared(chars("prefix") + first, args: [[end]])
            let plain = try prepared(chars("prefix") + first, args: [[end]], index: false)
            XCTAssertEqual(macro.frames.last?.literalName, job.frames.last?.literalName)
            func observed(_ engine: EngineJob) -> String {
                do { return String(describing: try engine.scanControlName(deferBranchAt: nil).symbol) }
                catch { return String(describing: error) }
            }
            let before = macro.steps
            XCTAssertEqual(observed(macro), observed(plain))
            XCTAssertEqual(macro.point, plain.point)
            XCTAssertEqual(macro.steps - before, 2)
        }
    }

    func testTerminatorLookupIsLiveEvenAfterTheLiteralWasIndexed() throws {
        let body = chars("first") + [stop, token(.control("tail"))]
        let job = try prepared(body)
        job.assign(stop.symbol, .alias(.control("relax")), global: false)
        XCTAssertThrowsError(try job.scanControlName(deferBranchAt: nil)) {
            XCTAssertTrue(String(describing: $0).contains("Invalid csname token"))
        }
        XCTAssertEqual(job.point, stop.point)
        XCTAssertEqual(try job.raw()?.symbol, .control("tail"))

        let split = try prepared(chars("first"))
        split.frames.insert(TeXFrame([stop]), at: 0)
        let before = split.steps
        XCTAssertEqual(try split.scanControlName(deferBranchAt: nil).symbol, .control("first"))
        XCTAssertEqual(split.steps - before, 2)
        XCTAssertEqual(split.point, stop.point)
    }

    func testIndexedStemStopsAtAliasesMarkersAndTheFirstNonliteral() throws {
        let alias = token(.control("finish"), 73)
        let body = chars("value") + first + [stop]
        let job = try prepared(body, args: [[alias]])
        job.assign(alias.symbol, .alias(.control("endcsname")), global: false)
        XCTAssertEqual(job.frames.last?.literalName, "value")
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("value"))
        XCTAssertEqual(job.point, alias.point)
        XCTAssertEqual(try job.raw()?.point, stop.point)
        var protected = token(.character("c", 11))
        protected.protected = true
        for value in [[], [protected], [token(.active("!"))], chars("é"), chars("xy")] {
            let reader = try prepared(body, args: [value])
            XCTAssertEqual(reader.frames.last?.literalName, "value")
        }
        for (separator, expected) in [(first, "valueq"), ([marker, marker], "value"), ([token(.control("relax"))], "value")] {
            let program = chars("value") + separator + first + [stop]
            let reader = try prepared(program, args: [chars("q")])
            XCTAssertEqual(reader.frames.last?.literalName, expected)
        }
    }

    func testJoinedStemCannotEscapeAnArgumentOrAStorageSlice() throws {
        let word = chars("alphabet")
        let boundary = token(.control("cut"), 37)
        for copies in [1, 6] {
            let unit = word + first + chars("de") + [boundary]
            let body = Array(repeating: unit, count: copies).flatMap { $0 }
            let job = try prepared(body, args: [chars("X")])
            let source = try XCTUnwrap(job.frames.last)
            XCTAssertEqual(source.segmentedTokens != nil, copies > 1)
            XCTAssertEqual(source.literalName, "alphabetX")
            source.cursor = word.count + 1
            XCTAssertEqual(source.literalName, "de")
            source.cursor = 0
            let inner = TeXMacro(prefix: [], delimiters: [[boundary]], body: first + [stop], optionalFirst: nil)
            for _ in 0..<copies {
                try job.macroCall(inner)
                XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("alphabetXde"))
                XCTAssertEqual(job.point, stop.point)
            }
            XCTAssertNil(try job.raw())

            let cut = try prepared(body, args: [chars("X")])
            let earlier = TeXMacro(prefix: [], delimiters: [chars("X")], body: first + [stop], optionalFirst: nil)
            try cut.macroCall(earlier)
            XCTAssertEqual(try cut.scanControlName(deferBranchAt: nil).symbol, .control("alphabet"))
            XCTAssertEqual(try cut.raw()?.symbol, chars("d")[0].symbol)
        }
    }

    func testStemInExpandedListAndConditionalUsesLivePositions() throws {
        let body = Array(repeating: chars("prefix") + first + chars("rest"), count: 5).flatMap { $0 }
        let job = try prepared(body, args: [chars("X")])
        let frame = try XCTUnwrap(job.frames.last)
        XCTAssertNotNil(frame.segmentedTokens)
        let expected = (0..<frame.tokenCount).map { frame.token(at: $0) }
        job.cancellationCheckAt = job.steps + 1
        let expanded = try job.expandedListBody(use: .ordinary, balanced: false)
        XCTAssertEqual(expanded.map(\.point), expected.map(\.point))
        XCTAssertEqual(expanded.map(\.symbol), expected.map(\.symbol))

        let end = token(.control("fi"), 105)
        let condition = chars("prefix") + first + [end]
        let fast = try prepared(condition, args: [chars("X")])
        let flat = try prepared(condition, args: [chars("X")], index: false)
        for reader in [fast, flat] {
            _ = try reader.beginCondition(type: 0)
            reader.cancellationCheckAt = reader.steps + 1
            try reader.skipBranch(stopAtElse: true)
            XCTAssertTrue(reader.conditions.isEmpty)
            XCTAssertEqual(reader.point, end.point)
        }
        XCTAssertEqual(fast.cancellationCheckAt - fast.steps, flat.cancellationCheckAt - flat.steps)
        let short = try prepared(chars("a") + first + [stop], args: [chars("X")])
        XCTAssertNil(short.frames.last?.literalName)
        XCTAssertEqual(try short.scanControlName(deferBranchAt: nil).symbol, .control("aX"))
    }

    func testBoundedStemUsesTheRightParameterAndActualFrameOffset() throws {
        let second = [marker, token(.character("2", 12))]
        for length in [63, 64] {
            let name = String(repeating: "a", count: length)
            let lead = chars("other")
            var body = first + chars(name) + second + [stop]
            body += chars("two") + second + [stop]
            let job = try prepared(body, args: [lead, chars("Z")])
            let frame = try XCTUnwrap(job.frames.last)
            frame.cursor = lead.count
            XCTAssertEqual(frame.literalName, name + (length == 63 ? "Z" : ""))
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(name + "Z"))
            XCTAssertEqual(frame.literalName, "twoZ")
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("twoZ"))
        }
    }

    func testOptionalCommandWrapperLeavesLiteralOffsetsOnTheInnerBody() throws {
        let job = EngineJob(project: .memory(["main.tex": .text("")]))
        let open = token(.character("[", 12)), close = token(.character("]", 12))
        let one = token(.character("1", 12))
        let left = token(.character("{", 1)), right = token(.character("}", 2))
        var input = [open, one, close, open] + chars("fallback") + [close, left, marker, one]
        input += chars("family") + [stop, right]
        job.frames = [TeXFrame(input)]
        let macro = try job.commandBody(isLong: false)
        guard case .macro(let wrapper) = job.commandMeaning(macro, target: .control("key"), global: false),
              case .macro(let inner)? = job.state.definitions[.control("\\key")] else {
            return XCTFail("Missing optional argument wrapper or its callable implementation")
        }
        XCTAssertNil(wrapper.groupIndex)
        XCTAssertNil(wrapper.branchLiterals)
        XCTAssertNil(inner.optionalFirst)
        XCTAssertNil(inner.branchLiterals)
        for value in ["", "x", "longprefix"] {
            let argument = chars(value)
            job.frames = [TeXFrame([open] + argument + [close])]
            try job.macroCall(inner)
            XCTAssertEqual(job.frames.last?.verifiedGroups?.names[argument.count], "family")
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(value + "family"))
        }
    }

    func testExhaustedFramesKeepTheReturnChargeBeforeTheNextLiteral() throws {
        let word = "familyname"
        for indexed in [true, false] {
            let job = try prepared(chars(word) + [stop], index: indexed)
            for _ in 0..<3 { job.frames.append(TeXFrame([])) }
            let before = job.steps
            job.cancellationCheckAt = before + 5
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(word))
            XCTAssertEqual(job.steps - before, 3 + (indexed ? 1 : 2))
            XCTAssertEqual(job.cancellationCheckAt - job.steps, EngineJob.cancellationInterval + 5 - 3 - word.count - 1)
            XCTAssertEqual(job.point, stop.point)
        }
    }

    func testExhaustionCannotDiscardOptionEndOrSkipTheStepLimit() throws {
        let job = try prepared(chars("family") + [stop])
        let original = try XCTUnwrap(job.frames.last)
        let pending = TeXFrame([])
        pending.endsOptionBody = true
        job.frames.append(pending)
        XCTAssertThrowsError(try job.scanControlName(deferBranchAt: nil)) {
            XCTAssertTrue(String(describing: $0).contains("loader boundary"))
        }
        XCTAssertEqual(original.cursor, 0)
        XCTAssertFalse(pending.endsOptionBody)
        job.steps = EngineJob.baseStepLimit - 1
        XCTAssertThrowsError(try job.scanControlName(deferBranchAt: nil)) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertTrue(job.frames.last === pending)
        XCTAssertEqual(original.cursor, 0)
    }

    func testNameReadsAreBoundedAndLeaveInputPositionAndPollDistanceUnchanged() throws {
        for length in [1, 2, 3, 4, 7, 8, 17, 64, 65, 4096] {
            let word = String(repeating: "a", count: length)
            let body = chars(word) + [stop, token(.control("after"))]
            let indexed = (2...64).contains(length)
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
                let interval = EngineJob.cancellationInterval
                let runs = (length + interval - 1) / interval
                XCTAssertEqual(fast.steps - before, indexed ? 2 : runs + 2)
                XCTAssertEqual(slow.steps - ordinary, runs + 2)
                let elapsed = length + 2
                let polls = elapsed < distance ? 0 : (elapsed - distance) / interval + 1
                XCTAssertEqual(slow.execution.untilPoll, distance + polls * interval - elapsed)
                XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
            }
        }
    }

    private var first: [TeXToken] { [marker, token(.character("1", 12))] }
    private var separator: TeXToken { token(.character(";", 12), 88) }

    private func delimited(_ body: [TeXToken], _ value: [TeXToken],
                           delimiter: [TeXToken]? = nil) throws -> EngineJob {
        let job = EngineJob(project: .memory(["main.tex": .text("")]))
        let delimiter = delimiter ?? [separator]
        var macro = TeXMacro(prefix: [], delimiters: [delimiter], body: body, optionalFirst: nil)
        try macro.validateDefinition(in: job)
        job.frames = [TeXFrame(value + delimiter + [stop, token(.control("tail"))])]
        try job.macroCall(macro)
        return job
    }

    func testBracedArgumentsMatchFlatReadsAcrossSizeBoundsAndRepeatedParameters() throws {
        for length in [2, 3, 4, 16, 64, 65] {
            let word = String(repeating: "z", count: length - 2) + " :"
            let indexed = (2...64).contains(length)
            for copies in [1, 2, 5] {
                let body = Array(repeating: first, count: copies).flatMap { $0 } + [stop]
                let job = try prepared(body, args: [chars(word)])
                let frame = try XCTUnwrap(job.frames.last)
                let flat = EngineJob(project: .memory(["main.tex": .text("")]))
                flat.frames = [TeXFrame((0..<frame.tokenCount).map { frame.token(at: $0) })]
                for i in 0..<copies {
                    frame.cursor = i * length
                    XCTAssertEqual(frame.literalName, indexed ? word : nil)
                }
                frame.cursor = 0
                let before = job.steps
                for e in [job, flat] {
                    e.cancellationCheckAt = e.steps + 3
                    let name = try e.scanControlName(deferBranchAt: nil)
                    XCTAssertEqual(name.symbol, .control(String(repeating: word, count: copies)))
                    XCTAssertEqual(e.point, stop.point)
                }
                // Each proof is local to its substitution. A flat list has
                // just one continuous run and a separate terminator.
                XCTAssertEqual(job.steps - before, indexed ? copies : 2)
                XCTAssertEqual(flat.steps, 2)
                XCTAssertEqual(job.cancellationCheckAt - job.steps, flat.cancellationCheckAt - flat.steps)
                frame.balancedArguments = [:]
                frame.cursor = 0
                XCTAssertNil(frame.literalName)
            }
        }
    }

    func testBracedReadsComposeCheckedCopiesAndRejectUnknownPieces() throws {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let wrapper = TeXMacro(prefix: [], delimiters: [[]], body: first + [stop], optionalFirst: nil)
        for word in ["east", "nw", String(repeating: "q", count: 54), String(repeating: "r", count: 55)] {
            let body = [open] + chars("north") + first + chars("south") + [close]
            let job = try prepared(body, args: [chars(word)])
            try job.macroCall(wrapper)
            let result = "north" + word + "south"
            // A verified two-byte argument can also contribute to a name.
            // An oversize result still borrows only its fixed prefix.
            let verified = result.count <= 64
            XCTAssertEqual(job.frames.last?.literalName, verified ? result : "north")
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(result))
        }
        let split = EngineJob(project: .memory(["main.tex": .text("")]))
        split.frames = [TeXFrame(chars("line") + [close]), TeXFrame([open] + chars("base"))]
        try split.macroCall(wrapper)
        XCTAssertEqual(split.frames.last?.literalName, "baseline")
        XCTAssertEqual(try split.scanControlName(deferBranchAt: nil).symbol, .control("baseline"))
    }

    func testBracedArgumentsNeverCertifyLiveOrDecoratedTokens() throws {
        let raw = chars("letter")
        var protected = raw, frozen = raw, marked = raw
        protected[3].protected = true
        frozen[0].frozenRelax = true
        marked[2].alignmentRead = 4
        let nested = [token(.character("{", 1))] + raw + [token(.character("}", 2))]
        for input in [protected, frozen, marked, nested, raw + chars("é"), raw + [token(.active("!"))]] {
            let job = try prepared(first, args: [input])
            XCTAssertNil(job.frames.last?.literalName)
        }
        let alias = token(.control("late"), 71)
        let job = try prepared(first, args: [raw + [alias] + chars("next")])
        XCTAssertNil(job.frames.last?.literalName)
        job.assign(alias.symbol, .alias(.control("endcsname")), global: false)
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("letter"))
        XCTAssertEqual(job.point, alias.point)
        XCTAssertEqual(try job.raw()?.symbol, .character("n", 11))
    }

    func testBracedSourceReaderChecksTheClosingBraceAndTheFollowingToken() throws {
        let input = #" {base^^6cine}\tail"#
        let job = EngineJob(project: .memory(["main.tex": .text(input)]))
        try job.readFile("main.tex")
        let wrapper = TeXMacro(prefix: [], delimiters: [[]], body: first + [stop], optionalFirst: nil)
        try job.macroCall(wrapper)
        XCTAssertEqual(job.frames.last?.literalName, "baseline")
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("baseline"))
        let tail = try job.take("tail")
        XCTAssertEqual(tail.symbol, .control("tail"))
        XCTAssertEqual(tail.point.file, "main.tex")
    }

    func testMixedBracesForwardOnlyTheLiteralRangesOfEachOccurrence() throws {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let split = token(.control("late"), 72)
        let value = chars("power") + [split] + chars("level")
        var source = chars("before") + [open] + value
        source += [close] + chars("outside")
        for copies in [1, 2, 9] {
            let job = try prepared(source)
            let sourceFrame = try XCTUnwrap(job.frames.last)
            sourceFrame.cursor = 6
            let body = Array(repeating: first, count: copies).flatMap { $0 } + [stop]
            let wrapper = TeXMacro(prefix: [], delimiters: [[]], body: body, optionalFirst: nil)
            try job.macroCall(wrapper)
            let frame = try XCTUnwrap(job.frames.last)
            // A view retains no reference to the input stack. Replacing
            // the source must not affect this already consumed argument.
            sourceFrame.tokens = chars("other")
            for i in (0..<copies).reversed() {
                frame.cursor = i * value.count + 6
                XCTAssertEqual(frame.literalName, "level")
                frame.cursor = i * value.count + 5
                XCTAssertNil(frame.literalName)
                frame.cursor = i * value.count
                XCTAssertEqual(frame.literalName, "power")
            }
            frame.cursor = value.count * copies
            XCTAssertNil(frame.literalName)
            frame.cursor = 0
            job.assign(split.symbol, .alias(.control("endcsname")), global: false)
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("power"))
            XCTAssertEqual(job.point, split.point)
            frame.balancedArguments = [:]
            XCTAssertNil(frame.literalName)
        }
    }

    func testNestedMixedGroupRebasesTheViewAfterTheCallingFrameEnds() throws {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let inner = chars("north") + [stop] + chars("south")
        let value = [open, open] + inner + [close, close] + chars("outside")
        let job = try prepared(value)
        let identity = TeXMacro(prefix: [], delimiters: [[]], body: first, optionalFirst: nil)
        // The opening brace comes from the caller below an exhausted frame.
        job.frames.append(TeXFrame([]))
        try job.macroCall(identity)
        try job.macroCall(identity)
        let frame = try XCTUnwrap(job.frames.last)
        XCTAssertEqual(frame.literalName, "north")
        let before = job.steps
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("north"))
        XCTAssertEqual(job.steps - before, 1)
        XCTAssertEqual(frame.literalName, "south")
        frame.tokens = chars("east")
        frame.cursor = 0
        XCTAssertNil(frame.literalName)
    }

    func testMixedGroupCannotImportRangesFromOtherFrames() throws {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let source = [open] + chars("prefix") + [stop, close] + chars("outside")
        let job = try prepared(source)
        let proof = try XCTUnwrap(job.frames.last?.verifiedGroups)
        // Consume the close from a different frame. A mixed argument
        // cannot use the first frame as a certificate for the whole range.
        let partial = TeXFrame(Array(source.prefix(8)))
        partial.verifiedGroups = BoundMacroGroups(lengths: [:], names: proof.names, paragraphFree: true, markerFree: false)
        job.frames = [TeXFrame([close]), partial]
        let identity = TeXMacro(prefix: [], delimiters: [[]], body: first, optionalFirst: nil)
        try job.macroCall(identity)
        XCTAssertNil(job.frames.last?.literalName)
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("prefix"))
    }

    func testSplitGroupOnlyCertifiesTheMaterialActuallyCopied() throws {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let body = [open] + chars("northsouth") + [close]
        let job = try prepared(body)
        let frame = TeXFrame(TeXTokenSegments([body[..<6], body[6...]]))
        frame.verifiedGroups = try XCTUnwrap(job.frames.last?.verifiedGroups)
        job.frames = [frame]
        let wrapper = TeXMacro(prefix: [], delimiters: [[]], body: first + [stop], optionalFirst: nil)
        try job.macroCall(wrapper)
        XCTAssertNil(job.frames.last?.literalName)
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("northsouth"))
    }

    func testOneReadNameSuffixMatchesFlatInputForDefinitionsAndEachOccurrence() throws {
        for length in [2, 3, 7, 64, 65] {
            let word = "x" + String(repeating: "a", count: length - 1)
            let name = chars(word)
            let expected: String? = (3...64).contains(length) ? String(word.dropFirst()) : nil
            let plain = try prepared(name + [stop])
            let braced = try prepared(first + [stop] + first + [stop], args: [name])
            let separated = try delimited(first + [stop] + first + [stop], name)
            for job in [plain, braced, separated] {
                let frame = try XCTUnwrap(job.frames.last)
                for index in (0..<(job === plain ? 1 : 2)).reversed() {
                    let offset = index * (length + 1)
                    frame.cursor = offset
                    XCTAssertEqual(try job.take("prefix").symbol, name[0].symbol)
                    XCTAssertEqual(frame.literalName, expected)
                    let before = job.steps
                    XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(String(word.dropFirst())))
                    XCTAssertEqual(job.steps - before, expected == nil ? 2 : 1)
                    XCTAssertEqual(job.point, stop.point)
                    XCTAssertEqual(frame.cursor, offset + length + 1)
                }
                frame.tokens = [separator] + name + [stop]
                frame.cursor = 1
                XCTAssertNil(frame.literalName)
            }
        }
    }

    func testInteriorSuffixAfterRepeatedDelimitersRespectsOffsetsAndRewinds() throws {
        let name = chars("ab:middle:end")
        let sep = [token(.character(":", 12))]
        let body = first + [stop] + first + [stop]
        for job in [try prepared(name + [stop]), try prepared(body, args: [name]), try delimited(body, name)] {
            let frame = try XCTUnwrap(job.frames.last)
            let count = frame.tokenCount / (name.count + 1)
            for i in (0..<count).reversed() {
                let start = i * (name.count + 1)
                frame.cursor = start
                XCTAssertEqual(try job.delimitedArgument(sep, allowParagraph: false).map(\.symbol), chars("ab").map(\.symbol))
                XCTAssertEqual(frame.literalName, "middle:end")
                let before = job.steps
                let middle = try job.delimitedArgument(sep, allowParagraph: false)
                XCTAssertEqual(middle.map(\.point), name[3..<9].map(\.point))
                XCTAssertEqual(job.steps - before, 2)
                XCTAssertEqual(frame.literalName, "end")
                XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("end"))
                XCTAssertEqual(job.point, stop.point)
                frame.cursor = start + name.count - 1
                XCTAssertNil(frame.literalName)
                frame.cursor = start + 5
                XCTAssertEqual(frame.literalName, "ddle:end")
            }
        }
    }

    func testInteriorOffsetNeverCrossesAnUnverifiedArgumentOrActiveToken() throws {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let marker = token(.active("~"), 94)
        let value = chars("skip:") + [marker] + chars("tail")
        let job = try prepared(first + [stop], args: [value])
        let frame = try XCTUnwrap(job.frames.last)
        frame.cursor = 5
        job.assign(marker.symbol, .alias(.control("endcsname")), global: false)
        XCTAssertNil(frame.literalName)
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(""))
        XCTAssertEqual(job.point, marker.point)
        let full = [open] + chars("abcdefg") + [close]
        let origin = try prepared(full)
        let outer = try XCTUnwrap(origin.frames.last)
        let groups = try XCTUnwrap(outer.verifiedGroups)
        XCTAssertEqual(groups.nameFragment(at: 4, from: 1, to: 8), "defg")
        XCTAssertNil(groups.nameFragment(at: 4, from: 1, to: 7))
        XCTAssertNil(groups.nameFragment(at: 4, from: 2, to: 8))
        XCTAssertNil(groups.nameFragment(at: 7, from: 1, to: 8))
    }

    func testSuffixJumpInSkippedBranchStillReadsTheLiveTerminator() throws {
        let end = token(.control("late"), 98)
        for terminator in ["fi", "else"] {
            let job = try prepared(chars("xrest") + [end, stop])
            let frame = try XCTUnwrap(job.frames.last)
            XCTAssertEqual(try job.take("first").symbol, .character("x", 11))
            XCTAssertEqual(frame.literalName, "rest")
            job.assign(end.symbol, .alias(.control(terminator)), global: false)
            _ = try job.beginCondition(type: 0)
            let before = job.steps
            try job.skipBranch(stopAtElse: true)
            XCTAssertEqual(job.steps - before, 2)
            XCTAssertEqual(job.point, end.point)
            XCTAssertEqual(job.conditions.isEmpty, terminator == "fi")
            XCTAssertEqual(try job.take("tail").symbol, stop.symbol)
        }
    }

    func testForwardedViewCanEndExactlyAtTheNameButCannotTruncateIt() throws {
        let contents = [token(.control("head"))] + chars("xrest")
        let original = try prepared(contents + [stop])
        let source = try XCTUnwrap(original.frames.last)
        for count in [contents.count, contents.count - 1] {
            let value = Array(contents.prefix(count))
            let frame = TeXFrame(value + [stop])
            let view = try XCTUnwrap(source.literalView(start: 0, count: count))
            frame.balancedArguments = [0: BalancedMacroArgument(tokens: value, parameter: 1, paragraphFree: true)]
            frame.bindArgumentLiterals(CapturedArgumentLiterals(views: [1: view]))
            frame.cursor = 2
            XCTAssertEqual(frame.literalName, count == contents.count ? "rest" : nil)
            let job = EngineJob(project: .memory(["main.tex": .text("")]))
            job.frames = [frame]
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol,
                           .control(count == contents.count ? "rest" : "res"))
            XCTAssertEqual(job.point, stop.point)
        }
    }

    func testSuffixInForwardedGroupStopsBeforeDelimiterAndLiveControl() throws {
        let head = token(.control("relax"))
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let body = [open, head] + chars("xab:cd") + [stop, close]
        let job = try prepared(body)
        let copy = TeXMacro(prefix: [], delimiters: [[]], body: first + first, optionalFirst: nil)
        try job.macroCall(copy)
        let frame = try XCTUnwrap(job.frames.last)
        for position in [8, 0] {
            frame.cursor = position
            XCTAssertEqual(try job.take("head").symbol, head.symbol)
            XCTAssertEqual(try job.take("prefix").symbol, .character("x", 11))
            XCTAssertEqual(frame.literalName, "ab:cd")
            let before = job.steps
            let arg = try job.delimitedArgument([token(.character(":", 12))], allowParagraph: false)
            XCTAssertEqual(arg.map(\.symbol), chars("ab").map(\.symbol))
            XCTAssertEqual(job.steps - before, 2)
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("cd"))
            XCTAssertEqual(job.point, stop.point)
        }
    }

    func testTwoBytePrefixDoesNotConsumePotentialDelimiterAcrossFrames() throws {
        let colon = token(.character(":", 12)), other = token(.character(":", 11))
        for maybe in [colon, other] {
            let head = chars("xab") + [maybe]
            let job = try prepared(head)
            let frame = try XCTUnwrap(job.frames.last)
            frame.cursor = 1
            job.frames = [TeXFrame([separator, colon, separator, stop]), frame]
            let value = try job.delimitedArgument([colon, separator], allowParagraph: false)
            let expected = chars("ab") + (maybe.symbol == colon.symbol ? [] : [other, separator])
            XCTAssertEqual(value.map(\.symbol), expected.map(\.symbol))
            XCTAssertEqual(try job.take("next").symbol, maybe.symbol == colon.symbol ? colon.symbol : stop.symbol)
        }
    }

    func testForwardedInteriorLiteralStopsAtTheActualDelimiter() throws {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let head = token(.control("relax"))
        let body = [open, head] + chars("north:south") + [stop, close]
        let identity = TeXMacro(prefix: [], delimiters: [[]], body: first, optionalFirst: nil)
        for matchColon in [true, false] {
            let job = try prepared(body)
            try job.macroCall(identity)
            XCTAssertEqual(try job.take("first").symbol, head.symbol)
            XCTAssertEqual(job.frames.last?.literalName, "north:south")
            let delimiter = matchColon ? [token(.character(":", 12))] : [stop]
            let found = try job.delimitedArgument(delimiter, allowParagraph: false)
            let expected = matchColon ? "north" : "north:south"
            XCTAssertEqual(found.map(\.symbol), chars(expected).map(\.symbol))
            if matchColon {
                XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("south"))
            }
        }
    }

    func testForwardedInteriorLiteralCannotHideAnAliasOfFi() throws {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        let end = token(.control("late"), 98)
        var body = [open, token(.control("relax"))] + chars("prefix")
        body += [end] + chars("suffix") + [close]
        let job = try prepared(body)
        let identity = TeXMacro(prefix: [], delimiters: [[]], body: first, optionalFirst: nil)
        try job.macroCall(identity)
        job.assign(end.symbol, .alias(.control("fi")), global: false)
        _ = try job.beginCondition(type: 0)
        try job.skipBranch(stopAtElse: true)
        XCTAssertTrue(job.conditions.isEmpty)
        XCTAssertEqual(job.point, end.point)
        XCTAssertEqual(job.frames.last?.literalName, "suffix")
        XCTAssertEqual(try job.take("tail").symbol, .character("s", 11))
    }

    func testShortBracedArgumentRejectsParagraphAtItsOriginalPosition() throws {
        let paragraph = token(.control("par"), 77)
        let input = [token(.character("{", 1))] + chars("prefix") + [paragraph, token(.character("}", 2))]
        let job = EngineJob(project: .memory(["main.tex": .text("")]))
        let frame = TeXFrame(input)
        job.frames = [frame]
        let wrapper = TeXMacro(prefix: [], delimiters: [[]], body: first, optionalFirst: nil)
        XCTAssertThrowsError(try job.macroCall(wrapper)) {
            XCTAssertTrue(String(describing: $0).contains("Paragraph ended before a non-long macro argument"))
        }
        XCTAssertEqual(job.point, paragraph.point)
        XCTAssertEqual(job.restrictedScanDepth, 0)
        XCTAssertTrue(frame.argumentNames.isEmpty)
        XCTAssertTrue(job.frames.last === frame)
        XCTAssertEqual(try job.take("tail").symbol.category, 2)
    }

    func testBracedArgumentCannotCaptureAnAlignmentTerminator() throws {
        var end = token(.control("cr"), 88)
        end.alignmentEnd = true
        XCTAssertThrowsError(try prepared(first, args: [chars("prefix") + [end]])) {
            XCTAssertTrue(String(describing: $0).contains("Forbidden alignment template end while scanning"))
        }
    }

    func testDelimitedNamesFollowBorrowedCopiedAndRepeatedArguments() throws {
        for length in [2, 3, 4, 7, 15, 16, 32, 64, 65] {
            let word = String(repeating: "a", count: length - 2) + ":@"
            for copies in [1, 2, 5] {
                let body = Array(repeating: first, count: copies).flatMap { $0 } + [stop]
                let job = try delimited(body, chars(word))
                let frame = try XCTUnwrap(job.frames.last)
                let indexed = (2...64).contains(length)
                let flat = EngineJob(project: .memory(["main.tex": .text("")]))
                let tokens = (0..<frame.tokenCount).map { frame.token(at: $0) }
                flat.frames = [TeXFrame(tokens)]
                for i in 0..<copies {
                    frame.cursor = i * length
                    XCTAssertEqual(frame.literalName, indexed ? word : nil)
                }
                frame.cursor = 0
                for e in [job, flat] { e.cancellationCheckAt = e.steps + 4 }
                let before = job.steps
                let name = try job.scanControlName(deferBranchAt: nil)
                XCTAssertEqual(name.symbol, .control(String(repeating: word, count: copies)))
                XCTAssertEqual(try flat.scanControlName(deferBranchAt: nil).symbol, name.symbol)
                XCTAssertEqual(job.point, flat.point)
                XCTAssertEqual(job.steps - before, indexed ? copies : 2)
                XCTAssertEqual(flat.steps, 2)
                XCTAssertEqual(job.cancellationCheckAt - job.steps, flat.cancellationCheckAt - flat.steps)
                frame.tokens = chars("stale") + [stop]
                frame.cursor = 0
                XCTAssertNil(frame.literalName)
            }
        }
    }

    func testDelimitedNameNeverOutlivesItsProof() throws {
        let ordinary = chars("letter")
        var flagged = ordinary
        flagged[3].protected = true
        var frozen = ordinary
        frozen[1].frozenRelax = true
        var marked = ordinary
        marked[2].alignmentRead = 55
        let group = [token(.character("{", 1))] + ordinary + [token(.character("}", 2))]
        for arg in [flagged, frozen, marked, group, ordinary + [token(.control("relax"))],
                    ordinary + chars("é"), ordinary + [token(.active("!"))]] {
            let job = try delimited(first, arg)
            XCTAssertNil(job.frames.last?.literalName)
        }
        let two = try delimited(first, ordinary, delimiter: [separator, separator])
        XCTAssertNil(two.frames.last?.literalName)
        let direct = try delimited(first, ordinary)
        XCTAssertEqual(direct.frames.last?.literalName, "letter")
        direct.frames.last?.balancedArguments = [:]
        XCTAssertNil(direct.frames.last?.literalName)
        let discarded = try delimited([], ordinary)
        XCTAssertEqual(discarded.frames.count, 1)
        XCTAssertTrue(discarded.frames[0].argumentNames.isEmpty)
        XCTAssertEqual(try discarded.raw()?.symbol, stop.symbol)
    }

    func testCertifiedNameStillMatchesDelimitersByCategoryAndSkipsOnlyLetters() throws {
        let name = chars("word") + [token(.character("a", 12))] + chars("tail")
        let job = try delimited(first + [token(.character("a", 11)), stop], name)
        XCTAssertEqual(job.frames.last?.literalName, "wordatail")
        let found = try job.delimitedArgument([token(.character("a", 11))], allowParagraph: false)
        XCTAssertEqual(found.map(\.symbol), Array(name.prefix(6)).map(\.symbol))
        XCTAssertEqual(try job.raw()?.symbol, .character("i", 11))
        let fast = try delimited(first + [token(.control("fi"), 77), stop], chars("word"))
        _ = try fast.beginCondition(type: 0)
        let before = fast.steps
        try fast.skipBranch(stopAtElse: true)
        XCTAssertEqual(fast.steps - before, 2)
        XCTAssertEqual(fast.point.column, 77)
        XCTAssertEqual(try fast.raw()?.symbol, stop.symbol)
    }

    func testSpellingsFollowParameterNumbersWithOptionalOrDelimitedFirstArgument() throws {
        let second = [marker, token(.character("2", 12))]
        let left = chars("west"), right = chars("east")
        for fallback in [false, true] {
            let job = EngineJob(project: .memory(["main.tex": .text("")]))
            var macro = TeXMacro(prefix: [], delimiters: [fallback ? [] : [separator], [separator]],
                                 body: second + first + second + [stop], optionalFirst: fallback ? left : nil)
            try macro.validateDefinition(in: job)
            let input = (fallback ? [] : left + [separator]) + right + [separator]
            job.frames = [TeXFrame(input)]
            try job.macroCall(macro)
            let frame = try XCTUnwrap(job.frames.last)
            XCTAssertEqual(frame.literalName, "east")
            frame.cursor = right.count
            XCTAssertEqual(frame.literalName, fallback ? nil : "west")
            frame.cursor = 0
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("eastwesteast"))
        }
    }

    func testNestedNameBoundAndDiscontinuousCopies() throws {
        var macro = TeXMacro(prefix: [], delimiters: [[separator]], body: first + [stop], optionalFirst: nil)
        for length in [63, 64] {
            let word = String(repeating: "x", count: length)
            let job = try delimited(chars("@") + first + [separator], chars(word))
            try macro.validateDefinition(in: job)
            let before = job.steps
            try job.macroCall(macro)
            // One literal run across the prefix and substitution, then the separator.
            XCTAssertEqual(job.steps - before, 2)
            XCTAssertEqual(job.frames.last?.literalName, length == 63 ? "@" + word : nil)
            XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("@" + word))
        }
        let body = chars("northsuffix") + [separator]
        let job = try prepared(body)
        let split = TeXFrame(TeXTokenSegments([body[..<6], body[6...]]))
        split.verifiedGroups = try XCTUnwrap(job.frames.last?.verifiedGroups)
        job.frames = [split]
        try job.macroCall(macro)
        XCTAssertNil(job.frames.last?.literalName)
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("northsuffix"))
    }

    func testNestedDelimiterCanCaptureTheVerifiedPrefixOnly() throws {
        let colon = token(.character(":", 12))
        let job = try delimited(first + [stop], chars("prefix:suffix"))
        var macro = TeXMacro(prefix: [], delimiters: [[colon]], body: first + [stop], optionalFirst: nil)
        try macro.validateDefinition(in: job)
        try job.macroCall(macro)
        XCTAssertEqual(job.frames.last?.literalName, "prefix")
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("prefix"))
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control("suffix"))
    }

    func testNestedNameCertificationUsesTheCompleteTokenSequence() throws {
        let source = #"""
        \def\outer#1;{\inner#1;\csname #1\endcsname}
        \def\inner#1;{\csname #1\endcsname\discard othr;}
        \def\discard#1;{}
        \def\name{\typeout{NAME}}
        \def\othr{\typeout{OTHER}}
        \def\fixed{\outer name;}
        \fixed\outer othr;
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages, ["NAME", "NAME", "OTHER", "OTHER"])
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
            let middle = " with space" + (str.utf8.count == 1 ? str : "")
            XCTAssertEqual(names, [str.count: "name:", str.count + 12: middle, 2 * str.count + 23: "Tail"])
            let value = try job.scanControlName(deferBranchAt: nil)
            XCTAssertEqual(value.symbol, .control(str + "name:suffix# with space" + str + "Tail"))
            let slow = try prepared(body, args: arguments, index: false)
            XCTAssertEqual(try slow.scanControlName(deferBranchAt: nil).symbol, value.symbol)
            XCTAssertEqual(job.point, slow.point)
            XCTAssertEqual(job.expansion.allocated, slow.expansion.allocated)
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
        let names = try XCTUnwrap(many.frames.last?.verifiedGroups?.names)
        XCTAssertEqual(names.count, 64)
        XCTAssertEqual(names[0], "part")
        XCTAssertEqual(names[63 * 5], "part")
        XCTAssertNil(names[64 * 5])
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
                let slow = EngineJob(project: .memory(["main.tex": .text("")]))
                let flat = EngineJob(project: .memory(["main.tex": .text("")]))
                let frame = try XCTUnwrap(fast.frames.last)
                let tokens = (0..<frame.tokenCount).map { frame.token(at: $0) }
                flat.frames = [TeXFrame(tokens)]
                // A flat list now also has a fast path. Force a scalar
                // reference by marking inert characters as protected:
                // their symbol, category and delimiter identity stay intact.
                slow.frames = [TeXFrame(tokens.map { token in
                    var copy = token
                    if copy.indexableASCII != nil { copy.protected = true }
                    return copy
                })]
                flat.cancellationCheckAt = distance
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
                let unindexed = try flat.delimitedArgument(delimiter, allowParagraph: false)
                XCTAssertEqual(unindexed.map(\.symbol), expected.map(\.symbol))
                XCTAssertEqual(unindexed.map(\.point), expected.map(\.point))
                XCTAssertEqual(flat.point, slow.point)
                XCTAssertEqual(flat.frames.last?.cursor, slow.frames.last?.cursor)
                XCTAssertEqual(flat.execution.untilPoll, slow.execution.untilPoll)
                XCTAssertLessThan(flat.steps, slow.steps - ordinary, "prefix length \(prefix.count)")
                XCTAssertLessThan(fast.steps - before, slow.steps - ordinary, "prefix length \(prefix.count)")
                let next = try slow.take("tail").symbol
                XCTAssertEqual(try flat.take("tail").symbol, next)
                XCTAssertEqual(try fast.take("tail").symbol, next)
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
