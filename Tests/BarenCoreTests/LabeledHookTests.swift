import Foundation
import XCTest
@testable import BarenCore

final class LabeledHookTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/labeled-hooks")
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: root.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: root.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-HOOK:") }, reference.cases[name]?.trace)
    }

    func testLabeledGlobalRegistrationRemovalAndReaddition() throws { try compare("labels") }
    func testArgumentsAndReverseOrder() throws { try compare("arguments") }
    func testOneTimeAndDocumentHooks() throws { try compare("one-time") }
    func testUndeclaredCodeWaitsForDeclaration() throws { try compare("undeclared") }
    func testDocumentHookPrefixDoesNotDeclareAnUnknownName() throws { try compare("namespaces") }
    func testRelativeExpandedLabels() throws { try compare("relative") }

    func testGlobalDefinitionsAllowsReadingAnOrdinaryHookButDiagnosesNextCode() throws {
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\NewHook{plain}
        \AddToHook{plain}{\typeout{BAREN-HOOK:plain}}
        {\globaldefs=-1\UseHook{plain}}
        \begin{document}X\end{document}
        """#])
        XCTAssertTrue(result.messages.contains("BAREN-HOOK:plain"))
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\NewHook{plain}\AddToHookNext{plain}{X}
        {\globaldefs=-1\UseHook{plain}}
        \begin{document}X\end{document}
        """#])) { error in
            XCTAssertTrue(String(describing: error).contains("consuming next-use hook code"))
        }
    }

    func testRemovalDuringInvocationDoesNotRewriteTheRunningCode() throws {
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\NewHook{change}
        \AddToHook{change}[first]{\typeout{first}\RemoveFromHook{change}[second]}
        \AddToHook{change}[second]{\typeout{second}}
        \UseHook{change}\UseHook{change}
        \begin{document}X\end{document}
        """#])
        XCTAssertEqual(result.messages.filter { ["first", "second"].contains($0) }, ["first", "second", "first"])
    }

    func testPackageCannotClaimTopLevelLabelAndInvalidArgumentsFail() throws {
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{probe}\begin{document}X\end{document}"#,
            "probe.cls": #"\AddToHook{begindocument}[top-level]{X}"#
        ]))
        for command in [
            #"\hook_gput_code:nnn{}{label}{X}"#,
            #"\hook_gput_code:nnn{hook}{}{X}"#,
            #"\hook_new:n{h}\hook_gput_code_with_args:nnn{h}{a}{#1}"#,
            #"\hook_new_with_args:nn{h}{1}\hook_gput_code_with_args:nnn{h}{a}{#2}"#
        ] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: [
                "main.tex": #"\documentclass{baren}\ExplSyntaxOn "# + command
                    + #"\ExplSyntaxOff\begin{document}X\end{document}"#
            ]), command)
        }
    }
}
