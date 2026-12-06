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
