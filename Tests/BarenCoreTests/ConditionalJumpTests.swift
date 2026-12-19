import Foundation
import XCTest
@testable import BarenCore

final class ConditionalJumpTests: XCTestCase {
    private func job() -> EngineJob {
        EngineJob(project: .memory(["main.tex": .text("")]))
    }

    private func token(_ symbol: TeXSymbol, _ column: Int = 1) -> TeXToken {
        TeXToken(symbol: symbol, point: SourcePoint(file: "skip.tex", line: 7, column: column))
    }

    private var other: [TeXToken] { Array(repeating: token(.control("relax")), count: 6) }
    private var end: TeXToken { token(.control("fi"), 80) }
    private var split: TeXToken { token(.control("else"), 40) }
    private var marker: TeXToken { token(.character("#", 6)) }
    private var first: [TeXToken] { [marker, token(.character("1", 12))] }

    private func definition(_ body: [TeXToken], in engine: EngineJob, parameter: Bool = false) throws -> TeXMacro {
        var macro = TeXMacro(prefix: [], delimiters: parameter ? [[]] : [], body: body, optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        return macro
    }

    private func start(_ macro: TeXMacro, in engine: EngineJob, argument: [TeXToken]? = nil) throws {
        var input: [TeXToken] = []
        if let argument { input = [token(.character("{", 1))] + argument + [token(.character("}", 2))] }
        engine.frames = [TeXFrame(input)]
        engine.conditions.removeAll()
        try engine.macroCall(macro)
        _ = try engine.beginCondition(type: 0)
    }

    @discardableResult
    private func skip(_ engine: EngineJob, stopAtElse: Bool = true, branches: Int64 = 0) throws -> Int {
        let before = engine.steps
        try engine.skipBranch(stopAtElse: stopAtElse, branchesToSkip: branches)
        return engine.steps - before
    }

    private func startFontPickup(_ engine: EngineJob) {
        let request = NFSSBodyFontRequest(key: "T1/ptm/m/n/10", fields: ["T1", "ptm", "m", "n"],
                                          sizeText: "10", sizeSP: 655_360)
        engine.nfssBodyAcquisition = NFSSBodyAcquisition(request: request, outerDepth: 0,
            fontNameMeaning: .alias(.control("relax")), conditionState: [], stage: .pickup)
    }

    func testFontPickupSkipsNeedAnIndependentScanAndKeepTheTerminator() throws {
        let engine = job()
        let fixed = try definition(other + [split, end], in: engine)
        for acquiring in [false, true] {
            if acquiring { startFontPickup(engine) }
            for cost in [7, acquiring ? 2 : 1] {
                try start(fixed, in: engine)
                XCTAssertEqual(try skip(engine), cost)
                XCTAssertEqual(engine.point, split.point)
                XCTAssertEqual(engine.conditions.count, 1)
                XCTAssertEqual(engine.frames.last?.cursor, 7)
            }
        }
        XCTAssertEqual(engine.branchJumps.count, 2)
    }

    func testPickupCannotSkipHiddenOrReboundContinuationTokens() throws {
        for name in ["baren@nfssbodyloaded", "baren@nfssbodyselected"] {
            let engine = job()
            let continuation = token(.control(name), 12)
            let hidden = try definition(other + [continuation, split, end], in: engine)
            try start(hidden, in: engine)
            XCTAssertEqual(try skip(engine), 8)
            startFontPickup(engine)
            try start(hidden, in: engine)
            XCTAssertThrowsError(try skip(engine)) {
                XCTAssertTrue(String(describing: $0).contains("Inspecting an NFSS"), "\($0)")
            }
            for symbol in [TeXSymbol.control("alias"), .active("!")] {
                let alias = token(symbol, 16)
                let body = try definition(other + [alias, split, end], in: engine)
                engine.assign(symbol, .alias(.control("relax")), global: false)
                for cost in [8, 2] {
                    try start(body, in: engine)
                    XCTAssertEqual(try skip(engine), cost)
                }
                engine.assign(symbol, .alias(continuation.symbol), global: false)
                try start(body, in: engine)
                XCTAssertThrowsError(try skip(engine)) {
                    XCTAssertTrue(String(describing: $0).contains("Inspecting an NFSS"), "\($0)")
                }
                XCTAssertEqual(engine.point, alias.point)
            }
        }
    }

    func testFontPickupReadsOnlyVerifiedLiteralNamesAndExpansionSpansInBulk() throws {
        let engine = job()
        let letters = "family".enumerated().map { token(.character($0.element.unicodeScalars.first!, 11), 10 + $0.offset) }
        let terminator = token(.control("endcsname"), 33)
        let hidden = token(.control("baren@nfssbodyselected"), 34)
        startFontPickup(engine)
        let name = try definition(letters + [terminator, hidden], in: engine)
        try start(name, in: engine)
        let before = engine.steps
        XCTAssertEqual(try engine.scanControlName(deferBranchAt: nil).symbol, .control("family"))
        XCTAssertEqual(engine.steps - before, 1)
        XCTAssertEqual(engine.point, terminator.point)
        XCTAssertThrowsError(try engine.raw())
        XCTAssertEqual(engine.point, hidden.point)
        let body = try definition(letters + [hidden], in: engine)
        try start(body, in: engine)
        let at = engine.steps
        XCTAssertThrowsError(try engine.expandedListBody(use: .ordinary, balanced: false))
        XCTAssertEqual(engine.steps - at, 2)
        XCTAssertEqual(engine.point, hidden.point)
    }

    func testPickupDoesNotTreatAReboundContinuationArgumentAsAnOrdinaryControl() throws {
        for name in ["baren@nfssbodyloaded", "baren@nfssbodyselected"] {
            let engine = job()
            let hidden = token(.control(name), 53)
            engine.assign(hidden.symbol, .alias(.control("relax")), global: false)
            let macro = try definition(other + first + other + [end], in: engine, parameter: true)
            for cost in [14, 2] {
                try start(macro, in: engine, argument: [token(.control("relax"))])
                startFontPickup(engine)
                XCTAssertEqual(try skip(engine), cost)
                engine.nfssBodyAcquisition = nil
            }
            // The argument itself can be read before acquisition begins.
            // Its name, even with an inert meaning, forbids the cached jump.
            try start(macro, in: engine, argument: [hidden])
            startFontPickup(engine)
            XCTAssertThrowsError(try skip(engine)) {
                XCTAssertTrue(String(describing: $0).contains("Inspecting an NFSS"), "\($0)")
            }
            XCTAssertEqual(engine.point, hidden.point)
        }
    }

    func testLongLiteralPickupStopsAtTheCallerContinuation() throws {
        let engine = job()
        let hidden = token(.control("baren@nfssbodyselected"), 12)
        let macro = try definition(Array(repeating: token(.character("a", 11)), count: 130), in: engine)
        XCTAssertTrue(macro.hasLongLiteralBody)
        startFontPickup(engine)
        engine.frames = [TeXFrame([hidden])]
        try engine.macroCall(macro)
        let before = engine.steps
        XCTAssertThrowsError(try engine.expandedListBody(use: .ordinary, balanced: false)) {
            XCTAssertTrue(String(describing: $0).contains("Inspecting an NFSS"), "\($0)")
        }
        XCTAssertEqual(engine.steps - before, 4) // 64 + 64 + 2, return to the caller token
        XCTAssertEqual(engine.point, hidden.point)
    }

    func testOnlyASecondScanCanJumpAndItChecksTheTerminator() throws {
        let engine = job()
        let inside = [token(.control("ifx")), split, end]
        let macro = try definition(other + inside + [split, end], in: engine)
        for (stop, cost) in [(true, 10), (true, 1), (false, 11), (false, 1)] {
            try start(macro, in: engine)
            engine.cancellationCheckAt = engine.steps + 3
            XCTAssertEqual(try skip(engine, stopAtElse: stop), cost)
            XCTAssertEqual(engine.cancellationCheckAt - engine.steps, EngineJob.cancellationInterval + 3 - (stop ? 10 : 11))
            XCTAssertEqual(engine.point, stop ? split.point : end.point)
            XCTAssertEqual(engine.conditions.count, stop ? 1 : 0)
            XCTAssertEqual(engine.frames.last?.cursor, stop ? 10 : 11)
        }
    }

    func testOnlyRepeatedRunsWithTwoOrMoreInteriorTokensCanJump() throws {
        for n in 0...4 {
            for boundary in [split, end] {
                let engine = job()
                let body = Array(other.prefix(n)) + [boundary] + other + [end]
                let macro = try definition(body, in: engine)
                for no in 0...1 {
                    try start(macro, in: engine)
                    let before = engine.steps
                    engine.cancellationCheckAt = before + 2
                    let expected = n >= 2 && no == 1 ? 1 : n + 1
                    XCTAssertEqual(try skip(engine), expected)
                    XCTAssertEqual(engine.branchJumps.count, n >= 2 ? 1 : 0)
                    // A hit advances n interior tokens plus one live terminator.
                    // The next cancellation poll stays at the original distance.
                    let remaining = n == 0 ? 1 : EngineJob.cancellationInterval + 1 - n
                    XCTAssertEqual(engine.cancellationCheckAt - engine.steps, remaining)
                    XCTAssertEqual(engine.point, boundary.point)
                    XCTAssertEqual(engine.frames.last?.cursor, n + 1)
                    XCTAssertEqual(engine.conditions.count, boundary.symbol == end.symbol ? 0 : 1)
                    XCTAssertEqual(try engine.raw()?.symbol, .control("relax"))
                }
            }
        }
    }

    func testShortSkipRejectsAChangedFirstMeaningAndKeepsTheTail() throws {
        let engine = job()
        let target = token(.control("change"), 18)
        let macro = try definition([target, other[0], end] + other, in: engine)
        for cost in [3, 1] {
            try start(macro, in: engine)
            XCTAssertEqual(try skip(engine), cost)
            XCTAssertEqual(engine.point, end.point)
        }
        engine.assign(target.symbol, .alias(.control("fi")), global: false)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 1)
        XCTAssertEqual(engine.point, target.point)
        XCTAssertEqual(try engine.raw()?.symbol, .control("relax"))
        XCTAssertEqual(try engine.raw()?.symbol, end.symbol)
    }

