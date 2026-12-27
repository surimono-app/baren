import XCTest
import BarenLua

final class DocumentTests: XCTestCase {
    private func document(work: Int = 160_000, bytes: Int = 2 * 1_048_576,
                          checkpoint: @escaping () throws -> Void = {}) -> LuaDocument {
        LuaDocument(generation: 7, work: work, bytes: bytes, checkpoint: checkpoint)
    }

    private func issues(_ stage: LuaError.Stage, _ run: () throws -> [LuaScalar],
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try run(), file: file, line: line) { error in
            XCTAssertEqual((error as? LuaError)?.stage, stage, file: file, line: line)
        }
    }

    func testScalarInterfaceKeepsBytesAndReturnCount() throws {
        XCTAssertEqual(LuaDocument.languageVersion, "5.3.6")
        XCTAssertEqual(LuaDocument.interfaceVersion, 1)
        let document = document()
        let echo = Array("return ...".utf8)
        let values: [LuaScalar] = [
            .none, .boolean(false), .integer(.min), .integer(.max), .float(-0.0), .bytes([0, 255, 65]), .none
        ]
        XCTAssertEqual(try document.evaluate(echo, generation: 7), [])
        let result = try document.evaluate(echo, generation: 7, arguments: values)
        XCTAssertEqual(result, values)
        guard case .float(let zero) = result.dropFirst(4).first else { return XCTFail("missing real") }
        XCTAssertEqual(zero.bitPattern, (-0.0).bitPattern)
        XCTAssertEqual(try document.evaluate(Array("return (...), ...".utf8), generation: 7,
                                             arguments: [.integer(42), .none]), [.integer(42), .integer(42), .none])
    }

    func testStaleDocumentCannotRunOrPublish() throws {
        var polls = 0
        let document = document { polls += 1 }
        let source = Array("return 6 * 7".utf8)
        issues(.permission) { try document.evaluate(source, generation: 6) }
        XCTAssertEqual(polls, 0)
        XCTAssertEqual(try document.evaluate(source, generation: 7), [.integer(42)])
        let count = polls
        var next: LuaDocument?
        var progress = 0
        next = self.document {
            progress += 1
            if progress == count { next?.invalidate() }
        }
        defer { next = nil }
        let current = try XCTUnwrap(next)
        issues(.permission) { try current.evaluate(source, generation: 7) }
        XCTAssertEqual(progress, count)
        issues(.permission) { try current.evaluate(source, generation: 7) }
        XCTAssertEqual(progress, count)
    }

    func testNoReentryDuringHostCheck() throws {
        var nested: LuaDocument?
        var blocked = false
        nested = document {
            guard !blocked, let job = nested else { return }
            blocked = true
            self.issues(.permission) { try job.evaluate(Array("return true".utf8), generation: 7) }
        }
        defer { nested = nil }
        let job = try XCTUnwrap(nested)
        XCTAssertEqual(try job.evaluate(Array("return 7".utf8), generation: 7), [.integer(7)])
        XCTAssertTrue(blocked)
    }

    func testHostAbortStopsCurrentAndSubsequentEvaluations() throws {
        final class Stop: Error, Sendable {}
        let signal = Stop()
        var count = 0
        let document = document {
            count += 1
            if count == 5 { throw signal }
        }
        XCTAssertThrowsError(try document.evaluate(Array("while true do end".utf8), generation: 7)) { error in
            XCTAssertTrue((error as? Stop) === signal)
        }
        XCTAssertEqual(count, 5)
        issues(.permission) { try document.evaluate(Array("return 1".utf8), generation: 7) }
    }

    func testNoAmbientLibrariesOrLeakedReferences() throws {
        let job = document()
        let names = "io,os,require,load,package,debug,socket,tex,token,node,callback"
        let absent = try job.evaluate(Array(("return " + names).utf8), generation: 7)
        XCTAssertEqual(absent, Array(repeating: .none, count: 11))
        for text in ["return 1, {}", "return function() end", "local t={}; t.self=t; return t"] {
            issues(.permission) { try job.evaluate(Array(text.utf8), generation: 7) }
        }
        issues(.runtime) { try job.evaluate(Array("x=8; return 1//0".utf8), generation: 7) }
        XCTAssertEqual(try job.evaluate(Array("return x".utf8), generation: 7), [.none])
        XCTAssertEqual(try job.evaluate(Array("x=6".utf8), generation: 7), [])
        XCTAssertEqual(try job.evaluate(Array("return x".utf8), generation: 7), [.none])
    }

    func testUnsupportedChunksStopBeforeExecution() throws {
        let job = document()
        for input in ["\u{1b}Lua", "do goto leave end", "while false do ::leave:: end"] {
            issues(.unsupported) { try job.evaluate(Array(input.utf8), generation: 7) }
        }
        let ordinary = Array("-- goto a\nreturn '::a::', '\\027Lua'".utf8)
        XCTAssertEqual(try job.evaluate(ordinary, generation: 7),
                       [.bytes(Array("::a::".utf8)), .bytes([0x1b, 76, 117, 97])])
    }

    func testBudgetsAreSharedAndReferencesDieAfterEachChunk() throws {
        let source = Array("local a={}; a.self=a; return 42".utf8)
        for job in [document(work: 800), document(bytes: 64 * 1024)] {
            var runs = 0
            while runs < 40 {
                do {
                    let result = try job.evaluate(source, generation: 7)
                    XCTAssertEqual(result, [.integer(42)])
                    runs += 1
                } catch let problem as LuaError {
                    XCTAssertEqual(problem.stage, .limit)
                    break
                }
            }
            XCTAssertGreaterThan(runs, 1)
            XCTAssertLessThan(runs, 40)
            issues(.limit) { try job.evaluate(source, generation: 7) }
        }
    }

    func testInputResultAndStackLimits() {
        let echo = Array("return ...".utf8)
        issues(.limit) { try document().evaluate(echo, generation: 7, arguments: Array(repeating: .none, count: 4097)) }
        issues(.limit) { try document().evaluate(echo, generation: 7, arguments: [.bytes(Array(repeating: 65, count: 1_048_577))]) }
        issues(.limit) { try document().evaluate(Array(repeating: 32, count: 1_048_576), generation: 7) }
        let argument = LuaScalar.bytes(Array(repeating: 42, count: 8192))
        issues(.limit) {
            try document(bytes: 28 * 1024).evaluate(Array("local a=...; return a,a,a,a".utf8),
                                                  generation: 7, arguments: [argument])
        }
        for text in ["local function f() return f() end; return f()",
                     "return " + String(repeating: "1+", count: 300) + "1",
                     String(repeating: "do ", count: 90) + String(repeating: "end ", count: 90),
                     "local function all() return false end; for _ in all do end",
                     "local t={}; function t:f() return self:f() end; return t:f()",
                     "for i=1,1,0 do end"] {
            issues(.limit) { try document().evaluate(Array(text.utf8), generation: 7) }
        }
    }

    func testValuesAtTheDocumentLimits() throws {
        let echo = Array("return ...".utf8)
        func job() -> LuaDocument {
            document(work: 8_000_000, bytes: 16 * 1_048_576)
        }
        let many = Array(repeating: LuaScalar.none, count: 4096)
        XCTAssertEqual(try job().evaluate(echo, generation: 7, arguments: many), many)
        issues(.limit) {
            try job().evaluate(Array("return 1,...".utf8), generation: 7, arguments: many)
        }
        let bytes = LuaScalar.bytes(Array(repeating: 0, count: 1_048_576))
        XCTAssertEqual(try job().evaluate(echo, generation: 7, arguments: [bytes]), [bytes])
        XCTAssertEqual(try job().evaluate(Array(repeating: 32, count: 1_048_575), generation: 7), [])
        func nested(_ depth: Int) -> [UInt8] {
            Array(("return " + String(repeating: "(", count: depth)
                   + "1" + String(repeating: ")", count: depth)).utf8)
        }
        // The outer block and the innermost expression each take one level.
        XCTAssertEqual(try job().evaluate(nested(46), generation: 7), [.integer(1)])
        issues(.limit) { try job().evaluate(nested(47), generation: 7) }
        func chain(_ terms: Int) -> [UInt8] {
            Array(("return " + Array(repeating: "1", count: terms).joined(separator: "+")).utf8)
        }
        XCTAssertEqual(try job().evaluate(chain(47), generation: 7), [.integer(47)])
        issues(.limit) { try job().evaluate(chain(48), generation: 7) }
    }

    func testNumericConversionBoundsAndPadding() throws {
        let source = Array("return (...) + 0".utf8)
        let padding = String(repeating: " ", count: 4096)
        let number = String(repeating: "0", count: 1023) + "1"
        let argument = LuaScalar.bytes(Array((padding + number + padding).utf8))
        XCTAssertEqual(try document().evaluate(source, generation: 7, arguments: [argument]), [.float(1)])
        let large = LuaScalar.bytes(Array(("0" + number).utf8))
        for program in ["return (...) + 0", "return 1 & (...)", "for x=1,... do return x end", "return -(...)"] {
            issues(.limit) {
                try document().evaluate(Array(program.utf8), generation: 7, arguments: [large])
            }
        }
        let identifier = String(repeating: "s", count: 256)
        let text = "local " + identifier + "=" + number + "; return " + identifier
        XCTAssertEqual(try document().evaluate(Array(text.utf8), generation: 7), [.integer(1)])
        for bad in ["return 0" + number, "return " + identifier + "a"] {
            issues(.limit) { try document().evaluate(Array(bad.utf8), generation: 7) }
        }
    }

    func testFirstErrorPrecedesUnreadInput() throws {
        let broken = "return \"\\q\""
        let text = Array(("local = 1\n" + broken).utf8)
        XCTAssertThrowsError(try document().evaluate(text, generation: 7)) { error in
            let diagnostic = error as? LuaError
            XCTAssertEqual(diagnostic?.line, 1)
            XCTAssertEqual(diagnostic?.stage, .syntax)
            XCTAssertTrue(diagnostic?.message.contains("<name> expected") == true)
        }
        issues(.unsupported) {
            try document().evaluate(Array(("goto here\n" + broken).utf8), generation: 7)
        }
        // A first-token lookahead in a constructor must still report the
        // lexer error before trying to run earlier statements.
        issues(.syntax) {
            try document().evaluate(Array("a=3//0; return {x\n\"\\q\"}".utf8), generation: 7)
        }
    }

    func testFreshClosureIdentity() throws {
        let source = """
            local function new() return function() end end
            local a, b = new(), new()
            local t = { [a]=1, [b]=2 }
            return a==a, a==b, t[a], t[b]
            """
        XCTAssertEqual(try document().evaluate(Array(source.utf8), generation: 7),
                       [.boolean(true), .boolean(false), .integer(1), .integer(2)])
    }

    func testAbortWhileScanningAndBeforePublication() throws {
        final class Stop: Error, Sendable {}
        let padding = String(repeating: " ", count: 32 * 1024)
        let probes: [(String, [LuaScalar])] = [
            ("--[[" + padding + "]]\nreturn 1", []),
            ("return (...) + 0", [.bytes(Array((padding + "7" + padding).utf8))])
        ]
        for (program, arguments) in probes {
            let source = Array(program.utf8)
            var count = 0
            _ = try document(work: 1_000_000) { count += 1 }
                .evaluate(source, generation: 7, arguments: arguments)
            // Both scans must offer many opportunities to stop. Check an
            // interior poll and the last one before publishing the result.
            XCTAssertGreaterThan(count, 32)
            for target in [count / 2, count] {
                var polls = 0
                let stop = Stop()
                let job = document(work: 1_000_000) {
                    polls += 1
                    if polls == target { throw stop }
                }
                XCTAssertThrowsError(try job.evaluate(source, generation: 7, arguments: arguments)) {
                    XCTAssertTrue(($0 as? Stop) === stop)
                }
                issues(.permission) { try job.evaluate(Array("return 1".utf8), generation: 7) }
                XCTAssertEqual(polls, target)
            }
        }
    }

    func testNaNSignSurvivesScalarBoundary() throws {
        let source = Array("return 0/0, -(0/0)".utf8)
        let values = try document().evaluate(source, generation: 7)
        XCTAssertEqual(values.count, 2)
        for (value, sign) in zip(values, [FloatingPointSign.minus, .plus]) {
            guard case .float(let d) = value else { return XCTFail("missing NaN") }
            XCTAssertTrue(d.isNaN)
            XCTAssertEqual(d.sign, sign)
        }
    }
}
