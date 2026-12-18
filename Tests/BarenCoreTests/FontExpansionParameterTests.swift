import XCTest
@testable import BarenCore

final class FontExpansionParameterTests: XCTestCase {
    private func compile(_ source: String, _ engine: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                          fontProfile: .computerModern, engineProfile: engine)
    }

    func testSpacingParameterFollowsAssignmentAndGrouping() throws {
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try compile(#"""
            \let\adjust\pdfadjustspacing
            \def\showlevel{\typeout{A\number\adjust}}
            \showlevel{\afterassignment\showlevel\adjust=2\relax
              \advance\adjust by1\relax\showlevel}\showlevel
            {\global\adjust=-3\relax}\showlevel
            \multiply\adjust by 2\relax\showlevel
            \ifpdfprimitive\pdfadjustspacing\else\bad\fi X\bye
            """#, mode)
            XCTAssertEqual(document.messages, ["A0", "A2", "A3", "A0", "A-3", "A-6"])
        }
    }

    func testCodesUsePhysicalSizeAndSurviveAGroup() throws {
        for mode in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try compile(#"""
            \font\A=cmr10 \font\other=cmr10 \font\B=cmr10 at 11pt
            \let\factor\efcode
            \def\showcodes{\typeout{\the\factor\A65/\the\efcode\font65/\the\efcode\B65}}
            \A\showcodes{\afterassignment\showcodes\factor\other65=500\relax}\showcodes
            \global\efcode\A65=-100\relax\showcodes
            \efcode\A65=1023\relax\showcodes
            \efcode\nullfont65=300\relax
            \typeout{\the\efcode\nullfont65/\the\efcode\A66}
            X\bye
            """#, mode)
            // pdfTeX clamps the weight. A different size and another slot
            // both retain the initial value of 1000.
            XCTAssertEqual(document.messages, ["1000/1000/1000", "500/500/1000", "500/500/1000",
                                               "0/0/1000", "1000/1000/1000", "300/1000"])
        }
    }

    func testWeightsAloneDoNotStretchLetters() throws {
        let source = #"\font\A=cmr10 \A\hsize=120pt\noindent One two three four five six seven eight nine.\par\bye"#
        let plain = try compile(source)
        let configured = try compile(#"\pdfadjustspacing=2\efcode\font65=0\relax "# + source)
        XCTAssertEqual(configured.pages.flatMap(\.runs).map(\.xSP), plain.pages.flatMap(\.runs).map(\.xSP))
        XCTAssertEqual(configured.pages.flatMap(\.runs).map(\.ySP), plain.pages.flatMap(\.runs).map(\.ySP))
        XCTAssertThrowsError(try compile(#"\efcode\font256=0 X\bye"#)) { error in
            XCTAssertTrue(String(describing: error).contains("eight-bit character code"), "\(error)")
        }
    }

    func testExpansionPrimitivesAreProfileSpecific() throws {
        let source = #"\ifdefined\pdfadjustspacing\bad\fi\ifdefined\efcode\bad\fi X\bye"#
        _ = try compile(source, .pTeX)
        _ = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                              fontProfile: .bundled, engineProfile: .pdfTeX)
    }
}
