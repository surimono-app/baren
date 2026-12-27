import BarenLua
import XCTest

final class LanguageTests: XCTestCase {
    func testReferenceExamples() throws {
        for examples in Example.groups {
            for example in examples {
                if let failure = try example.mismatch() { XCTFail(failure) }
            }
        }
    }

    func testDeferredReadsAndLoopInstructions() throws {
        let index = "attempt to index"
        let call = "attempt to call"
        let cases: [(String, Int, String)] = [
            ("local t\nlocal r={\n t.x,\n}", 4, index),
            ("local t\nreturn {\n t.x\n ; k=0\n}", 4, index),
            ("local t\nreturn {\n k=\n t.x\n, \n}", 4, index),
            ("local t\nlocal function f() end\nf(\n t.x\n)", 5, index),
            ("local x\nreturn ((x.y\n)\n)", 3, index),
            ("local t\nif t.x\nthen end", 3, index),
            ("local t\nif false then elseif t.x\nthen\n end", 3, index),
            ("local f\nreturn {f\n()}", 3, call),
            ("local f\nreturn {f[[a\nb]]}", 3, call),
            ("local f\nreturn {k=f\n()}", 2, call),
            ("for i=1,\nfalse do end", 2, "'for' limit"),
            ("for i=1,\n3,\ntrue\ndo end", 4, "'for' step"),
            ("for i=nil,\n3,\n4\ndo end", 4, "'for' initial"),
            ("for x\n in\n nil do end", 3, call)
        ]
        for (source, line, part) in cases {
            let example = Example(source, source, .error(.runtime, line, part))
            if let failure = try example.mismatch() { XCTFail(failure) }
        }
    }

    func testListSlotsAndTableFlushes() throws {
        func sequence(_ n: Int) -> String {
            Array(repeating: "1", count: n).joined(separator: ",")
        }
        let cases: [(String, Int, String, Int, [LuaScalar])] = [
            ("return ", 254, "", 1, Array(repeating: .integer(1), count: 254)),
            ("local a=", 254, "\nreturn a", 2, [.integer(1)]),
            ("local a\na=", 253, "\nreturn a", 3, [.integer(1)]),
            ("return (function(...) return 2 end)(", 253, ")", 1, [.integer(2)]),
            ("local function f(...) return 2 end\nreturn f(", 252, ")", 2, [.integer(2)]),
            ("local t={m=function(self,...) return 2 end}\nreturn t:m(", 251, ")", 2, [.integer(2)])
        ]
        for (start, n, end, line, values) in cases {
            let valid = Example(start, start + sequence(n) + end, .values(values))
            if let failure = try valid.mismatch() { XCTFail(failure) }
            let invalid = Example(start, start + sequence(n + 1) + end,
                                  .error(.syntax, line, "too many registers"))
            if let failure = try invalid.mismatch() { XCTFail(failure) }
        }
        let table = Example("flush", "return ({" + sequence(300) + "})[1]", .values([.integer(1)]))
        if let failure = try table.mismatch() { XCTFail(failure) }
    }

    func testUpvaluesAcrossFunctions() throws {
        let first = (0..<160).map { "u\($0)" }
        let second = (0..<95).map { "v\($0)" }
        let uses = (first + second).map { "sink=" + $0 }.joined(separator: " ")
        let start = """
            local \(first.joined(separator: ","))
            local f = function()
              local \(second.joined(separator: ","))
              return function()
                local sink
            """
        let end = " return 7 end end return f()()"
        let valid = Example("255 captures", start + "\n" + uses + end, .values([.integer(7)]))
        if let failure = try valid.mismatch() { XCTFail(failure) }
        let extra = uses + "\nsink=global" + end
        let implicit = Example("extra _ENV", start + "\n" + extra, .error(.syntax, 7, "too many upvalues"))
        if let failure = try implicit.mismatch() { XCTFail(failure) }
        let shadow = Example("shadow u0", start + "\nlocal u0 " + extra, .values([.integer(7)]))
        if let failure = try shadow.mismatch() { XCTFail(failure) }
    }

