import XCTest
@testable import BarenCore

final class CitationTests: XCTestCase {
    func testBlankMissingAndWildcardKeysAreDistinguished() throws {
        let source = #"""
        \documentclass{baren}\nocite{*}
        \begin{document}A \cite{} B \cite{absent}.\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        let plain = result.document.pages.flatMap(\.runs).map(\.text).joined()
        XCTAssertEqual(plain.filter { $0 == "?" }.count, 2)
        XCTAssertEqual(result.auxiliary.unresolved, ["", "absent"])
        XCTAssertTrue(result.auxiliary.files["main.aux"]?.contains("\\citation{*}\n") == true)
    }

    // An external class turns on the UTF-8 input of LaTeX. There é in text is
    // an accent command, but it stays a letter in a control name.
    func test_ASCII以外や下線のあるキーを引用しても止まらず未解決だけを報告する() throws {
        let source = #"""
        \documentclass{probe}\bibcite{clé}{1}\bibcite{a_b}{2}
        \begin{document}\cite{clé,a_b}\nocite{clé}\cite{voilà}\cite{x_y}\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source, "probe.cls": #"\ProvidesClass{probe}\LoadClass{baren}"#
        ], fontProfile: .computerModern)
        XCTAssertEqual(result.auxiliary.unresolved, ["voilà", "x_y"])
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("Undefined citation") },
                       ["Undefined citation 'voilà'", "Undefined citation 'x_y'"])
        XCTAssertTrue(result.auxiliary.files["main.aux"]?.contains("\\citation{clé}\n\\citation{a_b}\n") == true)
        XCTAssertEqual(result.document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined(), "[1,2][?][?]")
    }

    func test_キーの途中で名前を閉じるとその位置を示して止まる() throws {
        // The macro after the end must not run, and is not the place of the error.
        for (setup, key, marker) in [
            ("", #"\endcsname"#, #"\endcsname"#),
            (#"\let\finish\endcsname"#, #"\finish"#, #"\finish\later"#),
            (#"\def\finish{\endcsname}"#, #"\finish"#, #"\endcsname}"#)
        ] {
            let source = #"\documentclass{baren}\makeatletter\def\later{\errmessage{ran}}"# + setup +
                #"\begin{document}\baren@checkcitation{a"# + key + #"\later}\end{document}"#
            let position = try XCTUnwrap(source.range(of: marker))
            let column = source.distance(from: source.startIndex, to: position.lowerBound) + 1
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.reason, "Unexpected endcsname in citation key")
                XCTAssertEqual(diagnostic?.point.column, column)
            }
        }
    }

    func testEmphasisUsesUnscaledPhysicalFontSlant() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \typeout{slant=\number\fontdimen1\font}
        {\em \typeout{slant=\number\fontdimen1\font}
         {\em \typeout{slant=\number\fontdimen1\font}}}
        X\end{document}
        """#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("slant=") }, ["slant=0", "slant=16384", "slant=0"])
    }
}
