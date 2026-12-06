import XCTest
@testable import BarenCore

final class MathCharacterCommandTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
        ], fontProfile: .computerModern)
    }

    func testEscapedCharactersHaveOriginalClassAndMetrics() throws {
        let output = try compile(##"""
        \chardef\rawpercent=37
        \setbox0=\hbox{$\%\#\&\$\mathdollar\char37\rawpercent$}
        \typeout{BASE=\number\wd0/\number\ht0/\number\dp0}\box0
        """##)
        XCTAssertEqual(output.document.messages, ["BASE=3349628/491520/127430"])
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "%#&$$%%")
    }

    func testCharacterConstantsConsultMathCodeButMathDollarDoesNot() throws {
        let output = try compile(#"""
        \chardef\rawpercent=37 \mathcode37="7161 \mathcode36="7162
        \setbox0=\hbox{$\%\char37\rawpercent\$\mathdollar$}
        \typeout{CHANGED=\number\wd0/\number\ht0/\number\dp0}\box0
        """#)
        XCTAssertEqual(output.document.messages, ["CHANGED=1694610/491520/36408"])
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "aaa$$")
    }

    func testCharacterCommandsExpandAnActiveMathCode() throws {
        let output = try compile(#"""
        \chardef\rawA=65
        {\catcode65=13 \gdef A{b+c}}
        \mathcode65="8000
        \setbox0=\hbox{$\char65\rawA$}
        \typeout{ACTIVE=\number\wd0/\number\ht0/\number\dp0}\box0
        """#)
        XCTAssertEqual(output.document.messages, ["ACTIVE=2731718/455111/54613"])
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "b+cb+c")
    }

    func testSavedMeaningsAndUserRedefinitionRemainIndependent() throws {
        let output = try compile(#"\let\savedpercent\% \def\%{x} $\savedpercent\%$"#)
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "%x")
    }

    func testInvalidCharacterCodesStopBeforeRendering() throws {
        for operand in ["-1", "256", "2147483647"] {
            XCTAssertThrowsError(try compile("$\\char" + operand + "$")) { error in
                XCTAssertTrue(String(describing: error).contains("eight-bit character code"))
            }
        }
    }
}
