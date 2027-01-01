@testable import BarenLua
import XCTest

final class CallbackTests: XCTestCase {
    private final class ArenaProbe {
        weak var value: LuaVM?

        init(_ document: LuaDocument) {
            value = document.shared
        }
    }

    private let generation: UInt64 = 12
    private let read = LuaOperation(library: "state", member: "read")

    private func make(_ operations: [LuaOperation] = [], enabled: Bool = true,
                      lifetime: LuaDocument.Lifetime = .document,
                      work: Int = 8_000_000, bytes: Int = 16 * 1_048_576,
                      checkpoint: @escaping () throws -> Void = {}) -> LuaDocument {
        LuaDocument(generation: generation, work: work, bytes: bytes, lifetime: lifetime,
                    operations: operations, inputBufferCallback: enabled, checkpoint: checkpoint)
    }

    private func refusal(_ stage: LuaError.Stage, file: StaticString = #filePath, line: UInt = #line,
                         _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), file: file, line: line) {
            XCTAssertEqual(($0 as? LuaError)?.stage, stage, String(describing: $0), file: file, line: line)
        }
    }

    func testTokenRunRestoresFrameAndHandlerAfterNestedChunk() throws {
        let op = LuaOperation(library: "tex", member: "runtoks")
        let doc = make([read, op])
        let probe = ArenaProbe(doc)
        var order: [String] = []
        let source = """
            answer = 1
            local function f(localName, ...)
                local copy = answer
                if state.read() ~= 7 then bad() end
                local function observe(...) return ... end
                local n = {tex.runtoks(600)}
                if n[1] or copy ~= 1 or localName ~= 42 or observe(...) ~= 33 then bad() end
                if state.read() ~= 7 or answer ~= 2 then bad() end
            end
            f(42, 33)
            """
        try doc.executeWithTokenRuns(Array(source.utf8), generation: generation) { current, operation, _ in
            XCTAssertEqual(current, self.generation)
            XCTAssertEqual(operation, self.read)
            order.append("outer")
            return [.integer(7)]
        } tokenRunner: { current, args, nested in
            XCTAssertEqual(current, self.generation)
            XCTAssertEqual(args, [.integer(600)])
            self.refusal(.permission) { try doc.execute([], generation: current) }
            let body = """
                if localName or copy or (...) or state.read() ~= 9 then bad() end
                answer = answer + 1
                saved = function() return state.read(), answer end
                return saved
                """
            try nested(Array(body.utf8)) { _, operation, _ in
                XCTAssertEqual(operation, self.read)
                order.append("inner")
                return [.integer(9)]
            }
        }
        XCTAssertEqual(order, ["outer", "inner", "outer"])
        XCTAssertEqual(try doc.evaluate(Array("return saved()".utf8), generation: generation) { _, _, _ in
            [.integer(11)]
        }, [.integer(11), .integer(2)])
        doc.invalidate()
        XCTAssertNil(probe.value)
    }

    func testNestedFailureKeepsItsChunkAndClosesTheDocument() throws {
        let op = LuaOperation(library: "tex", member: "runtoks")
        let doc = make([op])
        let probe = ArenaProbe(doc)
        XCTAssertThrowsError(try doc.executeWithTokenRuns(Array("tex.runtoks(600)".utf8), generation: generation,
            using: { _, _, _ in XCTFail("Unexpected dispatch"); return [] },
            tokenRunner: { _, _, nested in
                try nested(Array("\nmissing()".utf8)) { _, _, _ in [] }
            })) {
            XCTAssertEqual(($0 as? LuaError)?.stage, .runtime)
            XCTAssertEqual(($0 as? LuaError)?.chunk, 2)
            XCTAssertEqual(($0 as? LuaError)?.line, 2)
        }
        XCTAssertNil(probe.value)
        refusal(.permission) { try doc.execute([], generation: generation) }
    }

    func testNestedWorkAndDocumentLifetimeStayBounded() {
        let op = LuaOperation(library: "tex", member: "runtoks")
        let source = Array("tex.runtoks(600)".utf8)
        let handler: LuaHandler = { _, _, _ in [] }
        let runner: LuaTokenRunner = { _, _, nested in
            try nested(Array("while true do end".utf8), handler)
        }
        refusal(.permission) {
            try make([op], enabled: false, lifetime: .chunk).executeWithTokenRuns(
                source, generation: generation, using: handler, tokenRunner: runner)
        }
        let doc = make([op], work: 5_000)
        refusal(.limit) {
            try doc.executeWithTokenRuns(source, generation: generation, using: handler, tokenRunner: runner)
        }
        XCTAssertNil(doc.shared)
    }

    func testRegistrationIdentityReplacementAndRemoval() throws {
        let doc = make()
        let initial = """
            local name="process_input_buffer"
            local state={calls=0}
            local function first(line)
                state.calls=state.calls+1
                return line.."-rewritten", state.calls
            end
            local function input(line)
                local result=first(line)
                return result
            end
            keys={[input]=17}
            count=function() return state.calls end
            local prior=callback.find(name)
            return prior,callback.register(name,input),callback.find(name)==input,keys[callback.find(name)]
            """
        let unchanged = Array("元の行".utf8)
        XCTAssertEqual(try doc.filterInputLine(unchanged, generation: generation), unchanged)
        XCTAssertEqual(try doc.evaluate(Array(initial.utf8), generation: generation),
                       [.none, .integer(28), .boolean(true), .integer(17)])
        XCTAssertEqual(try doc.filterInputLine(Array("alpha".utf8), generation: generation),
                       Array("alpha-rewritten".utf8))

        let replace = """
            local name="process_input_buffer"
            saved=callback.find(name)
            local function second(line)
                if line=="beta" then return line.."-rewritten" end
                return line
            end
            local id=callback.register(name,second)
            return id,callback.find(name)==second,callback.find(name)==saved,keys[saved],count()
            """
        XCTAssertEqual(try doc.evaluate(Array(replace.utf8), generation: generation),
                       [.integer(28), .boolean(true), .boolean(false), .integer(17), .integer(1)])
        for (original, filtered) in [("alpha", "alpha"), ("beta", "beta-rewritten")] {
            XCTAssertEqual(try doc.filterInputLine(Array(original.utf8), generation: generation),
                           Array(filtered.utf8))
        }
        XCTAssertEqual(try doc.evaluate(Array("local line=saved('alpha'); return line,count()".utf8),
                                        generation: generation), [.bytes(Array("alpha-rewritten".utf8)), .integer(2)])
        for (value, expected) in [("false", LuaScalar.boolean(false)), ("nil", .none)] {
            let change = """
                local name="process_input_buffer"
                callback.register(name,function(line) return "replacement" end)
                return callback.register(name,\(value)),callback.find(name)
                """
            XCTAssertEqual(try doc.evaluate(Array(change.utf8), generation: generation), [.integer(28), expected])
            XCTAssertEqual(try doc.filterInputLine(unchanged, generation: generation), unchanged)
        }
    }

    func testSavedAccessorsAndRegistryAreIndependentOfLuaTableFields() throws {
        let other = LuaOperation(library: "callback", member: "other")
        let doc = make([other])
        let update = """
            register=callback.register
            find=callback.find
            other=callback.other
            callback.register=function() return 99 end
            callback.find=nil
            local name="process_input_buffer"
            local function current(line)
                register(name,function(next) return next.."-next" end)
                return line.."-current"
            end
            return register(name,current),find(name)==current,callback.register(),callback.find
            """
        XCTAssertEqual(try doc.evaluate(Array(update.utf8), generation: generation),
                       [.integer(28), .boolean(true), .integer(99), .none])
        XCTAssertEqual(try doc.filterInputLine(Array("x".utf8), generation: generation), Array("x-current".utf8))
        XCTAssertEqual(try doc.filterInputLine(Array("y".utf8), generation: generation), Array("y-next".utf8))
        let source = Array("return callback.register(),callback.find,other()".utf8)
        let result = try doc.evaluate(source, generation: generation) { _, operation, _ in
            XCTAssertEqual(operation, other)
            return [.integer(33)]
        }
        XCTAssertEqual(result, [.integer(99), .none, .integer(33)])
    }

    func testOptInRequiresDocumentLifetimeAndReservesOnlyTwoMethods() throws {
        let defaultDocument = LuaDocument(generation: generation, work: 1_000, bytes: 20_000, checkpoint: {})
        refusal(.permission) { _ = try defaultDocument.filterInputLine([], generation: generation) }
        XCTAssertEqual(try defaultDocument.evaluate(Array("return callback".utf8), generation: generation), [.none])
        var polls = 0
        let invalid = make(lifetime: .chunk) { polls += 1 }
        refusal(.permission) { try invalid.execute([], generation: generation) }
        refusal(.permission) { _ = try invalid.filterInputLine([], generation: generation) }
        XCTAssertEqual(polls, 0)

        for member in ["register", "find"] {
            let operation = LuaOperation(library: "callback", member: member)
            for filterFirst in [false, true] {
                let collision = make([operation])
                refusal(.permission) {
                    if filterFirst {
                        _ = try collision.filterInputLine([], generation: generation)
                    } else {
                        try collision.execute([], generation: generation)
                    }
                }
                XCTAssertNil(collision.shared)
            }
            let explicit = make([operation], enabled: false)
            let result = try explicit.evaluate(Array("return callback.\(member)()".utf8), generation: generation) {
                _, found, _ in
                XCTAssertEqual(found, operation)
                return [.integer(2)]
            }
            XCTAssertEqual(result, [.integer(2)])
        }
    }

    func testMalformedRegistrationsAndLookupsCloseTheJob() throws {
        for expression in ["register()", "register(1,nil)", "register(name)", "register(name,nil,nil)",
                           "register(name,true)", "register(name,42)", "register(name,{})",
                           "register(name,find)", "register(name,state.read)", "find(name,nil)",
                           "find(nil)", "find('process_input_buffer\\x00')", "find('other_event')"] {
            let doc = make([read])
            let source = """
                local name="process_input_buffer"
                local register,find=callback.register,callback.find
                return \(expression)
                """
            refusal(.runtime) { try doc.execute(Array(source.utf8), generation: generation) }
            XCTAssertNil(doc.shared, expression)
        }
    }

    func testCallbackAndHostBoundariesDoNotLeakReferences() throws {
        let register = """
            local name="process_input_buffer"
            local state={}
            callback.register(name,function(line)
                state.line=line
                return state
            end)
            """
        let doc = make([read])
        try doc.execute(Array(register.utf8), generation: generation)
        refusal(.permission) { _ = try doc.filterInputLine(Array("x".utf8), generation: generation) }

        for boundary in ["return callback.find(name)", "return callback.register",
                         "state.read(callback.find(name))", "state.read(callback.find(name)('x'))"] {
            let fresh = make([read])
            try fresh.execute(Array(register.utf8), generation: generation)
            refusal(.permission) {
                _ = try fresh.evaluate(Array("local name='process_input_buffer'; \(boundary)".utf8),
                                        generation: generation) { _, _, _ in
                    XCTFail("reference crossed the scalar boundary")
                    return []
                }
            }
            XCTAssertNil(fresh.shared)
        }
    }

    func testRegisteredLineValidationAndLimits() throws {
        let identity = Array("callback.register('process_input_buffer',function(line) return line end)".utf8)
        let valid = make()
        try valid.execute(identity, generation: generation)
        XCTAssertEqual(try valid.filterInputLine([], generation: generation), [])
        XCTAssertEqual(try valid.filterInputLine([9, 32, 126, 127], generation: generation), [9, 32, 126, 127])
        let maximum = Array(repeating: UInt8(65), count: 1_048_576)
        XCTAssertEqual(try valid.filterInputLine(maximum, generation: generation), maximum)

        let tooLong = maximum + [65]
        for invalid in [[0], [10], [13], [128], Array("é".utf8), tooLong] {
            let doc = make([read])
            let register = "callback.register('process_input_buffer',function(line) state.read(); return line end)"
            try doc.execute(Array(register.utf8), generation: generation)
            refusal(invalid.count == tooLong.count ? .limit : .runtime) {
                _ = try doc.filterInputLine(invalid, generation: generation) { _, _, _ in
                    XCTFail("Lua ran with invalid input")
                    return []
                }
            }
            XCTAssertNil(doc.shared)
        }

        for invalid in ["return", "return nil", "return false", "return 123", "return '',nil",
                        "return '\\x00'", "return '\\n'", "return '\\r'", "return '\\xff'"] {
            let doc = make()
            let register = "callback.register('process_input_buffer',function(line) \(invalid) end)"
            try doc.execute(Array(register.utf8), generation: generation)
            refusal(.runtime) { _ = try doc.filterInputLine([], generation: generation) }
            XCTAssertNil(doc.shared, invalid)
        }
    }

    func testCallbackBodyErrorsUseTheDefiningChunkAndReleaseItsArena() throws {
        let doc = make()
        let register = """
            local captured={}
            callback.register("process_input_buffer",function(line)
                captured.line=line
                return 1//0
            end)
            """
        try doc.execute(Array(register.utf8), generation: generation)
        try doc.execute([], generation: generation)
        let arena = ArenaProbe(doc)
        XCTAssertNotNil(arena.value)
        XCTAssertThrowsError(try doc.filterInputLine([], generation: generation)) {
            let issue = $0 as? LuaError
            XCTAssertEqual(issue?.stage, .runtime)
            XCTAssertEqual(issue?.line, 4)
            XCTAssertEqual(issue?.chunk, 1)
        }
        refusal(.permission) { try doc.execute([], generation: generation) }
        withExtendedLifetime(doc) { XCTAssertNil(arena.value) }
    }

    func testCallbackPreservesHostErrors() throws {
        final class Failure: Error, Sendable {}
        let supplied = LuaError(.runtime, 99, "owner")
        let failure = Failure()
        for error in [supplied as Error, failure as Error] {
            let doc = make([read])
            let source = "callback.register('process_input_buffer',function() return state.read() end)"
            try doc.execute(Array(source.utf8), generation: generation)
            let arena = ArenaProbe(doc)
            XCTAssertThrowsError(try doc.filterInputLine([], generation: generation) { _, _, _ in throw error }) {
                if error is Failure {
                    XCTAssertTrue(($0 as? Failure) === failure)
                } else {
                    XCTAssertEqual($0 as? LuaError, supplied)
                }
            }
            refusal(.permission) { _ = try doc.filterInputLine([], generation: generation) }
            withExtendedLifetime(doc) { XCTAssertNil(arena.value) }
        }
    }

    func testCancellationAndInvalidationAtEveryCallbackCheckpoint() throws {
        let supplied = LuaError(.runtime, 90, "owner cancellation")
        func sample(stop: Int? = nil, revoke: Bool = false, registered: Bool) throws -> [Int] {
            var armed = false
            var effects = 0
            var polls: [Int] = []
            weak var active: LuaDocument?
            let doc = make([read]) {
                guard armed else { return }
                polls.append(effects)
                if polls.count == stop {
                    if revoke { active?.invalidate() }
                    else { throw supplied }
                }
            }
            active = doc
            if registered {
                let source = """
                    callback.register('process_input_buffer',function(line)
                        state.read(line)
                        state.read(line)
                        return line
                    end)
                    """
                try doc.execute(Array(source.utf8), generation: generation)
            }
            let arena = ArenaProbe(doc)
            let input = Array(repeating: UInt8(65), count: 9000)
            let filter = {
                try doc.filterInputLine(input, generation: self.generation) { _, operation, values in
                    XCTAssertEqual(operation, self.read)
                    XCTAssertEqual(values, [.bytes(input)])
                    effects += 1
                    return []
                }
            }
            armed = true
            if let stop {
                if revoke {
                    refusal(.permission) { _ = try filter() }
                } else {
                    XCTAssertThrowsError(try filter()) { XCTAssertEqual($0 as? LuaError, supplied) }
                }
                refusal(.permission) { _ = try filter() }
                refusal(.permission) { try doc.execute([], generation: generation) }
                XCTAssertEqual(polls.count, stop)
                XCTAssertEqual(polls.last, effects)
                withExtendedLifetime(doc) { XCTAssertNil(arena.value) }
            } else {
                XCTAssertEqual(try filter(), input)
                XCTAssertEqual(effects, registered ? 2 : 0)
            }
            return polls
        }
        for registered in [false, true] {
            let success = try sample(registered: registered)
            XCTAssertGreaterThanOrEqual(success.count, 2)
            XCTAssertEqual(success.first, 0)
            XCTAssertEqual(success.last, registered ? 2 : 0)
            for count in 1...success.count {
                for revoke in [false, true] {
                    XCTAssertEqual(try sample(stop: count, revoke: revoke, registered: registered),
                                   Array(success.prefix(count)))
                }
            }
        }
    }

    func testStaleAndReentrantCallsCannotStartOrCountAChunk() throws {
        var polls = 0
        var armed = false
        weak var active: LuaDocument?
        let doc = make([read]) {
            polls += 1
            if armed, let active {
                self.refusal(.permission) { _ = try active.filterInputLine([], generation: self.generation) }
                self.refusal(.permission) { try active.execute([], generation: self.generation) }
            }
        }
        active = doc
        let source = "callback.register('process_input_buffer',function(line) state.read(); return line end)"
        try doc.execute(Array(source.utf8), generation: generation)
        let prior = polls
        refusal(.permission) {
            _ = try doc.filterInputLine([], generation: generation + 1) { _, _, _ in
                XCTFail("stale callback dispatched")
                return []
            }
        }
        XCTAssertEqual(polls, prior)
        armed = true
        var calls = 0
        XCTAssertEqual(try doc.filterInputLine([], generation: generation) { _, _, _ in
            let before = polls
            calls += 1
            self.refusal(.permission) { _ = try doc.filterInputLine([], generation: self.generation) }
            self.refusal(.permission) { _ = try doc.evaluate([], generation: self.generation) }
            XCTAssertEqual(polls, before)
            return []
        }, [])
        armed = false
        XCTAssertEqual(calls, 1)
        XCTAssertThrowsError(try doc.execute(Array("bad()".utf8), generation: generation)) {
            XCTAssertEqual(($0 as? LuaError)?.chunk, 2)
        }
    }

    func testJobsWithSameGenerationDoNotShareRegistrationsOrHandlers() throws {
        final class Owner {
            let tag: UInt8
            init(_ tag: UInt8) { self.tag = tag }
        }
        let doc = make([read])
        let other = make([read])
        weak var registrationOwner: Owner?
        do {
            let owner = Owner(1)
            registrationOwner = owner
            let source = "local read=state.read; callback.register('process_input_buffer',function(line) return read(line) end)"
            try doc.execute(Array(source.utf8), generation: generation) { _, _, _ in
                XCTFail("script did not call a host operation")
                return [.bytes([owner.tag])]
            }
        }
        XCTAssertNil(registrationOwner)
        XCTAssertEqual(try other.filterInputLine([120], generation: generation), [120])
        for tag in [65, 66] as [UInt8] {
            weak var firingOwner: Owner?
            do {
                let owner = Owner(tag)
                firingOwner = owner
                XCTAssertEqual(try doc.filterInputLine([120], generation: generation) { gen, operation, args in
                    XCTAssertEqual(gen, self.generation)
                    XCTAssertEqual(operation, self.read)
                    XCTAssertEqual(args, [.bytes([120])])
                    return [.bytes([owner.tag])]
                }, [tag])
            }
            XCTAssertNil(firingOwner)
        }
        let arena = ArenaProbe(doc)
        doc.invalidate()
        withExtendedLifetime(doc) { XCTAssertNil(arena.value) }
        refusal(.permission) { _ = try doc.filterInputLine([120], generation: generation) }
        XCTAssertEqual(try other.filterInputLine([120], generation: generation), [120])
    }

    func testRegistrationAndFiringUseCumulativeBudgets() throws {
        let source = """
            local name="process_input_buffer"
            local function cycle(line)
                callback.register(name,false)
                callback.register(name,cycle)
                return line
            end
            callback.register(name,cycle)
            """
        for (work, bytes, reason) in [(4_000, 1_048_576, "Lua work limit exceeded"),
                                      (200_000, 45_000, "Lua allocation limit exceeded")] {
            let doc = make(work: work, bytes: bytes)
            try doc.execute(Array(source.utf8), generation: generation)
            var successes = 0
            do {
                for _ in 0..<200 {
                    let result = try doc.filterInputLine([65], generation: generation)
                    XCTAssertEqual(result, [65])
                    successes += 1
                }
                XCTFail("repeated firings should exhaust the budget")
            } catch let issue as LuaError {
                XCTAssertEqual(issue.stage, .limit)
                XCTAssertEqual(issue.message, reason)
            }
            XCTAssertGreaterThan(successes, 0)
            refusal(.permission) { _ = try doc.filterInputLine([], generation: generation) }
        }

        let unregistered = make(work: 400)
        for _ in 0..<100 {
            XCTAssertEqual(try unregistered.filterInputLine([128], generation: generation), [128])
        }
        refusal(.limit) {
            for _ in 0..<100 { _ = try unregistered.filterInputLine([128], generation: generation) }
        }
        refusal(.permission) { _ = try unregistered.filterInputLine([], generation: generation) }
    }
}
