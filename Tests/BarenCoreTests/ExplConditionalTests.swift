import Foundation
import XCTest
@testable import BarenCore

final class ExplConditionalTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/expl-conditionals")
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: root.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: root.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.messages.filter { $0.hasPrefix("BAREN-COND:") }, reference.cases[name]?.trace)
    }

    func testExpandableFormsAndPartialRedefinition() throws { try compare("expandable") }
    func testExplicitPrefixesAndDelimiters() throws { try compare("explicit") }
    func testProtectedFormsAndAssignments() throws { try compare("protected") }
    func testLocalGlobalAndNewDefinitionScope() throws { try compare("scopes") }
    func testGlobalDefinitionsOverrideDeclarationScope() throws { try compare("globaldefs") }
    func testZeroNineAndLongArguments() throws { try compare("arity-long") }
    func testOpeningBraceDelimiterIsReinserted() throws { try compare("braced-delimiter") }
    func testGeneratedExpansionVariants() throws { try compare("variants") }
    func testPinnedUnprotectedCountGsetRetainsItsLocalScope() throws { try compare("gset-nnn-scope") }

    func testOuterNamesAndExplicitDelimitersAreRejectedWhileScanning() throws {
        for body in [
            #"\outer\def\probe_outer:n{}\prg_set_conditional:Nnn\probe_outer:n{TF}{\prg_return_true:}"#,
            #"\outer\def\outerprobe{}\prg_new_conditional:Npnn\probe_outer:w\outerprobe#1{TF}{\prg_return_true:}"#
        ] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                #"\documentclass{baren}\ExplSyntaxOn "# + body
                + #"\ExplSyntaxOff\begin{document}X\end{document}"#])) {
                XCTAssertTrue(String(describing: $0).contains("Forbidden outer control sequence"), String(describing: $0))
            }
        }
    }

    func testInvalidDeclarationsAreRejected() throws {
        let cases: [(String, String)] = [
            (#"\prg_new_conditional:Nnn\same:{TF}{\prg_return_true:}\prg_new_conditional:Nnn\same:{TF}{\prg_return_false:}"#,
             "Control sequence already defined"),
            (#"\prg_new_protected_conditional:Nnn\bad:{p}{\prg_return_true:}"#,
             "A protected conditional cannot define a predicate"),
            (#"\prg_new_conditional:Npnn\bad:w#2{TF}{\prg_return_true:}"#,
             "Macro parameters must be numbered in order"),
            (#"\prg_new_conditional:Nnn\bad:{Z}{\prg_return_true:}"#,
             "Unknown conditional form"),
            (#"\prg_new_conditional:Nnn\bad{TF}{\prg_return_true:}"#,
             "Expected an expl3 conditional name with a colon"),
            (#"\prg_new_conditional:Nnn\bad:nnnnnnnnnn{TF}{\prg_return_true:}"#,
             "Invalid conditional signature"),
            (#"\afterassignment\relax\prg_new_conditional:Nnn\bad:{TF}{\prg_return_true:}"#,
             "Pending afterassignment is unsupported during expl3 conditional declarations")
        ]
        for (body, diagnostic) in cases {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                #"\documentclass{baren}\ExplSyntaxOn "# + body
                + #"\ExplSyntaxOff\begin{document}X\end{document}"#])) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        }
    }
}
