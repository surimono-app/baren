import XCTest
import BarenLua

final class OperationTests: XCTestCase {
    private let read = LuaOperation(library: "state", member: "read")
    private let write = LuaOperation(library: "state", member: "write")

    private func make(_ operations: [LuaOperation]? = nil, lifetime: LuaDocument.Lifetime = .document,
                      checkpoint: @escaping () throws -> Void = {}) -> LuaDocument {
        LuaDocument(generation: 12, work: 8_000_000, bytes: 16 * 1_048_576, lifetime: lifetime,
                    operations: operations ?? [read, write], checkpoint: checkpoint)
    }

    private func refusal(_ stage: LuaError.Stage, file: StaticString = #filePath, line: UInt = #line,
                         _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), file: file, line: line) {
            XCTAssertEqual(($0 as? LuaError)?.stage, stage, String(describing: $0), file: file, line: line)
        }
    }

    func testExplicitScalarCallsIncludeHolesByteStringsAndMultipleResults() throws {
        let doc = make()
        var order: [LuaOperation] = []
        let input: [LuaScalar] = [.none, .boolean(false), .integer(.min), .bytes([255, 0, 1]), .float(2.5)]
        let source = """
        local function call(...) return state.write(state.read(...)) end
        return state.hidden, io, os, debug, require, call(...)
        """
        let result = try doc.evaluate(Array(source.utf8), generation: 12, arguments: input) { gen, op, values in
            XCTAssertEqual(gen, 12)
            XCTAssertEqual(values, self.read == op ? input : Array(input.reversed()))
            order.append(op)
            return Array(values.reversed())
        }
        XCTAssertEqual(order, [read, write])
        XCTAssertEqual(result, Array(repeating: .none, count: 5) + input)
    }

    func testNoImplicitOperationsOrReferencesAcrossBoundary() throws {
        let empty = make([])
        let values = try empty.evaluate(Array("return state, io, package, _G".utf8), generation: 12)
        XCTAssertEqual(values, [.none, .none, .none, .none])
        for expr in ["state", "state.read", "{}", "function() end"] {
            refusal(.permission) {
                _ = try make().evaluate(Array("return \(expr)".utf8), generation: 12)
            }
            refusal(.permission) {
                try make().execute(Array("state.write(1,\(expr))".utf8), generation: 12) { _, _, _ in
                    XCTFail("reference reached owner")
                    return []
                }
            }
        }
    }

    func testAliasUsesCurrentHandlerEvenWhenLibraryHasBeenReplaced() throws {
        final class Owner { let value: Int64 = 1 }
        weak var retained: Owner?
        let doc = make()
        do {
            let owner = Owner()
            retained = owner
            let chunk = """
            saved=state.read
            methods={[saved]=17}
            function replay() return saved() end
            state.read=state.write
            state=nil
            return saved()
            """
            let result = try doc.evaluate(Array(chunk.utf8), generation: 12) { _, op, _ in
                XCTAssertEqual(op, self.read)
                return [.integer(owner.value)]
            }
            XCTAssertEqual(result, [.integer(1)])
        }
        XCTAssertNil(retained)
        let result = try doc.evaluate(Array("return state,methods[saved],replay()".utf8), generation: 12) {
            _, op, _ in
            XCTAssertEqual(op, self.read)
            return [.integer(2)]
        }
        XCTAssertEqual(result, [.none, .integer(17), .integer(2)])
        XCTAssertThrowsError(try doc.execute(Array("replay()".utf8), generation: 12)) {
            XCTAssertEqual(($0 as? LuaError)?.stage, .permission)
            XCTAssertEqual(($0 as? LuaError)?.chunk, 1)
            XCTAssertEqual(($0 as? LuaError)?.line, 3)
        }
    }

    func testMethodsAreValuesWithDistinctIdentitiesAndLiveReplacement() throws {
        let doc = make()
        let source = """
        local read=state.read
        local t={[read]=7,[state.write]=8}
        local a=read==state.read and read~=state.write
        state.read=function() return 19 end
        return a,t[read],t[state.write],t[state.read],state.read(),read()
        """
        let result = try doc.evaluate(Array(source.utf8), generation: 12) { _, op, _ in
            XCTAssertEqual(op, self.read)
            return [.integer(23)]
        }
        XCTAssertEqual(result, [.boolean(true), .integer(7), .integer(8), .none, .integer(19), .integer(23)])
        refusal(.permission) {
            try make().execute(Array("state:read()".utf8), generation: 12) { _, _, _ in
                XCTFail("implicit table receiver crossed the boundary")
                return []
            }
        }
    }

    func testGenerationReentryAndRevocationDuringOperation() throws {
        let doc = make()
        let source = Array("state.write(); state.write()".utf8)
        var calls = 0
        refusal(.permission) {
            try doc.execute(source, generation: 11) { _, _, _ in calls += 1; return [] }
        }
        XCTAssertEqual(calls, 0)
        refusal(.permission) {
            try doc.execute(source, generation: 12) { _, _, _ in
                calls += 1
                self.refusal(.permission) { try doc.execute(source, generation: 12) }
                doc.invalidate()
                return [.integer(1)]
            }
        }
        XCTAssertEqual(calls, 1)
        refusal(.permission) { try doc.execute([], generation: 12) }
    }

    func testHostErrorsPreserveIdentityAndPreventFurtherEffects() throws {
        final class Failure: Error, Sendable {}
        for lifetime in [LuaDocument.Lifetime.chunk, .document] {
            let doc = make(lifetime: lifetime)
            let failure = Failure()
            XCTAssertThrowsError(try doc.execute(Array("state.read()".utf8), generation: 12) { _, _, _ in
                throw failure
            }) { XCTAssertTrue(($0 as? Failure) === failure) }
            refusal(.permission) { try doc.execute([], generation: 12) }
            let second = make(lifetime: lifetime)
            var writes = 0
            refusal(.runtime) {
                try second.execute(Array("state.write(); bad()".utf8), generation: 12) { _, _, _ in
                    writes += 1
                    return []
                }
            }
            XCTAssertEqual(writes, 1)
            refusal(.permission) { try second.execute([], generation: 12) }
        }
    }

    func testCheckpointsBeforeAndAfterCalls() throws {
        enum Cancel: Error { case expired }
        var revoke = false
        var count = 0
        let doc = make { if revoke { throw Cancel.expired } }
        let input = Array("state.write(); state.write()".utf8)
        XCTAssertThrowsError(try doc.execute(input, generation: 12) { _, _, _ in
            count += 1
            revoke = true
            return [.integer(9)]
        }) { XCTAssertEqual($0 as? Cancel, .expired) }
        XCTAssertEqual(count, 1)
        refusal(.permission) { try doc.execute([], generation: 12) }
    }

    func testRegistrationAndOutputBounds() throws {
        for name in ["", "9invalid", "a.b", "a\u{0}b", "é", String(repeating: "a", count: 65)] {
            refusal(.permission) {
                try make([LuaOperation(library: name, member: "ok")]).execute([], generation: 12)
            }
            refusal(.permission) {
                try make([LuaOperation(library: "ok", member: name)]).execute([], generation: 12)
            }
        }
        refusal(.permission) { try make([read, read]).execute([], generation: 12) }
        let names = (0..<256).map { LuaOperation(library: "group_1", member: "get\($0)") }
        try make(names).execute([], generation: 12)
        refusal(.limit) { try make(names + [write]).execute([], generation: 12) }
        for result: [LuaScalar] in [Array(repeating: .none, count: 4097),
                                    [.bytes(Array(repeating: 7, count: 1_048_577))]] {
            refusal(.limit) {
                try make().execute(Array("return state.read()".utf8), generation: 12) { _, _, _ in result }
            }
        }
    }

    func testNamesAtTheByteLimitAndFreshTablesBetweenChunks() throws {
        let name = "_" + String(repeating: "6", count: 63)
        let entry = LuaOperation(library: name, member: "end")
        let doc = make([entry], lifetime: .chunk)
        let input = Array("""
        local f=\(name)["end"]
        \(name)=nil
        return f()
        """.utf8)
        for index: Int64 in [1, 2] {
            let values = try doc.evaluate(input, generation: 12) { _, op, _ in
                XCTAssertEqual(op, entry)
                return [.integer(index)]
            }
            XCTAssertEqual(values, [.integer(index)])
        }
    }

    func testAHostErrorCannotBeAttributedToALuaFunction() throws {
        let doc = make()
        try doc.execute(Array("function invoke() return state.read() end".utf8), generation: 12)
        let other = make([], lifetime: .chunk)
        var issue: LuaError?
        do {
            try other.execute(Array("bad()".utf8), generation: 12)
        } catch let error as LuaError {
            issue = error
        }
        let original = try XCTUnwrap(issue)
        XCTAssertThrowsError(try doc.execute(Array("invoke()".utf8), generation: 12) { _, _, _ in
            throw original
        }) { XCTAssertEqual($0 as? LuaError, original) }
        refusal(.permission) { try doc.execute([], generation: 12) }
    }

    func testArgumentLimitRefusesEffectsAndFailedHandlersAreReleased() throws {
        final class Owner {}
        weak var retained: Owner?
        let doc = make()
        do {
            let owner = Owner()
            retained = owner
            let source = Array("state.write(state.read(),state.read())".utf8)
            refusal(.limit) {
                try doc.execute(source, generation: 12) { _, op, _ in
                    XCTAssertTrue(owner === retained)
                    XCTAssertEqual(op, self.read)
                    return Array(repeating: .none, count: 4096)
                }
            }
        }
        XCTAssertNil(retained)
        refusal(.permission) { try doc.execute([], generation: 12) }
    }

    func testOperationValuesConsumeCumulativeWorkAndAllocation() throws {
        let data = LuaScalar.bytes(Array(repeating: 65, count: 65_536))
        let source = Array("state.write(state.read())".utf8)
        for lifetime in [LuaDocument.Lifetime.chunk, .document] {
            for (work, bytes, reason) in [(350_000, 4_000_000, "Lua work limit exceeded"),
                                          (4_000_000, 350_000, "Lua allocation limit exceeded")] {
                let doc = LuaDocument(generation: 12, work: work, bytes: bytes, lifetime: lifetime,
                                      operations: [read, write], checkpoint: {})
                var reads = 0
                var writes = 0
                let handle: LuaHandler = { _, operation, arguments in
                    if operation == self.read {
                        reads += 1
                        return [data]
                    }
                    XCTAssertEqual(operation, self.write)
                    XCTAssertEqual(arguments, [data])
                    writes += 1
                    return []
                }
                // A round trip charges the bytes in both directions.
                try doc.execute(source, generation: 12, using: handle)
                try doc.execute(source, generation: 12, using: handle)
                XCTAssertThrowsError(try doc.execute(source, generation: 12, using: handle)) { error in
                    XCTAssertEqual((error as? LuaError)?.stage, .limit)
                    XCTAssertEqual((error as? LuaError)?.message, reason)
                }
                XCTAssertEqual(reads, 3)
                XCTAssertEqual(writes, 2)
                refusal(.permission) { try doc.execute(source, generation: 12, using: handle) }
                XCTAssertEqual(reads, 3)
            }
        }
    }

    func testCancellationAndRevocationAtEveryOperationCheckpoint() throws {
        enum Stop: Error { case cancelled }
        let source = Array("for i=1,4 do state.write(i) end".utf8)
        func run(_ lifetime: LuaDocument.Lifetime, _ operations: [LuaOperation],
                 stop: Int?, revoke: Bool) throws -> [Int] {
            var effects = 0
            var trace: [Int] = []
            weak var active: LuaDocument?
            let doc = make(operations, lifetime: lifetime) {
                trace.append(effects)
                if trace.count == stop {
                    if revoke { active?.invalidate() }
                    else { throw Stop.cancelled }
                }
            }
            active = doc
            let handle: LuaHandler = { _, _, values in
                effects += 1
                XCTAssertEqual(values, [.integer(Int64(effects))])
                return []
            }
            if let stop {
                if revoke {
                    refusal(.permission) { try doc.execute(source, generation: 12, using: handle) }
                } else {
                    XCTAssertThrowsError(try doc.execute(source, generation: 12, using: handle)) {
                        XCTAssertEqual($0 as? Stop, .cancelled)
                    }
                }
                refusal(.permission) { try doc.execute(source, generation: 12, using: handle) }
                XCTAssertEqual(trace.count, stop)
                XCTAssertEqual(trace.last, effects)
            } else {
                try doc.execute(source, generation: 12, using: handle)
                XCTAssertEqual(effects, 4)
            }
            return trace
        }
        // A longer list also polls partway through registration.
        let additional = (0..<7).map { LuaOperation(library: "state", member: "op" + String($0)) }
        for lifetime in [LuaDocument.Lifetime.chunk, .document] {
            for operations in [[write], additional + [write]] {
                let all = try run(lifetime, operations, stop: nil, revoke: false)
                XCTAssertEqual(all.first, 0)
                XCTAssertEqual(all.last, 4)
                // Each pair of successive effects has a poll after the first
                // dispatch and another before the next one.
                for n in 1...3 { XCTAssertGreaterThanOrEqual(all.filter { $0 == n }.count, 2) }
                for i in all.indices {
                    for revoke in [false, true] {
                        let actual = try run(lifetime, operations, stop: i + 1, revoke: revoke)
                        XCTAssertEqual(actual, Array(all.prefix(i + 1)))
                    }
                }
            }
        }
    }

    func testOperationErrorsUseTheLineAndChunkThatDefineTheCaller() throws {
        for passesTable in [false, true] {
            let doc = make([read])
            let argument = passesTable ? "{}" : ""
            let definition = "\nfunction f() return state.read(" + argument + ") end"
            try doc.execute(Array(definition.utf8), generation: 12)
            var calls = 0
            let handle: LuaHandler = { _, _, _ in
                calls += 1
                return Array(repeating: .none, count: 4097)
            }
            XCTAssertThrowsError(try doc.execute(Array("f()".utf8), generation: 12, using: handle)) {
                let error = $0 as? LuaError
                XCTAssertEqual(error?.stage, passesTable ? .permission : .limit)
                XCTAssertEqual(error?.line, 2)
                XCTAssertEqual(error?.chunk, 1)
            }
            refusal(.permission) { try doc.execute([], generation: 12) }
            XCTAssertEqual(calls, passesTable ? 0 : 1)
        }
    }

    func testOperationAsGenericIteratorKeepsItsControlValue() throws {
        let doc = make([read])
        let source = Array("""
        local total=0
        for a,b in state.read,12,nil do
            a=99
            total=total+b
        end
        return total
        """.utf8)
        var calls: [[LuaScalar]] = []
        let result = try doc.evaluate(source, generation: 12) { _, operation, arguments in
            XCTAssertEqual(operation, self.read)
            calls.append(arguments)
            switch calls.count {
            case 1: return [.boolean(false), .integer(7)]
            case 2: return [.integer(3), .integer(10)]
            default: return [.none, .integer(99)]
            }
        }
        XCTAssertEqual(calls, [[.integer(12), .none], [.integer(12), .boolean(false)],
                               [.integer(12), .integer(3)]])
        XCTAssertEqual(result, [.integer(17)])
    }

    func testParseAndInputFailuresCloseDocumentsWithOperations() throws {
        let malformed = Array("local =".utf8)
        for lifetime in [LuaDocument.Lifetime.chunk, .document] {
            let doc = make([read, read], lifetime: lifetime)
            refusal(.syntax) { try doc.execute(malformed, generation: 12) }
            refusal(.permission) { try doc.execute([], generation: 12) }
            let fresh = make([read], lifetime: lifetime)
            refusal(.limit) {
                _ = try fresh.evaluate([], generation: 12, arguments: Array(repeating: .none, count: 4097))
            }
            refusal(.permission) { try fresh.execute([], generation: 12) }
        }
    }

    func testLibraryNamedEnvironmentIsAnEntryInTheGlobalTable() throws {
        let name = LuaOperation(library: "_ENV", member: "read")
        let doc = make([name])
        let source = Array("return _ENV.read,_ENV._ENV.read()".utf8)
        let result = try doc.evaluate(source, generation: 12) { _, operation, _ in
            XCTAssertEqual(operation, name)
            return [.integer(7)]
        }
        XCTAssertEqual(result, [.none, .integer(7)])
    }
}