    func testChangingAliasRoleInvalidatesSkipsEvenInSavedGroups() throws {
        let engine = job()
        let active = TeXSymbol.active("~")
        let close = token(active, 12)
        let macro = try definition(other + [close, split, end, end], in: engine)
        engine.assign(active, .alias(.control("iftrue")), global: false)
        for cost in [10, 1] {
            try start(macro, in: engine)
            XCTAssertEqual(try skip(engine), cost)
            XCTAssertTrue(engine.conditions.isEmpty)
            engine.assign(active, .alias(.control("iffalse")), global: false)
            engine.assign(.control("unused"), .characterConstant(1), global: false)
        }
        engine.saved.append(engine.state)
        engine.assign(active, .alias(.control("fi")), global: true)
        engine.state = try XCTUnwrap(engine.saved.popLast())
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        XCTAssertEqual(engine.point, close.point)
        XCTAssertEqual(try engine.raw()?.symbol, split.symbol)

        engine.state.definitions.removeValue(forKey: active)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 8)
        XCTAssertEqual(engine.point, split.point)
        XCTAssertEqual(engine.conditions.count, 1)
    }

    func testLocalShadowAndBodyOrFrameChangesDiscardStaleSpans() throws {
        let engine = job()
        var macro = try definition(other + [split, end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        let saved = engine.state
        engine.assign(.control("relax"), .alias(.control("fi")), global: false)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 1)
        engine.state = saved
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 1)
        try start(macro, in: engine)
        let frame = try XCTUnwrap(engine.frames.last)
        frame.tokens = [end] + other + [end]
        XCTAssertNil(frame.conditionalEdges)
        XCTAssertEqual(try skip(engine), 1)
        try macro.editBody(in: engine) { $0[1] = self.end }
        XCTAssertNil(macro.conditionalEdges)
        try macro.validateDefinition(in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 2)
        XCTAssertEqual(engine.frames.last?.cursor, 2)
        XCTAssertTrue(engine.conditions.isEmpty)
    }

    private func letters(_ count: Int, _ character: Unicode.Scalar = "a") -> [TeXToken] {
        (0..<count).map { token(.character(character, 11), 101 + $0) }
    }

    private func invoke(_ macro: TeXMacro, in engine: EngineJob, values: [[TeXToken]]) throws -> TeXFrame {
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        engine.frames = [TeXFrame(values.flatMap { [open] + $0 + [close] })]
        engine.conditions.removeAll()
        try engine.macroCall(macro)
        _ = try engine.beginCondition(type: 0)
        return try XCTUnwrap(engine.frames.last)
    }

    func testBoundLiteralParametersAllowSpansAcrossShortEdgesAndRepeatedUses() throws {
        let engine = job()
        let prefix = Array(other.prefix(2))
        let body = prefix + first + [token(.control("relax"))] + first + [split, end]
        let macro = try definition(body, in: engine, parameter: true)
        for width in [1, 2, 17, 64] {
            let before = engine.branchJumps.count
            for c: Unicode.Scalar in ["a", "y"] {
                let frame = try invoke(macro, in: engine, values: [letters(width, c)])
                XCTAssertEqual(frame.conditionalArgumentWidths, UInt64(width))
                engine.cancellationCheckAt = engine.steps + 3
                let cost = try skip(engine)
                if c == "a" { XCTAssertGreaterThan(cost, 2) } else { XCTAssertEqual(cost, 1) }
                XCTAssertEqual(frame.cursor, 4 + 2 * width)
                XCTAssertEqual(engine.point, split.point)
                XCTAssertEqual(engine.cancellationCheckAt - engine.steps, EngineJob.cancellationInterval + 3 - frame.cursor)
                XCTAssertEqual(try engine.raw()?.point, end.point)
            }
            XCTAssertEqual(engine.branchJumps.count, before + 1)
        }
    }

    func testSameTotalWidthDoesNotMoveAnElseToAnotherArgument() throws {
        let engine = job()
        try checkSameWidth(engine, doubled: false)
        try checkSameWidth(job(), doubled: true)
    }

    private func checkSameWidth(_ engine: EngineJob, doubled: Bool) throws {
        let second = [marker, token(.character("2", 12))]
        let prefix = Array(other.prefix(doubled ? 2 : 3))
        let boundary = doubled ? [marker, marker, split] : [split]
        let body = prefix + first + boundary + second + [end]
        var macro = TeXMacro(prefix: [], delimiters: [[], []], body: body, optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        for pass in 0...1 {
            for i in [1, 3] {
                let frame = try invoke(macro, in: engine, values: [letters(i), letters(4 - i)])
                XCTAssertEqual(frame.conditionalArgumentWidths, UInt64(i + (4 - i) * 128))
                let cost = try skip(engine)
                if pass == 0 { XCTAssertGreaterThan(cost, 2) } else { XCTAssertEqual(cost, 1) }
                XCTAssertEqual(frame.cursor, i + 4)
                XCTAssertEqual(engine.point, split.point)
                XCTAssertEqual(engine.conditions.count, 1)
            }
        }
        XCTAssertEqual(engine.branchJumps.count, 2)
    }

    func testActiveAndControlAliasesCannotUseAWarmEntryOfTheSameWidth() throws {
        let engine = job()
        let active = TeXSymbol.active("!")
        let alias = TeXSymbol.control("Finish")
        for s in [active, alias] { engine.assign(s, .alias(.control("fi")), global: false) }
        let macro = try definition(other + first + [split, end], in: engine, parameter: true)
        for size in 2...3 {
            for _ in 0...1 {
                try start(macro, in: engine, argument: letters(size))
                try skip(engine)
                XCTAssertEqual(engine.point, split.point)
            }
            for s in [active, alias] {
                let inserted = token(s, 201)
                let frame = try invoke(macro, in: engine, values: [letters(size - 1) + [inserted]])
                XCTAssertEqual(frame.conditionalArgumentWidths, 0)
                XCTAssertGreaterThan(try skip(engine), 2)
                XCTAssertEqual(engine.point, inserted.point)
                XCTAssertTrue(engine.conditions.isEmpty)
                XCTAssertEqual(try engine.raw()?.point, split.point)
            }
        }
    }

    func testSourceActiveElseAfterRepeatedLiteralCallsHasTheSameOutputAndErrorSite() throws {
        func program(warm: Bool, failing: Bool) -> EngineJob {
            let setup = #"\catcode126=13 \let~=\else\let\switch=\else"#
            let body = #"\def\pick#1{\iffalse\relax\relax\relax\relax#1"#
            let action = failing ? #"\UndefinedAfterElse"# : #"\message{kept}"#
            let prefix = warm ? #"\pick{aa}\pick{bb}\pick{cc}"# : ""
            let source = setup + "\n" + body + action + #"\fi}"# + "\n" + prefix + "\n"
                + #"\pick{a~}\pick{b\switch}\message{done}\bye"#
            return EngineJob(project: .memory(["sample.tex": .text(source)]))
        }
        var failurePoints: [SourcePoint] = []
        for warm in [false, true] {
            let good = program(warm: warm, failing: false)
            _ = try good.run("sample.tex")
            XCTAssertEqual(good.messages, ["kept", "kept", "done"])
            let bad = program(warm: warm, failing: true)
            XCTAssertThrowsError(try bad.run("sample.tex")) { error in
                XCTAssertTrue(String(describing: error).contains(#"Unsupported control sequence \UndefinedAfterElse"#))
            }
            failurePoints.append(bad.point)
        }
        XCTAssertEqual(failurePoints[0], failurePoints[1])
        XCTAssertEqual(failurePoints[0], SourcePoint(file: "sample.tex", line: 2, column: 47))
    }

    func testOrdinaryControlAndASingleCharacterCanShareTheSameSkippedSlot() throws {
        let engine = job()
        let name = token(.control("value"), 91)
        let alias = token(.control("copy"), 92)
        engine.assign(name.symbol, .macro(try definition([end], in: engine)), global: false)
        engine.assign(alias.symbol, .alias(.control("relax")), global: false)
        let macro = try definition(other + first + [split, end], in: engine, parameter: true)
        for (i, value) in [[name], [alias], letters(1), [token(.control("undefined"))]].enumerated() {
            let frame = try invoke(macro, in: engine, values: [value])
            XCTAssertEqual(frame.conditionalArgumentWidths, 1)
            XCTAssertEqual(frame.conditionalMeanings == nil, i == 2)
            XCTAssertEqual(try skip(engine), i == 0 ? 8 : 1)
            XCTAssertEqual(engine.point, split.point)
            XCTAssertEqual(try engine.raw()?.point, end.point)
        }
        XCTAssertEqual(engine.branchJumps.count, 1)
    }

    func testControlCanBecomeATerminatorBetweenBindingAndTheSkip() throws {
        let engine = job()
        let name = token(.control("value"), 91)
        let macro = try definition(other + first + [split, end], in: engine, parameter: true)
        try start(macro, in: engine, argument: letters(1))
        XCTAssertEqual(try skip(engine), 8)
        let saved = engine.state
        for primitive in ["fi", "else", "or"] {
            let frame = try invoke(macro, in: engine, values: [[name]])
            XCTAssertTrue(frame.conditionalMeanings === saved.branchMeanings)
            engine.assign(name.symbol, .alias(.control(primitive)), global: false)
            XCTAssertFalse(frame.conditionalMeanings === engine.state.branchMeanings)
            XCTAssertEqual(try skip(engine, branches: primitive == "or" ? 1 : 0), 7)
            XCTAssertEqual(engine.point, name.point)
            XCTAssertEqual(engine.conditions.isEmpty, primitive == "fi")
            let bound = try invoke(macro, in: engine, values: [[name]])
            XCTAssertEqual(bound.conditionalArgumentWidths, 0)
            engine.state = saved
            try start(macro, in: engine, argument: [name])
            XCTAssertEqual(try skip(engine), 1)
            XCTAssertEqual(engine.point, split.point)
        }
    }

    func testControlProofExpiresEvenIfARoleWasChangedBeforeTheFirstJump() throws {
        let engine = job()
        let control = token(.control("maybeIf"), 100)
        let macro = try definition(other + first + [split, end, end], in: engine, parameter: true)
        let frame = try invoke(macro, in: engine, values: [[control]])
        XCTAssertNotNil(frame.conditionalMeanings)
        engine.state.definitions[control.symbol] = .alias(.control("iftrue"))
        XCTAssertEqual(try skip(engine), 10)
        XCTAssertTrue(engine.conditions.isEmpty)
        XCTAssertTrue(engine.branchJumps.isEmpty)
        let unsafe = try invoke(macro, in: engine, values: [[control]])
        XCTAssertEqual(unsafe.conditionalArgumentWidths, 0)
        unsafe.tokens = [split]
        XCTAssertNil(unsafe.conditionalMeanings)
        XCTAssertEqual(try skip(engine), 1)
    }

    func testGlobalAliasInvalidatesTheBoundControlAcrossBothGroupRestores() throws {
        let engine = job()
        let value = token(.control("value"), 93)
        let body = other + (0..<70).flatMap { _ in first } + [split, end]
        let macro = try definition(body, in: engine, parameter: true)
        XCTAssertNil(macro.groupIndex)
        engine.assign(value.symbol, .alias(.control("relax")), global: false)
        try start(macro, in: engine, argument: [value])
        XCTAssertGreaterThan(try skip(engine), 2)
        let warm = try invoke(macro, in: engine, values: [[value]])
        engine.assign(value.symbol, .countRegister(3), global: false)
        XCTAssertTrue(warm.conditionalMeanings === engine.state.branchMeanings)
        XCTAssertEqual(try skip(engine), 1)
        XCTAssertEqual(engine.point, split.point)

        for global in [false, true] {
            let frame = try invoke(macro, in: engine, values: [[value]])
            XCTAssertNotNil(frame.conditionalMeanings)
            for _ in 0..<2 { engine.beginGroup(.simple, semi: false) }
            engine.assign(value.symbol, .alias(.control("fi")), global: false)
            if global { engine.assign(value.symbol, .alias(.control("fi")), global: true) }
            for _ in 0..<2 { try engine.endGroup(semi: false) }
            XCTAssertEqual(frame.conditionalMeanings === engine.state.branchMeanings, !global)
            XCTAssertEqual(try skip(engine), global ? 7 : 1)
            XCTAssertEqual(engine.point, global ? value.point : split.point)
            XCTAssertEqual(engine.conditions.isEmpty, global)
        }
        let rebound = try invoke(macro, in: engine, values: [[value]])
        XCTAssertEqual(rebound.conditionalArgumentWidths, 0)
        XCTAssertEqual(try skip(engine), 7)
        XCTAssertTrue(engine.conditions.isEmpty)
    }

    func testControlProofRejectsFlagsActiveTokensAndMixedArguments() throws {
        let engine = job()
        let one = token(.control("one"), 101)
        var protected = one, frozen = one, read = one, boundary = one
        protected.protected = true
        frozen.frozenRelax = true
        read.alignmentRead = 4
        boundary.alignmentEnd = true
        for value in [protected, frozen, read, boundary, token(.active("!")), token(.loaderBoundary)] {
            XCTAssertNil(engine.skippedControlProof(value))
        }
        let second = [marker, token(.character("2", 12))]
        var macro = TeXMacro(prefix: [], delimiters: [[], []], body: other + first + second + [split, end], optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        let mixed = try invoke(macro, in: engine, values: [[one], [one, end]])
        XCTAssertEqual(mixed.conditionalArgumentWidths, 0)
        XCTAssertNil(mixed.conditionalMeanings)
        try skip(engine)
        XCTAssertTrue(engine.conditions.isEmpty)
        let safe = try invoke(macro, in: engine, values: [[one], letters(5)])
        XCTAssertNotNil(safe.conditionalMeanings)
        safe.tokens = [end]
        XCTAssertNil(safe.conditionalMeanings)
        XCTAssertEqual(safe.conditionalArgumentWidths, 0)
        XCTAssertEqual(try skip(engine), 1)
    }

    func testRepeatedParametersBeyondPositionTableKeepOnlyConditionalEdges() throws {
        let engine = job()
        let repeated = (0..<81).flatMap { _ in first }
        let macro = try definition(other + repeated + [split, end], in: engine, parameter: true)
        XCTAssertNil(macro.groupIndex)
        XCTAssertEqual(macro.conditionalEdges?.prefix, other.count)
        XCTAssertEqual(macro.conditionalEdges?.suffix, 2)
        for width in [1, 2, 8] {
            for pass in 0...1 {
                let before = engine.expansion.allocated
                let frame = try invoke(macro, in: engine, values: [letters(width, pass == 0 ? "a" : "z")])
                XCTAssertNil(frame.verifiedGroups)
                XCTAssertEqual(frame.conditionalArgumentWidths, UInt64(width))
                XCTAssertEqual(engine.expansion.allocated - before, frame.tokenCount)
                let charge = try skip(engine)
                if pass == 0 { XCTAssertGreaterThan(charge, 2) } else { XCTAssertEqual(charge, 1) }
                XCTAssertEqual(engine.point, split.point)
                XCTAssertEqual(frame.cursor, 7 + 81 * width)
                XCTAssertEqual(try engine.raw()?.symbol, end.symbol)
            }
        }
        let changed = try invoke(macro, in: engine, values: [[end]])
        XCTAssertEqual(changed.conditionalArgumentWidths, 0)
        XCTAssertEqual(try skip(engine), 7)
        XCTAssertTrue(engine.conditions.isEmpty)
    }

    func testPositionLimitStillChecksLateMarkersAndUnsafeBodyTokens() throws {
        let engine = job()
        let base = other + (0..<65).flatMap { _ in first }
        let escaped = try definition(base + [marker, marker, split, end], in: engine, parameter: true)
        XCTAssertEqual(escaped.conditionalEdges?.acceptsLiteralArguments, true)
        XCTAssertEqual(escaped.conditionalEdges?.suffix, 2)
        for pass in 0...1 {
            let frame = try invoke(escaped, in: engine, values: [letters(1)])
            XCTAssertEqual(frame.conditionalArgumentWidths, 1)
            let cost = try skip(engine)
            if pass == 0 { XCTAssertGreaterThan(cost, 2) } else { XCTAssertEqual(cost, 1) }
            XCTAssertEqual(engine.point, split.point)
            XCTAssertEqual(frame.cursor, other.count + 65 + 2)
        }
        let changed = try invoke(escaped, in: engine, values: [[end]])
        XCTAssertEqual(changed.conditionalArgumentWidths, 0)
        XCTAssertEqual(try skip(engine), 7)
        XCTAssertTrue(engine.conditions.isEmpty)
        var aligned = token(.control("cr"))
        aligned.alignmentEnd = true
        for extra in [token(.loaderBoundary), aligned, token(.character("{", 1)), token(.character("}", 2))] {
            let bad = try definition(base + [extra, split, end], in: engine, parameter: true)
            XCTAssertNil(bad.conditionalEdges)
            XCTAssertNil(bad.groupIndex)
        }
    }

    func testNinthParameterWidthFitsExactlyAndChangedTokensClearIt() throws {
        let engine = job()
        let ninth = [marker, token(.character("9", 12))]
        var macro = TeXMacro(prefix: [], delimiters: Array(repeating: [], count: 9),
                             body: other + ninth + [end], optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        for pass in 0...1 {
            let frame = try invoke(macro, in: engine, values: Array(repeating: [], count: 8) + [letters(64)])
            XCTAssertEqual(frame.conditionalArgumentWidths, 1 << 62)
            let cost = try skip(engine)
            if pass == 0 { XCTAssertGreaterThan(cost, 2) } else { XCTAssertEqual(cost, 1) }
            XCTAssertEqual(frame.cursor, 71)
            frame.tokens = other
            XCTAssertEqual(frame.conditionalArgumentWidths, 0)
            XCTAssertNil(frame.conditionalEdges)
        }
    }

    func testSubstitutionNeedsCurrentMeaningAndCompleteLiteralEvidence() throws {
        let engine = job()
        let alias = TeXSymbol.control("maybe")
        let body = other + first + [token(alias, 50), split, end]
        let macro = try definition(body, in: engine, parameter: true)
        for pass in 0...1 {
            try start(macro, in: engine, argument: letters(1))
            let cost = try skip(engine)
            if pass == 1 { XCTAssertEqual(cost, 1) }
            XCTAssertEqual(engine.point, split.point)
        }
        engine.assign(alias, .alias(.control("fi")), global: false)
        try start(macro, in: engine, argument: letters(1))
        XCTAssertGreaterThan(try skip(engine), 2)
        XCTAssertEqual(engine.point.column, 50)
        XCTAssertTrue(engine.conditions.isEmpty)
        var flagged = letters(1)
        flagged[0].protected = true
        var frozen = letters(1)
        frozen[0].frozenRelax = true
        var aligned = letters(2)
        aligned[1].alignmentRead = 1
        for value in [[split], flagged, frozen, aligned, [token(.active("!"))],
                      letters(65), letters(1, "é"), letters(3) + [split]] {
            let frame = try invoke(macro, in: engine, values: [value])
            XCTAssertEqual(frame.conditionalArgumentWidths, 0)
            XCTAssertGreaterThan(try skip(engine), 2)
            XCTAssertEqual(engine.point.column, value.last?.symbol == split.symbol ? 40 : 50)
        }
    }

    func testCachedPrefixBeforeFirstSubstitutionDoesNotDependOnAnyWidths() throws {
        let engine = job()
        let macro = try definition(other + [end] + first, in: engine, parameter: true)
        for value in [letters(2), letters(6), [], [split], letters(64)] {
            try start(macro, in: engine, argument: value)
            XCTAssertEqual(try skip(engine), value.count == 2 ? 7 : 1)
            XCTAssertEqual(engine.point, end.point)
            XCTAssertEqual(engine.frames.last?.cursor, 7)
            XCTAssertEqual(engine.branchJumps.count, 1)
            XCTAssertEqual(engine.branchJumps.first?.key.argumentWidths, 0)
        }
    }

    func testSingleLiteralOptionalFallbackAllowsCrossingButControlDoesNot() throws {
        let engine = job()
        let body = other + first + [split, end]
        var macro = TeXMacro(prefix: [], delimiters: [[]], body: body, optionalFirst: letters(1))
        try macro.validateDefinition(in: engine)
        for supplied in [letters(1), [end], letters(1, "z")] {
            macro.optionalFirst = supplied
            try start(macro, in: engine, argument: letters(1))
            let frame = try XCTUnwrap(engine.frames.last)
            let literal = supplied[0].symbol != end.symbol
            XCTAssertEqual(frame.conditionalArgumentWidths, literal ? 1 : 0)
            let cost = try skip(engine)
            if supplied[0].symbol == TeXSymbol.character("z", 11) { XCTAssertEqual(cost, 1) }
            else { XCTAssertGreaterThan(cost, 2) }
            XCTAssertEqual(engine.point, literal ? split.point : end.point)
        }
    }

    func testShortOptionalTextIsCheckedIncludingTheDefault() throws {
        let engine = job()
        let withOptional = other + first + [split, end]
        var optional = TeXMacro(prefix: [], delimiters: [[]], body: withOptional, optionalFirst: letters(3))
        try optional.validateDefinition(in: engine)
        for pass in 0...1 {
            try start(optional, in: engine, argument: letters(3))
            XCTAssertEqual(engine.frames.last?.conditionalArgumentWidths, 3)
            let cost = try skip(engine)
            if pass == 0 { XCTAssertGreaterThan(cost, 2) } else { XCTAssertEqual(cost, 1) }
            XCTAssertEqual(engine.point, split.point)
        }
        optional.optionalFirst = [token(.control("relax")), end, token(.control("relax"))]
        try start(optional, in: engine, argument: letters(3))
        XCTAssertEqual(engine.frames.last?.conditionalArgumentWidths, 0)
        XCTAssertGreaterThan(try skip(engine), 2)
        XCTAssertEqual(engine.point, end.point)
    }

    func testDoubledMarkersAreFixedWhileConditionalParametersStayLive() throws {
        let engine = job()
        let escaped = token(.character("!", 6), 11)
        let pair = [marker, escaped]
        let prefix = other + pair + first
        let suffix = pair + first + [split, end]
        let macro = try definition(prefix + suffix, in: engine, parameter: true)
        for width in [1, 3, 64] {
            for pass in 0...1 {
                try start(macro, in: engine, argument: letters(width))
                let frame = try XCTUnwrap(engine.frames.last)
                XCTAssertEqual(frame.conditionalArgumentWidths, UInt64(width))
                XCTAssertEqual(frame.token(at: other.count).symbol, escaped.symbol)
                XCTAssertEqual(frame.token(at: other.count + width + 1).point, escaped.point)
                let cost = try skip(engine)
                if pass == 0 { XCTAssertGreaterThan(cost, 2) } else { XCTAssertEqual(cost, 1) }
                XCTAssertEqual(engine.point, split.point)
                XCTAssertEqual(frame.cursor, other.count + 3 + 2 * width)
                XCTAssertEqual(try engine.raw()?.symbol, end.symbol)
            }
        }
        for argument in [[end], [split], [token(.active("~"))]] {
            try start(macro, in: engine, argument: argument)
            XCTAssertEqual(engine.frames.last?.conditionalArgumentWidths, 0)
            XCTAssertGreaterThan(try skip(engine), 2)
            let ends = argument[0].symbol == end.symbol
            XCTAssertEqual(engine.conditions.count, ends ? 0 : 1)
            XCTAssertEqual(engine.point, ends ? end.point : split.point)
            XCTAssertEqual(engine.frames.last?.cursor, other.count + (argument[0].symbol == .active("~") ? 5 : 2))
        }
    }

    func testEmptyArgumentsHaveTheirOwnWidthOnlyOnANonemptyReplacement() throws {
        let engine = job()
        let macro = try definition(other + first + first + [split, end], in: engine, parameter: true)
        for pass in 0...1 {
            let frame = try invoke(macro, in: engine, values: [[]])
            XCTAssertEqual(frame.conditionalArgumentWidths, 1 << 63)
            XCTAssertEqual(try skip(engine), pass == 0 ? 7 : 1)
            XCTAssertEqual(engine.point, split.point)
            XCTAssertEqual(try engine.raw()?.point, end.point)
        }
        let unverified = try invoke(macro, in: engine, values: [[end]])
        XCTAssertEqual(unverified.conditionalArgumentWidths, 0)
        XCTAssertEqual(try skip(engine), 7)
        XCTAssertEqual(engine.point, end.point)
    }

    func testWidthVectorKeepsEmptySlotsAndIndexedArgumentsDoNotSpendTheInspectionBudget() throws {
        let engine = job()
        var macro = TeXMacro(prefix: [], delimiters: [[], []],
                             body: other + first + [marker, token(.character("2", 12)), split, end],
                             optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        let one = letters(1)
        let mixed = Array(repeating: token(.control("inert")), count: 16)
        let cases: [([[TeXToken]], UInt64)] = [
            ([[], []], 1 << 63), ([[], one], 1 << 7), ([one, []], 1),
            ([one, mixed], 1 + (16 << 7)), ([letters(3), mixed], 3 + (16 << 7))
        ]
        for pass in 0...1 {
            for (values, expected) in cases {
                let frame = try invoke(macro, in: engine, values: values)
                XCTAssertEqual(frame.conditionalArgumentWidths, expected)
                let cost = try skip(engine)
                if pass == 0 { XCTAssertGreaterThan(cost, 2) } else { XCTAssertEqual(cost, 1) }
                XCTAssertEqual(engine.point, split.point)
            }
        }
        XCTAssertEqual(engine.branchJumps.count, cases.count)
    }

    func testEveryUnindexedControlMustStayInertAndTheWholeCallIsBounded() throws {
        let engine = job()
        let second = [marker, token(.character("2", 12))]
        let inert = token(.control("inert"))
        let alias = token(.control("alias"), 94)
        var macro = TeXMacro(prefix: [], delimiters: [[], []],
                             body: other + first + second + [split, end], optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        let left = [inert, alias] + letters(6)
        let right = Array(repeating: inert, count: 8)
        for pass in 0...1 {
            let frame = try invoke(macro, in: engine, values: [left, right])
            XCTAssertEqual(frame.conditionalArgumentWidths, 8 + (8 << 7))
            XCTAssertTrue(frame.conditionalMeanings === engine.state.branchMeanings)
            let cost = try skip(engine)
            if pass == 0 { XCTAssertGreaterThan(cost, 2) } else { XCTAssertEqual(cost, 1) }
            XCTAssertEqual(engine.point, split.point)
        }
        for extra in [right + [inert], [inert, token(.active("!"))], [inert, end]] {
            let frame = try invoke(macro, in: engine, values: [left, extra])
            XCTAssertEqual(frame.conditionalArgumentWidths, 0)
            XCTAssertNil(frame.conditionalMeanings)
            XCTAssertGreaterThan(try skip(engine), 2)
        }
        _ = try invoke(macro, in: engine, values: [left, right])
        engine.assign(alias.symbol, .alias(.control("fi")), global: false)
        XCTAssertGreaterThan(try skip(engine), 2)
        XCTAssertEqual(engine.point, alias.point)
        XCTAssertTrue(engine.conditions.isEmpty)
    }

    func testAllEmptySubstitutionsCannotAnnotateTheCaller() throws {
        let engine = job()
        let empty = try definition(first + first + first + first, in: engine, parameter: true)
        let caller = TeXFrame(other + [end])
        let open = token(.character("{", 1)), close = token(.character("}", 2))
        engine.frames = [caller, TeXFrame([open, close])]
        try engine.macroCall(empty)
        try engine.returnEmptyTokenFrames()
        XCTAssertTrue(engine.frames.last === caller)
        XCTAssertNil(caller.conditionalEdges)
        XCTAssertEqual(caller.conditionalArgumentWidths, 0)
        XCTAssertNil(empty.conditionalEdges)
        _ = try engine.beginCondition(type: 0)
        XCTAssertEqual(try skip(engine), 7)
        XCTAssertTrue(engine.branchJumps.isEmpty)
    }

    func testInteriorCursorUsesTheBoundShapeAndLeavesTheNextOperandUnread() throws {
        let engine = job()
        let body = first + other + first + [split] + first + [end]
        let macro = try definition(body, in: engine, parameter: true)
        for pass in 0...1 {
            let arg = letters(5, pass == 0 ? "s" : "t")
            let frame = try invoke(macro, in: engine, values: [arg])
            // Resume in the middle of the first occurrence of the argument.
            for _ in 0..<2 { _ = try engine.raw() }
            let cost = try skip(engine)
            if pass == 0 { XCTAssertGreaterThan(cost, 2) } else { XCTAssertEqual(cost, 1) }
            XCTAssertEqual(frame.cursor, 17)
            XCTAssertEqual(engine.point, split.point)
            XCTAssertEqual(try engine.raw()?.symbol, arg[0].symbol)
        }
    }

    func testBothLiteralEndsWorkButUnprovenParametersAndDoubledMarkersStayLive() throws {
        let engine = job()
        let macro = try definition(other + [end] + first + other + [end], in: engine, parameter: true)
        for n in [0, 1, 200] {
            try start(macro, in: engine, argument: Array(repeating: split, count: n))
            XCTAssertEqual(try skip(engine), n == 0 ? 7 : 1)
            for _ in 0..<n { XCTAssertEqual(try engine.raw()?.symbol, split.symbol) }
            _ = try engine.beginCondition(type: 0)
            XCTAssertEqual(try skip(engine), n == 0 ? 7 : 1)
            XCTAssertTrue(engine.conditions.isEmpty)
        }
        for parameter in [true, false] {
            let body = other + (parameter ? first : [marker, marker]) + other + [end]
            let crossed = try definition(body, in: engine, parameter: parameter)
            for last in [false, true] {
                let argument = last ? [split] : []
                try start(crossed, in: engine, argument: parameter ? argument : nil)
                XCTAssertEqual(try skip(engine), parameter ? (last ? 7 : 13) : 14)
                XCTAssertEqual(engine.conditions.count, last && parameter ? 1 : 0)
            }
        }
    }

    func testCompletedInputFramesExposeTheSameSkipWithAndWithoutAJump() throws {
        let engine = job()
        let macro = try definition(other + [split, end], in: engine)
        for cost in [9, 3] {
            try start(macro, in: engine)
            engine.frames.append(TeXFrame([]))
            engine.frames.append(TeXFrame([]))
            XCTAssertEqual(try skip(engine), cost)
            XCTAssertEqual(engine.point, split.point)
            XCTAssertEqual(engine.conditions.count, 1)
        }
    }

    func testOrCountAndInputBoundaryRemainLive() throws {
        let engine = job()
        let separator = token(.control("or"), 32)
        let macro = try definition(other + [separator, end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 8)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine, branches: 1), 7)
        XCTAssertEqual(engine.point, separator.point)
        XCTAssertEqual(engine.conditions.count, 1)
        let unfinished = try definition(other + other, in: engine)
        for terminator in [end, split] {
            try start(unfinished, in: engine)
            engine.frames.insert(TeXFrame([terminator]), at: 0)
            XCTAssertEqual(try skip(engine), 13) // twelve tests and the return to the terminator
            XCTAssertEqual(engine.point, terminator.point)
        }
        XCTAssertEqual(engine.branchJumps.count, 1)
    }

    func testNewOuterAndForbiddenTokensStillFail() throws {
        let engine = job()
        let name = TeXSymbol.control("later")
        let macro = try definition(other + [token(name), end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 8)
        var outer = macro
        outer.isOuter = true
        engine.assign(name, .macro(outer), global: false)
        try start(macro, in: engine)
        XCTAssertThrowsError(try skip(engine)) {
            XCTAssertTrue(String(describing: $0).contains("Forbidden outer"))
        }
        var forbidden = end
        forbidden.alignmentEnd = true
        for invalid in [forbidden, token(.loaderBoundary)] {
            let bad = try definition(other + [invalid, end], in: engine)
            XCTAssertNil(bad.conditionalEdges)
            try start(bad, in: engine)
            XCTAssertThrowsError(try skip(engine))
        }
    }

    func testTerminalReadKeepsTheLiveAliasPollAndBudgetBoundaries() throws {
        for boundary in [split, end] {
            let engine = job()
            let alias = token(.control("last"), 31)
            engine.assign(alias.symbol, .alias(boundary.symbol), global: false)
            let macro = try definition(other + [alias, end], in: engine)
            try start(macro, in: engine)
            XCTAssertEqual(try skip(engine), 7)
            for distance in [1, 6, 7, 8] {
                try start(macro, in: engine)
                engine.cancellationCheckAt = engine.steps + distance
                XCTAssertEqual(try skip(engine), 1)
                XCTAssertEqual(engine.execution.untilPoll,
                               distance - 7 + (distance <= 7 ? EngineJob.cancellationInterval : 0))
                XCTAssertEqual(engine.point, alias.point)
                XCTAssertEqual(engine.conditions.count, boundary.symbol == split.symbol ? 1 : 0)
                XCTAssertEqual(try engine.raw()?.symbol, end.symbol)
            }

            try start(macro, in: engine)
            let observer = MathPickupProbe(depth: 0, conditions: 0)
            try engine.observePickup(observer) {
                XCTAssertEqual(try skip(engine), 1)
            }
            XCTAssertEqual(observer.controls, [.control("relax"), alias.symbol])
            XCTAssertTrue(observer.ordinaryReads.isEmpty)
            for room in [2, 1] {
                engine.steps = 0
                try start(macro, in: engine)
                engine.steps = engine.inputBudget.stepLimit - room
                engine.cancellationCheckAt = Int.max
                XCTAssertThrowsError(try skip(engine)) {
                    XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
                }
                XCTAssertEqual(engine.steps, engine.inputBudget.stepLimit)
                XCTAssertEqual(engine.frames.last?.cursor, room == 1 ? 0 : 6)
                if room == 2 { XCTAssertEqual(engine.point, other.last?.point) }
                XCTAssertEqual(engine.conditions.count, 1)
            }
        }
    }

    func testAFullPollIntervalAndAFlaggedTerminatorKeepTheSeparateRead() throws {
        var flagged = end
        flagged.protected = true
        for (count, last) in [(EngineJob.cancellationInterval, end), (6, flagged)] {
            let engine = job()
            let macro = try definition(Array(repeating: other[0], count: count) + [last], in: engine)
            try start(macro, in: engine)
            XCTAssertEqual(try skip(engine), count + 1)
            try start(macro, in: engine)
            XCTAssertEqual(try skip(engine), 2)
            XCTAssertEqual(engine.point, last.point)
            XCTAssertTrue(engine.conditions.isEmpty)
        }
    }

    func testBoundedDistanceAndDeadlineBeforeJump() throws {
        let engine = job()
        let macro = try definition(Array(repeating: other[0], count: EngineJob.cancellationInterval) + [end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), EngineJob.cancellationInterval + 1)
        try start(macro, in: engine)
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            try engine.skipBranch(stopAtElse: true)
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(engine.frames.last?.cursor, 0)
        let large = try definition(Array(repeating: other[0], count: EngineJob.cancellationInterval + 1) + [end], in: engine)
        for _ in 0..<2 {
            try start(large, in: engine)
            XCTAssertEqual(try skip(engine), EngineJob.cancellationInterval + 2)
        }
    }

    func testInheritedStateHasNoSharedJumpsAndGlobalWriteChecksEachSavedRole() throws {
        let engine = job()
        let alias = TeXSymbol.control("test")
        let macro = try definition(other + [token(alias), split, end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 8)
        let child = job()
        child.inheritTeXState(from: engine)
        try start(macro, in: child)
        XCTAssertEqual(try skip(child), 8)
        try start(macro, in: child)
        XCTAssertEqual(try skip(child), 1)
        engine.saved.append(engine.state)
        engine.assign(alias, .alias(.control("fi")), global: false)
        // Warm another address so the saved state's original jump remains.
        let local = try definition(other + [token(alias), end], in: engine)
        try start(local, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        // Same local meaning, different saved meaning.
        engine.assign(alias, .alias(.control("fi")), global: true)
        engine.state = try XCTUnwrap(engine.saved.popLast())
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        XCTAssertTrue(engine.conditions.isEmpty)
        try start(macro, in: child)
        XCTAssertEqual(try skip(child), 1)
        XCTAssertEqual(child.point, split.point)
    }

    func testOwnerUnwindsTheNestedScanBeforeReusingTheOuterTarget() throws {
        let engine = job()
        let macro = try definition(other + [token(.control("or")), end] + other + [split, end], in: engine)
        for cost in [15, 2] {
            try start(macro, in: engine)
            _ = try engine.beginCondition(type: 17)
            let before = engine.steps
            try engine.skipBranch(stopAtElse: true, owner: 0)
            XCTAssertEqual(engine.steps - before, cost)
            XCTAssertEqual(engine.conditions.count, 1)
            XCTAssertEqual(engine.point, split.point)
            XCTAssertEqual(try engine.raw()?.symbol, end.symbol)
        }
    }

    func testTableLimitLeavesNewMacrosOnOrdinaryReaderAndRetainsExistingEntries() throws {
        let engine = job()
        let body = other + [split, end]
        let first = try definition(body, in: engine)
        try start(first, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        for _ in 1..<8192 {
            try start(try definition(body, in: engine), in: engine)
            XCTAssertEqual(try skip(engine), 7)
        }
        let excess = try definition(body, in: engine)
        for _ in 0..<2 {
            try start(excess, in: engine)
            XCTAssertEqual(try skip(engine), 7)
        }
        try start(first, in: engine)
        XCTAssertEqual(try skip(engine), 1)
        XCTAssertEqual(engine.branchJumps.count, 8192)
    }
}
