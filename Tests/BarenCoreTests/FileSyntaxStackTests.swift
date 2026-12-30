import XCTest
@testable import BarenCore

final class FileSyntaxStackTests: XCTestCase {
    func testPackageUsesTheCurrentOffDefinitionBeforeReadingInput() throws {
        let setup = #"\ExplSyntaxOn\let\quit\ExplSyntaxOff\ExplSyntaxOff\catcode95=12 \ExplSyntaxOn\let\ExplSyntaxOff\quit"#
        try check(setup, package: #"\report{P}"#,
                  expected: ["P(8)", "A(11)", "B(8)"])
    }

    func testNestedPackagesRestoreTheirOwnModes() throws {
        let outer = #"\ExplSyntaxOn\report{P}\RequirePackage{inner}\report{Q}\ExplSyntaxOff\report{R}"#
        try check(#"\catcode95=12 \ExplSyntaxOn"#, package: outer, inner: #"\report{I}\ExplSyntaxOn"#,
                  expected: ["P(11)", "I(12)", "Q(11)", "R(12)", "A(11)", "B(12)"])
    }

    func testWrapperRunsEvenWhenTheSyntaxIsAlreadyOff() throws {
        try check(#"\let\reallyoff\ExplSyntaxOff\def\ExplSyntaxOff{\message{CALL}\reallyoff}"#,
                  package: #"\report{P}\let\ExplSyntaxOff\reallyoff"#,
                  expected: ["CALL", "P(8)", "A(8)", "B(8)"])
    }

    func testPopRunsTheOnDefinitionInEffectAtPackageExit() throws {
        let text = #"\let\reallyon\ExplSyntaxOn\def\ExplSyntaxOn{\let\ExplSyntaxOn\reallyon\message{ON}\reallyon}"#
        try check(#"\ExplSyntaxOn"#, package: text,
                  expected: ["ON", "A(11)", "B(8)"])
    }

    private func check(_ setup: String, package: String, inner: String = "", expected: [String],
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let source = #"""
        \documentclass{probe}
        \def\report#1{\message{#1(\the\catcode95)}}
        \#(setup)\usepackage{sample}\report{A}\ExplSyntaxOff\report{B}
        \begin{document}Z\end{document}
        """#
        let files = ["main.tex": source, "probe.cls": "", "sample.sty": package, "inner.sty": inner]
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(doc.messages, expected, file: file, line: line)
        }
    }
}
