import Foundation
import XCTest
@testable import BarenCore

final class ConditionalHelperTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/conditional-helpers")
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: root.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: root.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.messages.filter { $0.hasPrefix("BAREN-HELPER:") }, reference.cases[name]?.trace)
    }


    func testAliasesKeepTheCapturedMeaning() throws { try compare("alias-snapshot") }
    func testAliasLocalGlobalAndNegativeScope() throws { try compare("alias-scope") }
    func testAliasesRetainProtection() throws { try compare("alias-protected") }
    func testUndefinedSourcesBecomeLocalRelaxBeforeAliasing() throws { try compare("alias-undefined-source") }
    func testVariantsForAllFormsResolveUpdatedBases() throws { try compare("variant-forms") }
    func testProtectedConditionalVariantsPreserveProtection() throws { try compare("variant-protected") }

    func testInvalidHelperRequestsAreDiagnosed() throws {
        let inputs = [
            #"\prg_generate_conditional_variant:Nnn\missing:n{e}{TF}"#,
            #"\prg_set_eq_conditional:NNn\bad\source:n{TF}"#,
            #"\prg_new_eq_conditional:NNn\target:n\source:n{Q}"#
        ]
        for body in inputs {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                #"\documentclass{baren}\ExplSyntaxOn "# + body
                + #"\ExplSyntaxOff\begin{document}Y\end{document}"#]))
        }
    }

    func testUnmodeledVariantInternalAssignmentsAreDiagnosed() throws {
        let declaration = #"\prg_new_conditional:Nnn\probe:n{TF}{\prg_return_true:}"#
        for (prefix, diagnostic) in [
            (#"\afterassignment\relax "#, "Pending afterassignment"),
            (#"\globaldefs=-1 "#, "Nonzero globaldefs"),
            (#"\globaldefs=1 "#, "Nonzero globaldefs")
        ] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":
                #"\documentclass{baren}\ExplSyntaxOn "# + declaration + prefix
                + #"\prg_generate_conditional_variant:Nnn\probe:n{e}{TF}\ExplSyntaxOff\begin{document}Y\end{document}"#])) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        }
    }

    func testOuterDerivedVariantFunctionIsRejectedDuringGeneration() throws {
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\ExplSyntaxOn
        \outer\def\probe_outer:nTF#1#2#3{#2}
        \prg_generate_conditional_variant:Nnn\probe_outer:n{e}{TF}
        \ExplSyntaxOff\begin{document}Y\end{document}
        """#])) {
            XCTAssertTrue(String(describing: $0).contains("Forbidden outer control sequence"), String(describing: $0))
        }
    }
}