    func testAssignmentSlotBoundaries() throws {
        let locals = "local " + (0..<120).map { "v\($0)" }.joined(separator: ",") + "\n"
        let slots = "too many registers"
        let levels = "too many C levels"
        func list(_ value: String, _ n: Int) -> String {
            Array(repeating: value, count: n).joined(separator: ",")
        }
        let lhs = list("v0", 135) + "=\n"
        let end = "\nreturn v0"
        let examples = [
            // With 120 locals, the last of 135 equal-length assignments
            // can use the local's own slot. Padding a short list needs one more.
            Example("direct", locals + lhs + list("1", 135) + end, .values([.integer(1)])),
            Example("spread", locals + lhs + list("1", 134) + ",..." + end, .values([.integer(1)])),
            Example("padding", locals + lhs + "2" + end, .error(.syntax, 4, slots)),
            Example("missing", locals + lhs + list("1", 134) + end, .error(.syntax, 4, slots)),
            Example("extra", locals + lhs + list("1", 136) + end, .error(.syntax, 3, slots)),
            Example("outer", "local x\nlocal function f()\n" + locals + list("v0", 134)
                    + ",x=\n" + list("1", 135) + "\nreturn v0,x end\nreturn f()", .error(.syntax, 6, slots)),
            Example("last legal target", "local v\n" + list("v", 199) + "=\n2\nreturn v", .values([.integer(2)])),
            Example("extra target", "local v\n" + list("v", 200) + "=\n2\nreturn v", .error(.syntax, 2, levels)),
            Example("nested targets", "local v\ndo\n" + list("v", 199) + "=\n2\nend\nreturn v",
                    .error(.syntax, 3, levels))
        ]
        for example in examples {
            if let failure = try example.mismatch() { XCTFail(failure) }
        }
    }

    func testLastSlotForClosuresAndBranches() throws {
        let locals = "local " + (0..<120).map { "v\($0)" }.joined(separator: ",") + "\nv1={}\n"
        func source(_ pending: Int, _ target: String, _ value: String) -> String {
            let lhs = String(repeating: "v0,", count: pending) + target
            let rhs = String(repeating: "1,", count: pending) + value
            return locals + lhs + "=\n" + rhs + "\nreturn 7"
        }
        // With 134 pending values only direct stores still fit. A closure
        // takes a slot at its own closing token, including inside parentheses.
        for (target, value, line) in [
            ("v0", "function() end", 5),
            ("v0", "true and (function() end)", 4),
            ("v0", "not not v0", 5),
            ("v0", "false and true", 4),
            ("g", "not (v0 and false)", 5),
            ("v1[1]", "not (v0 or true)", 5),
            ("g", "not not (v0 and false)", 5)
        ] {
            let ok = Example(value, source(133, target, value), .values([.integer(7)]))
            let bad = Example(value, source(134, target, value), .error(.syntax, line, "too many registers"))
            if let failure = try ok.mismatch() { XCTFail(failure) }
            if let failure = try bad.mismatch() { XCTFail(failure) }
        }
        for (target, value) in [("v0", "not (v0 and false)"), ("g", "not (true and false)")] {
            let ok = Example(target, source(134, target, value), .values([.integer(7)]))
            if let failure = try ok.mismatch() { XCTFail(failure) }
        }
    }

    func testArgumentEndAndExpressionStatements() throws {
        let call = "f(" + String(repeating: "1,", count: 253)
        let slots = "too many registers"
        let tests = [
            Example("open vararg", call + "...)\nreturn 7", .error(.syntax, 1, slots)),
            Example("vararg before delimiter", call + "...\nreturn 7", .error(.syntax, 2, slots)),
            Example("fixed argument", call + "1)\nreturn 7", .error(.syntax, 2, slots)),
            Example("fixed before delimiter", call + "1\nreturn 7", .error(.syntax, 2, "')' expected")),
            Example("read", "local x\nx\n", .error(.syntax, 3, "syntax error near <eof>")),
            Example("index", "t[1]\n", .error(.syntax, 2, "syntax error near <eof>")),
            Example("call on left", "f()=2", .error(.syntax, 1, "syntax error near '='")),
            Example("missing equals", "x,y", .error(.syntax, 1, "'=' expected"))
        ]
        for test in tests {
            if let failure = try test.mismatch() { XCTFail(failure) }
        }
    }

