import XCTest
@testable import BarenCore

final class PictureTests: XCTestCase {
    private func compile(_ source: String, profile: BarenEngineProfile = .standard) throws -> PageDocument {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "proof.cls": ""],
                                 fontProfile: .computerModern, engineProfile: profile).document
    }

    func testPreambleProofBoxKeepsOriginalFourRuleDimensionsWhenCopied() throws {
        let document = try compile(#"""
        \documentclass{proof}\newsavebox{\proofbox}
        \sbox{\proofbox}{\unitlength 1pt\begin{picture}(7,7)
          \put(0,0){\framebox(7,7){}}\end{picture}}
        \begin{document}\usebox{\proofbox}\usebox{\proofbox}\end{document}
        """#)
        let rules = document.pages[0].rules
        XCTAssertEqual(rules.count, 8)
        // Original latex.ltx, line10 fontdimen 8: the thin rule is 26213sp.
        XCTAssertEqual(Array(rules.prefix(4)).map(\.widthSP), [511178, 26213, 26213, 511178])
        XCTAssertEqual(Array(rules.prefix(4)).map(\.heightSP), [26213, 458752, 458752, 26213])
        for index in 0..<4 {
            XCTAssertEqual(rules[index + 4].xSP - rules[index].xSP, 458752)
            XCTAssertEqual(rules[index + 4].ySP, rules[index].ySP)
        }
    }

    func testCoordinateSaveboxHasDeclaredDimensions() throws {
        let document = try compile(#"""
        \documentclass{proof}\newsavebox{\shape}\savebox{\shape}(30,20)[tr]{A}
        \typeout{DIM:\number\wd\shape,\number\ht\shape,\number\dp\shape}
        \begin{document}\usebox{\shape}\end{document}
        """#)
        XCTAssertTrue(document.messages.contains("DIM:1966080,1310720,0"))
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testLineThicknessAssignmentIsLocal() throws {
        let document = try compile(#"""
        \documentclass{proof}\begin{document}\begin{picture}(40,10)
        \put(0,0){\framebox(7,7){}}
        {\linethickness{1pt}\put(10,0){\framebox(7,7){}}}
        \put(20,0){\framebox(7,7){}}
        \end{picture}\end{document}
        """#)
        XCTAssertEqual(document.pages[0].rules.enumerated().compactMap { index, rule in
            index % 4 == 0 ? rule.heightSP : nil
        }, [26213, 65536, 26213])
    }

    func testRepeatedPutCapturesNegativeStepsAndZeroCount() throws {
        let document = try compile(#"""
        \documentclass{proof}\begin{document}\begin{picture}(40,20)
        \multiput(30,10)(-5,-2){3}{A}\multiput(0,0)(1,1){0}{B}
        \end{picture}\end{document}
        """#)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "AAA")
        XCTAssertEqual(runs[1].xSP - runs[0].xSP, -5 * 65536)
        XCTAssertEqual(runs[2].xSP - runs[1].xSP, -5 * 65536)
        XCTAssertEqual(runs[1].ySP - runs[0].ySP, 2 * 65536)
    }

    func testShippedPictureKeepsPaperWhatsitAndRemovesInternalMarker() throws {
        let document = try compile(#"""
        \documentclass{proof}\begin{document}\begin{picture}(20,20)
        \put(0,0){\special{papersize=90mm,120mm}\framebox(10,10){A}}
        \end{picture}\end{document}
        """#, profile: .dvi)
        XCTAssertEqual(document.pages[0].mediaWidthSP, texDimension("90mm"))
        XCTAssertEqual(document.pages[0].mediaHeightSP, texDimension("120mm"))
        XCTAssertEqual(document.pages[0].rules.count, 4)
    }

    func testUnimplementedLineCircleAndCurveCommandsRemainDiagnosed() {
        for source in [#"\line(1,1){10}"#, #"\vector(1,0){10}"#, #"\circle{10}"#,
                       #"\qbezier(0,0)(5,10)(10,0)"#] {
            XCTAssertThrowsError(try compile(#"\documentclass{proof}\begin{document}\begin{picture}(20,20)"#
                + source + #"\end{picture}\end{document}"#))
        }
    }
}
