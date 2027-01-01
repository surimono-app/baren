import BarenCore
import BarenLua
@testable import BarenLuaBridge
import XCTest

final class NodeMetadataTests: XCTestCase {
    private let generation: UInt64 = 19

    private func evaluateMetadata(_ expression: String) throws -> [LuaScalar] {
        let document = LuaDocument(generation: generation, work: 100_000, bytes: 128 * 1024,
                                   operations: LuaTeXNodeMetadata.operations, checkpoint: {})
        defer { document.invalidate() }
        return try document.evaluate(Array("return \(expression)".utf8), generation: generation) {
            _, operation, arguments in
            try LuaTeXNodeMetadata.evaluate(operation.member, arguments)
        }
    }

    private func evaluateBridge(_ body: String, nodeMetadata: Bool = false) throws -> EngineResult {
        let files = [
            "probe.cls": "",
            "main.tex": "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}\n",
        ]
        return try LuaTeXRegisters.evaluate(entry: "main.tex", files: files, generation: generation,
                                           nodeMetadata: nodeMetadata, checkpoint: {})
    }

    func testPinnedReferenceCatalogAndResultArity() throws {
        // node:type rows from qa-luatex/reference.txt, in ID order.
        let names = """
        hlist vlist rule ins mark adjust boundary disc whatsit local_par
        dir math glue kern penalty unset style choice noad radical
        fraction accent fence math_char sub_box sub_mlist math_text_char delim margin_kern glyph
        align_record pseudo_file pseudo_line page_insert split_insert expr_stack nested_list span attribute glue_spec
        attribute_list temp align_stack movement_stack if_stack unhyphenated hyphenated delta passive shape
        """.split(whereSeparator: \.isWhitespace)
        XCTAssertEqual(names.count, 50)
        for (id, name) in names.enumerated() {
            XCTAssertEqual(try evaluateMetadata("node.type(\(id))"), [.bytes(Array(name.utf8))], "ID \(id)")
            XCTAssertEqual(try evaluateMetadata("node.id(\"\(name)\")"), [.integer(Int64(id))], "Name \(name)")
        }
        for id in 50...127 {
            XCTAssertEqual(try evaluateMetadata("node.type(\(id))"), [.none], "ID \(id)")
        }
    }

