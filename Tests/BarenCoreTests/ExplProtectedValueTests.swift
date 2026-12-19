import Foundation
import XCTest
@testable import BarenCore

final class ExplProtectedValueTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/expl-protected-values")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compare(_ name: String) throws {
        let expected = try XCTUnwrap(JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))).cases[name])
        XCTAssertEqual(expected.exit, 0)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-KEEPVALUE:") },
                           expected.trace, name)
        }
    }

    private func expectUnsupported(_ name: String) throws {
        let expected = try XCTUnwrap(JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))).cases[name])
        XCTAssertEqual(expected.exit, 0, "This boundary must remain valid in the original engine")
        for profile in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains(
                    "Hook initialization with a redefined \\exp_not:V is unsupported"), "\(error)")
            }
        }
    }

    func testLastUnbracedVariableFeedsConsecutiveParametersWithoutExpandingItsContents() throws {
        let source = #"""
        \documentclass{probe}\begin{document}\ExplSyntaxOn
        \def\leaf{old}\def\prefix{va}
        \def\value{{\leaf}{B}}\def\drop#1#2{#2}\def\pair#1#2{(#1/#2)}
        \def\trace#1{\edef\answer{#1}\typeout{PFX:[\answer]}}
        \trace{\exp_last_unbraced:NV\pair\value}
        \def\value{{\unavailable}{B}}
        \trace{\exp_last_unbraced:Nv\drop{\prefix lue}}
        \def\value{AB}\trace{\exp_last_unbraced:Nv\pair{value}}
        \def\value{}\trace{\exp_last_unbraced:NV\pair\value{C}{D}}
        \def\collect#1!{#1}
        \countdef\counter=92\counter=-42
        \trace{\exp_last_unbraced:NV\collect\counter!}
        \dimendef\length=80\length=12pt
        \trace{\exp_last_unbraced:Nv\collect{length}!}
        \toksdef\listvalue=23\listvalue={{\leaf}{Z}}
        \def\late#1#2{\def\leaf{new}\typeout{PFX:[#1/#2]}}
        \exp_last_unbraced:Nv\late{listvalue}
        \let\saved\exp_last_unbraced:NV\def\exp_last_unbraced:NV{other}
        \protected\def\value{{\leaf}{Y}}
        \trace{\saved\pair\value}
        \ExplSyntaxOff X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                        engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["(old/B)", "B", "(A/B)", "(C/D)", "-42", "12.0pt", "new/Z", "(new/Y)"].map { "PFX:[\($0)]" })
        }
    }

    func testLastUnbracedUndefinedVariablesRejectBothLookupForms() throws {
        let cases = [
            (#"\exp_last_unbraced:NV\use:n\missing"#, #"Undefined expl3 variable: \missing"#),
            (#"\exp_last_unbraced:Nv\use:n{missing}"#, "Expected an internal integer, dimension, glue or token register")
        ]
        for (call, diagnostic) in cases {
            let source = #"\documentclass{probe}\begin{document}\ExplSyntaxOn"# + call + #"{X}\ExplSyntaxOff\end{document}"#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                                       engineProfile: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
                }
            }
        }
    }

    func testNestedMacroTokensRemainUnexpanded() throws { try compare("macro-values.tex") }
    func testNumericAndTokenRegistersUseCurrentValues() throws { try compare("register-values.tex") }
    func testScopedRedefinitionRestoresAtDocumentEntry() throws { try compare("scoped-current-values.tex") }
    func testExplicitRestorationRetainsNamedVariantIndependence() throws { try compare("restored-current-values.tex") }
    func testUnrestoredDocumentEntryIsExplicitlyUnsupported() throws { try expectUnsupported("current-values.tex") }
    func testLateBackendCallbackIsExplicitlyUnsupported() throws { try expectUnsupported("negative/backend-hook-redefinition.tex") }
    func testSavedUnexpandedPrimitiveIsRetained() throws { try compare("saved-unexpanded.tex") }
    func testProtectedVariablesYieldTheirBodies() throws { try compare("protected-variable.tex") }
    func testOriginalRejectedVariablesRemainErrors() throws {
        for name in ["undefined-variable", "undefined-name", "relax-variable"] {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": input("negative/" + name + ".tex"), "probe.cls": ""], engineProfile: profile))
            }
        }
    }
}