    func testImplicitCallArgumentDiagnostics() throws {
        func call(_ count: Int, _ last: String) -> String {
            "f(" + String(repeating: "1,", count: count) + last + ")\nreturn 7"
        }
        let slots = "too many registers"
        let tests = [
            Example("table start", call(253, "{\n}"), .error(.syntax, 1, slots)),
            Example("table before a bad field", call(253, "{\n'no"), .error(.syntax, 1, slots)),
            Example("table fits", call(252, "{\n}"), .error(.runtime, 1, "attempt to call")),
            Example("string", call(252, "g\"x\"\n"), .error(.syntax, 2, slots)),
            Example("method string", call(251, "t:m\"x\"\n"), .error(.syntax, 2, slots)),
            Example("token after string", call(252, "g\"x\"\n\"bad"), .error(.syntax, 2, "unfinished string")),
            Example("string fits", call(251, "g\"x\"\n"), .error(.runtime, 1, "attempt to call"))
        ]
        for test in tests {
            if let failure = try test.mismatch() { XCTFail(failure) }
        }
    }

    func testTemporaryOperandsInAssignment() throws {
        let locals = "local " + (0..<120).map { "v\($0)" }.joined(separator: ",") + "\ng=1;v0=2;v1=3\n"
        func source(_ pending: Int, _ value: String) -> String {
            locals + String(repeating: "v0,", count: pending) + "v0=\n"
                + String(repeating: "1,", count: pending) + value + "\nreturn 7"
        }
        for (value, slots, line) in [
            ("-g", 1, 5), ("g+1", 1, 4), ("g==1", 1, 4), ("1+g", 1, 5),
            ("g+g", 2, 5), ("v0..v1", 2, 5), ("v0..v1..v0", 3, 5)
        ] {
            let ok = Example(value, source(134 - slots, value), .values([.integer(7)]))
            let bad = Example(value, source(135 - slots, value), .error(.syntax, line, "too many registers"))
            if let failure = try ok.mismatch() { XCTFail(failure) }
            if let failure = try bad.mismatch() { XCTFail(failure) }
        }
        for value in ["v1*v0", "-v0", "v0==v1", "1+2"] {
            let ok = Example(value, source(134, value), .values([.integer(7)]))
            if let failure = try ok.mismatch() { XCTFail(failure) }
        }
    }

    func testShortCircuitLocalRead() throws {
        let start = "local x=3; local function f() x=9; return 5 end; "
        for condition in ["true and ", "nil or ", "false or ", "(1+2) and ", "not true or "] {
            let expression = condition + "x"
            let value = Example(condition, start + "return (" + expression + ")+f()", .values([.integer(14)]))
            if let failure = try value.mismatch() { XCTFail(failure) }
            let key = Example(condition, "local t={};" + start + "t[" + expression + "]=f();return t[3],t[9]",
                              .values([.none, .integer(5)]))
            if let failure = try key.mismatch() { XCTFail(failure) }
        }
        let cases = [
            Example("upvalue", start + "local function g()return (true and x)+f() end; return g()",
                    .values([.integer(8)])),
            Example("branch", start + "return ((1==1) and x)+f()", .values([.integer(8)])),
            Example("one value", "local function f()return 5,4 end;return true and f()", .values([.integer(5)])),
            Example("unreached", "return true or (1//0), false and (1.5|1)", .values([.boolean(true), .boolean(false)])),
            Example("concat", "return nil ..\n ((1+2) and \"a\"\n .. \"b\")", .error(.runtime, 3, "concatenate"))
        ]
        for example in cases {
            if let failure = try example.mismatch() { XCTFail(failure) }
        }
    }

    func testGuaranteedBranchStillRunsItsConditionOnce() throws {
        let source = """
            local log, x = "", 2
            local function p() log=log.."P" x=3 return false end
            local function q() log=log.."Q" x=4 return true end
            local function f() log=log.."F" x=9 return 5 end
            """
        let log = LuaScalar.bytes(Array("PF".utf8))
        let cases = [
            Example("live", source + "\nreturn ((p() or true) and x)+f(),log,x",
                    .values([.integer(14), log, .integer(9)])),
            Example("saved", source + "\nreturn ((p() or true) and (x+1))+f(),log,x",
                    .values([.integer(9), log, .integer(9)])),
            Example("upvalue", source + "\nlocal function g() return ((p() or true) and x)+f(),log,x end return g()",
                    .values([.integer(8), log, .integer(9)])),
            Example("nested", source + "\nreturn (((p() or true) and (q() or true)) and x)+f(),log,x",
                    .values([.integer(14), .bytes(Array("PQF".utf8)), .integer(9)])),
            Example("propagate error", "local function p() local x=nil; return x() end; " +
                    "local x=3;return ((p() or true) and x)+5", .error(.runtime, 1, "attempt to call"))
        ]
        for example in cases {
            if let failure = try example.mismatch() { XCTFail(failure) }
        }
    }
}