    func testReferenceScalarBoundariesAndRepeatedLookups() throws {
        for expression in [
            #"node.id("barenUndefined")"#, #"node.id("no_such_node")"#,
            #"node.id("Glyph")"#, #"node.id("Kern")"#, #"node.id("")"#,
            #"node.id("glyph\000suffix")"#, "node.id(0)", "node.id(0.0)", "node.id(0.5)",
            "node.id(13)", "node.id(13.0)", #"node.id("0")"#, #"node.id("13")"#,
            "node.id()", "node.id(nil)", "node.id(false)",
            "node.type(-1)", "node.type(999)", #"node.type("0")"#, #"node.type("13")"#,
            #"node.type("13.0")"#, #"node.type("13.5")"#, #"node.type("glyph")"#,
            #"node.type("kern")"#, #"node.type("no_such_node")"#,
            "node.type()", "node.type(nil)", "node.type(false)",
        ] {
            XCTAssertEqual(try evaluateMetadata(expression), [.none], expression)
        }
        let hlist = LuaScalar.bytes(Array("hlist".utf8))
        XCTAssertEqual(try evaluateMetadata("node.type(0.0)"), [hlist])
        XCTAssertEqual(try evaluateMetadata("node.type(13.0)"), [.bytes(Array("kern".utf8))])
        XCTAssertEqual(try evaluateMetadata(#"node.id("glyph", 0)"#), [.integer(29)])
        XCTAssertEqual(try evaluateMetadata(#"node.type(0, "glyph")"#), [hlist])
        XCTAssertEqual(try evaluateMetadata(#"node.id("kern"), node.id("kern"), node.type(0), node.type(0)"#),
                       [.integer(13), .integer(13), hlist, hlist])
    }

    func testUnsupportedNumbersAndReferenceValuesOutsideScalarBoundary() throws {
        // The pinned references return "hlist" for these three fractions.
        // The bridge explicitly rejects numeric narrowing and fractional IDs.
        for expression in [
            "node.type(0.5)", "node.type(-0.5)", "node.type(13.5)",
            "node.type(0/0)", "node.type(1/0)", "node.type(-1/0)",
            "node.type(2147483648)", "node.type(-2147483649)", "node.type(4294967296.0)",
            "node.type(9223372036854775807)",
        ] {
            XCTAssertThrowsError(try evaluateMetadata(expression), expression) {
                XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .unsupportedNodeTypeNumber)
            }
        }
        for expression in ["node.type(-2147483648)", "node.type(2147483647.0)", #"node.id("glyph\xff")"#] {
            XCTAssertEqual(try evaluateMetadata(expression), [.none], expression)
        }
        // A reference argument fails at the scalar boundary, even in a trailing position.
        for expression in ["node.id({})", "node.type({})", #"node.id("glyph", {})"#] {
            XCTAssertThrowsError(try evaluateMetadata(expression), expression) {
                XCTAssertEqual(($0 as? LuaError)?.stage, .permission)
                XCTAssertEqual(($0 as? LuaError)?.message, "reference cannot leave the Lua job")
            }
        }
    }

    func testDuplicateRegistrationFailsBeforeDispatch() {
        let operations = LuaTeXNodeMetadata.operations
        let document = LuaDocument(generation: generation, work: 100_000, bytes: 128 * 1024,
                                   operations: operations + [operations[0]], checkpoint: {})
        defer { document.invalidate() }
        XCTAssertThrowsError(try document.evaluate(Array(#"return node.id("glyph")"#.utf8),
                                                   generation: generation) { _, _, _ in
            XCTFail("A duplicate registration must fail before dispatch")
            return []
        }) {
            XCTAssertEqual(($0 as? LuaError)?.stage, .permission)
            XCTAssertEqual(($0 as? LuaError)?.message, "duplicate Lua operation")
        }
    }

    func testMetadataRequiresOptInAndSharesTheLuaDocument() throws {
        _ = try evaluateBridge(#"\directlua{if node then bad() end}"#)
        let result = try evaluateBridge(#"""
        \count500=12\relax
        \directlua{
          if node.new or node.direct or node.subtypes or node.free then bad() end
          saved_type = node.type
          if not (node.id("glyph") == 29 and tex.getcount(500) == 12) then bad() end
        }
        \begingroup
          \directlua{if not (saved_type(13.0) == "kern") then bad() end}
        \endgroup
        \directlua{if not (saved_type(49) == "shape") then bad() end}
        \message{node metadata verified}
        """#, nodeMetadata: true)
        XCTAssertTrue(result.messages.contains("node metadata verified"))
    }

    func testUnsupportedMetadataNumberEndsTheOptInJob() throws {
        XCTAssertThrowsError(try evaluateBridge(#"""
        \directlua{tex.setcount(500,8); node.type(13.5)}
        \errmessage{execution after metadata failure}
        """#, nodeMetadata: true)) {
            XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .unsupportedNodeTypeNumber)
        }
        _ = try evaluateBridge(#"\directlua{if not (tex.getcount(500) == 0) then bad() end}"#, nodeMetadata: true)
    }

    func testMetadataAndRegistersShareDispatchLimitAcrossChunks() throws {
        let firstChunk = #"\directlua{for i=1,2048 do node.id("unknown"); tex.getcount(500) end}"#
        _ = try evaluateBridge(firstChunk, nodeMetadata: true)
        XCTAssertThrowsError(try evaluateBridge(firstChunk + "\n" + #"\directlua{node.type(0)}"#,
                                                nodeMetadata: true)) {
            XCTAssertEqual($0 as? LuaTeXRegisters.Failure, .dispatchLimit)
        }
    }
}
