import Foundation
import XCTest
@testable import BarenCore

final class ExplCharacterCategoryTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-char-catcodes")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func reference(_ name: String) throws -> Reference.Case {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        return try XCTUnwrap(reference.cases[name])
    }

    private func compare(_ name: String) throws {
        let expected = try reference(name)
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let output = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("CAT:") }, expected.trace, name)
        }
    }

    func testProtectedLongMeaningAndGroupRestoration() throws {
        try compare("01-meaning-and-group.tex")
    }

    func testPositiveAndNegativeGlobaldefsRetainPrimitiveAssignmentScope() throws {
        try compare("02-globaldefs.tex")
    }

    func testPendingAssignmentCallbackSeesUpdatedCategoryOnce() throws {
        try compare("03-afterassignment.tex")
    }

    func testSavedWrapperUsesCurrentSetterIndependentlyOfPublicReplacement() throws {
        try compare("04-saved-alias-current-setter.tex")
    }

    func testUndefinedControlWordIsAnInvalidCharacterConstant() throws {
        let name = "05-undefined-control-word.tex"
        let expected = try reference(name)
        XCTAssertNotEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let report = try TeXEngine.inspect(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile) { _ in .stop }
            XCTAssertEqual(report.status, .failed, name)
            XCTAssertEqual(report.diagnostics.last?.reason, "Expected a single-character constant", name)
            XCTAssertEqual(report.messages.filter { $0.hasPrefix("CAT:") }, expected.trace, name)
        }
    }

    func testUndefinedControlSymbolNamesACharacterWithoutDefiningTheSymbol() throws {
        try compare("06-undefined-control-symbol.tex")
    }

    func testGlobalCategoryAssignmentDoesNotLeakIntoAnotherJob() throws {
        _ = try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": #"\documentclass{probe}\ExplSyntaxOn\global\char_set_catcode_letter:N ?\ExplSyntaxOff\begin{document}X\end{document}"#,
            "probe.cls": ""
        ])
        try compare("01-meaning-and-group.tex")
    }

    func testAllCharacterAndNumericSettersMatchTheProtectedLongDefinitions() throws {
        let categories = [
            "escape", "group_begin", "group_end", "math_toggle", "alignment", "end_line",
            "parameter", "math_superscript", "math_subscript", "ignore", "space", "letter",
            "other", "active", "comment", "invalid"
        ]
        var lines = [#"\documentclass{probe}\ExplSyntaxOn"#, #"\catcode63=12\relax"#]
        var expected: [String] = []
        for (code, name) in categories.enumerated() {
            for form in ["N", "n"] {
                let command = "char_set_catcode_\(name):\(form)"
                let expression = form == "N" ? "`#1" : "#1"
                let input = form == "N" ? #"\?"# : "{61+2}"
                lines.append(#"""
                \begingroup
                  \protected\long\def\expected#1{\char_set_catcode:nn{\#(expression)}{\#(code)}}
                  \typeout{CAT:\#(command)=\ifx\expected\\#(command) Y\else N\fi}
                  \\#(command)\#(input)
                  \typeout{CAT:inside=\the\catcode63}
                \endgroup
                \typeout{CAT:restored=\the\catcode63}
                """#)
                expected += ["CAT:\(command)=Y", "CAT:inside=\(code)", "CAT:restored=12"]
            }
        }
        lines.append(#"\ExplSyntaxOff\begin{document}X\end{document}"#)
        let files = ["main.tex": lines.joined(separator: "\n"), "probe.cls": ""]
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi, .pTeX, .upTeX] {
            let output = try Baren.compileProject(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("CAT:") }, expected, profile.rawValue)
        }
    }

    func testCategoryChangesAffectOnlyLaterInput() throws {
        let source = #"""
        \documentclass{baren}
        \ExplSyntaxOn
        \begingroup
          \catcode63=12\relax
          \def\original{?}
          \char_set_catcode_letter:n{63}
          \def\changed{?}
          \def\marker?{abc}
          \typeout{LETTER=\ifx\original\changed Y\else N\fi/\marker?}
          \char_set_catcode_ignore:N \?
          \typeout{IGNORED=A?B}
          \char_set_catcode_other:n{63}
          \def\restored{?}
          \typeout{OTHER=\ifx\original\restored Y\else N\fi/A?B}
        \endgroup
        \ExplSyntaxOff
        \begin{document}\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages, ["LETTER=N/abc", "IGNORED=AB", "OTHER=Y/A?B"])
    }

    func testNumericOtherCategoryUsesTheCurrentGeneralSetterAndLocalScope() throws {
        let source = #"""
        \ExplSyntaxOn
        \begingroup
          \catcode0=10\relax \catcode28=11\relax \catcode127=11\relax
          \begingroup
            \char_set_catcode_other:n{0}
            \char_set_catcode_other:n{27+1}
            \char_set_catcode_other:n{127}
            \immediate\write16{IN=\the\catcode0/\the\catcode28/\the\catcode127}
          \endgroup
          \immediate\write16{OUT=\the\catcode0/\the\catcode28/\the\catcode127}
          \def\char_set_catcode:nn#1#2{\immediate\write16{FORWARD=#1/#2}}
          \char_set_catcode_other:n{10+2}
        \endgroup
        \ExplSyntaxOff
        \documentclass{baren}\begin{document}\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages, ["IN=12/12/12", "OUT=10/11/11", "FORWARD=10+2/12"])
    }

    func testSavedNumericSetterUsesRegistersHooksAndGlobaldefs() throws {
        let source = #"""
        \ExplSyntaxOn
        \begingroup
         \catcode63=12\relax
         \countdef\sample_int=200\relax
         \sample_int=60\relax
         \let\saved\char_set_catcode_ignore:n
         \def\char_set_catcode_ignore:n#1{\errmessage{replaced}}
         \def\hook{\immediate\write16{CAT:hook=\the\catcode63}}
         \edef\held{\saved{\sample_int+3}}
         \begingroup
          \globaldefs=1\relax
          \afterassignment\hook\held
          \globaldefs=0\relax
         \endgroup
         \immediate\write16{CAT:positive=\the\catcode63}
         \begingroup
          \globaldefs=-1\relax
          \global\char_set_catcode_other:n{\sample_int+3}
          \immediate\write16{CAT:negative=\the\catcode63}
         \endgroup
         \immediate\write16{CAT:outside=\the\catcode63/\the\globaldefs}
         \global\char_set_catcode_other:n{63}
        \endgroup
        \immediate\write16{CAT:restored=\the\catcode63}
        \ExplSyntaxOff
        \documentclass{probe}
        \begin{document}A\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("CAT:") }, [
            "CAT:hook=9",
            "CAT:positive=9",
            "CAT:negative=12",
            "CAT:outside=9/0",
            "CAT:restored=12"
        ])
    }

    func testControlSymbolsForDelimitersEscapeCommentAndEndOfLine() throws {
        let source = #"""
        \ExplSyntaxOn
        \begingroup
         \def\record#1{\immediate\write16{CAT:#1=\the\catcode123/\the\catcode125/
          \the\catcode37/\the\catcode92/\the\catcode13}}
         \def\change{\begingroup
          \catcode123=12\relax \catcode125=12\relax
          \catcode37=12\relax \catcode92=12\relax \catcode13=12\relax
          \record{before}
          \begingroup
          \char_set_catcode_group_begin:N \{
          \char_set_catcode_group_end:N \}
          \char_set_catcode_comment:N \%
          \char_set_catcode_escape:N \\
          \char_set_catcode_end_line:N \^^M
          \record{special}
          \endgroup
          \record{after}
          \endgroup
         }
         \change
         \record{outer}
        \endgroup
        \ExplSyntaxOff
        \documentclass{probe}
        \begin{document}A\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("CAT:") }, [
            "CAT:before=12/12/12/12/12",
            "CAT:special=1/2/14/0/5",
            "CAT:after=12/12/12/12/12",
            "CAT:outer=1/2/14/0/5"
        ])
    }

    func testNewDelimitersParametersCommentsAndEscapesChangeLaterInput() throws {
        let source = #"""
        \ExplSyntaxOn
        \begingroup
         \char_set_catcode_group_begin:N \[
         \char_set_catcode_group_end:n {93}
         \char_set_catcode_parameter:N \!
         \char_set_catcode_comment:n {59}
         \char_set_catcode_escape:N \|
         \char_set_catcode_end_line:n {64}
         |def|sample!1[<!1>]
         |immediate|write16[CAT:input=|sample[AB];not-read
         |sample[CD]@not-read
         |sample[EF]]
        \endgroup
        \immediate\write16{CAT:outside=[!;|@]}
        \ExplSyntaxOff
        \documentclass{probe}
        \begin{document}A\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("CAT:") }, [
            "CAT:input=<AB><CD> <EF>",
            "CAT:outside=[!;|@]"
        ])
    }

    func testInvalidCharacterStopsTheFollowingInput() throws {
        let source = #"""
        \ExplSyntaxOn
        \begingroup
         \char_set_catcode_invalid:N \?
         \immediate\write16{CAT:before=\the\catcode63}
         ?
         \immediate\write16{CAT:unreachable}
        \endgroup
        \ExplSyntaxOff
        \documentclass{probe}
        \begin{document}A\end{document}
        """#
        let report = try TeXEngine.inspect(entry: "main.tex",
            files: ["main.tex": source, "probe.cls": ""]) { _ in .stop }
        XCTAssertEqual(report.status, .failed)
        XCTAssertEqual(report.diagnostics.last?.reason, "Invalid input character")
        XCTAssertEqual(report.messages.filter { $0.hasPrefix("CAT:") }, ["CAT:before=15"])
    }
}
