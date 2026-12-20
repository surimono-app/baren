import XCTest
@testable import BarenCore

final class StockFontTests: XCTestCase {
    private func compile(_ body: String, profile: BarenFontProfile = .computerModern) throws -> BarenPage {
        let source = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex":source], fontProfile: profile)
        return try XCTUnwrap(doc.pages.first)
    }

    func testOT1PunctuationDependsOnThePhysicalFace() throws {
        let page = try compile(#"\chardef\stroke=32\relax\chardef\currency=36\relax\stroke<>!`?`{\scshape<>!`?`}{\fontsize{5}{7}\selectfont<>!`?`}{\itshape\currency}"#)
        let runs = page.runs.filter { $0.role == "body" }
        XCTAssertEqual(runs.map(\.texSlot), [32, 60, 62, 60, 62, 60, 62, 14, 15, 60, 62, 14, 15, 36])
        XCTAssertEqual(runs.map(\.text), ["", "¡", "¿", "¡", "¿", "<", ">", "¡", "¿", "<", ">", "¡", "¿", "£"])
        XCTAssertEqual(runs.map(\.texFont), Array(repeating: "cmr10", count: 5) + Array(repeating: "cmcsc10", count: 4) +
                       Array(repeating: "cmr5", count: 4) + ["cmti10"])
    }

    func testAuthenticLigatureSlotsAndKern() throws {
        let page = try compile("office AV")
        let glyphs = page.runs.filter { $0.role == "body" }
        XCTAssertEqual(glyphs.map(\.texSlot), [111,14,99,101,65,86])
        XCTAssertEqual(glyphs.map(\.text), ["o","ffi","c","e","A","V"])
        XCTAssertTrue(glyphs.allSatisfy { $0.texFont == "cmr10" })
        let a = glyphs[4], v = glyphs[5]
        XCTAssertLessThan(v.xSP, a.xSP + a.advanceSP)
    }

    func testBraceStopsLigaturesAndKerning() throws {
        let page = try compile("A{}V f{}fi")
        let glyphs = page.runs.filter { $0.role == "body" }
        XCTAssertEqual(glyphs.map(\.texSlot), [65,86,102,12])
        XCTAssertEqual(glyphs[1].xSP, glyphs[0].xSP + glyphs[0].advanceSP)
    }

    func testMacroOriginsAndExecutedBoundaries() throws {
        let page = try compile("f%\nfi A%\nV " + #"f\relax fi"#)
        let glyphs = page.runs.filter { $0.role == "body" }
        XCTAssertEqual(glyphs.map(\.texSlot), [14,65,86,102,12])
        XCTAssertEqual(glyphs.first?.source?.line, 1)
        XCTAssertLessThan(glyphs[2].xSP - glyphs[1].xSP, glyphs[1].advanceSP)
    }

    func testLigatureHeightAndDepthComeFromFinalSlot() throws {
        let source = #"\documentclass{baren}\begin{document}\setbox0=\hbox{?`}\typeout{BOX=\the\ht0/\the\dp0}A\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertTrue(doc.messages.contains("BOX=5.0pt/1.94444pt"))
    }

    func testDistinctBoldSeriesHasAnExplicitDiagnostic() {
        let source = #"\documentclass{baren}\begin{document}\fontseries{b}\selectfont A\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex":source], fontProfile: .computerModern))
    }

    func testStockSizeSelectionAndScope() throws {
        let page = try compile(#"A{\bfseries B}{\fontsize{12}{15}\selectfont C}D"#)
        let glyphs = page.runs.filter { $0.role == "body" }
        XCTAssertEqual(glyphs.map(\.texFont), ["cmr10","cmbx10","cmr12","cmr10"])
    }

    func testBuiltInHeadingUsesPhysicalOT1SizeAndRestoresBody() throws {
        // LaTeX's OT1/cmr and OT1/cmbx declarations select 12pt for
        // a 13pt request. The bundled profile can use 13pt directly.
        for (prefix, headingFont, bodyFont) in [("", "cmr12", "cmr10"), (#"\bfseries"#, "cmbx12", "cmbx10")] {
            let page = try compile(prefix + #"\section{X}Y"#)
            let runs = page.runs.filter { $0.text == "X" || $0.text == "Y" }
            XCTAssertEqual(runs.map(\.role), ["heading", "body"])
            XCTAssertEqual(runs.map(\.texFont), [headingFont, bodyFont])
            XCTAssertEqual(runs.map(\.sizeSP), [12 * 65536, 10 * 65536])
        }
        let page = try compile(#"\section{X}Y"#, profile: .bundled)
        let runs = page.runs.filter { $0.text == "X" || $0.text == "Y" }
        XCTAssertEqual(runs.map(\.sizeSP), [13 * 65536, 10 * 65536])
    }

    func testSharedFontProfileRemainsAvailable() throws {
        let page = try compile("office", profile:.bundled)
        XCTAssertNil(page.runs.first?.texFont)
        XCTAssertEqual(page.runs.first?.text,"office")
    }

    func testRaisedAndInvisibleRulesKeepWidthAndOrder() throws {
        let page = try compile(#"A\rule[2pt]{5pt}{3pt}B\rule{2pt}{0pt}C"#)
        let glyphs = page.runs.filter { $0.role == "body" }
        let rule = try XCTUnwrap(page.rules.first)
        XCTAssertEqual(page.rules.count,1)
        XCTAssertEqual(rule.ySP, glyphs[0].ySP - 5*65536)
        XCTAssertEqual(rule.xSP, glyphs[0].xSP + glyphs[0].advanceSP)
        XCTAssertEqual(glyphs[1].xSP, rule.xSP + 5*65536)
        XCTAssertEqual(glyphs[2].xSP, glyphs[1].xSP + glyphs[1].advanceSP + 2*65536)
        XCTAssertEqual(Array(try XCTUnwrap(page.paintOrder).map(\.kind).prefix(4)), ["run","rule","run","run"])
    }

    func testDiscreteOpticalSizeSubstitutionPreservesEffectiveGlyphSizes() throws {
        let page = try compile(#"A{\fontsize{13}{15}\selectfont B}{\fontsize{15.768}{18}\selectfont C}{\fontsize{18.92162}{20}\selectfont D}E"#)
        let glyphs = page.runs.filter { $0.role == "body" }
        XCTAssertEqual(glyphs.map(\.texFont), ["cmr10", "cmr12", "cmr12", "cmr17", "cmr10"])
        XCTAssertEqual(glyphs.map(\.sizeSP), [655360, 786432, 943718, 1132462, 655360])
    }

    func testOpticalMathSizeSubstitutionUsesNFSSRequestForScripts() throws {
        let page = try compile(#"{\fontsize{11}{13}\selectfont $x_{y_z}$.}{\fontsize{13}{15}\selectfont $x_{y_z}$.}"#)
        let glyphs = page.runs.filter { $0.text == "x" || $0.text == "y" || $0.text == "z" || $0.text == "." }
        XCTAssertEqual(glyphs.map(\.texFont), ["cmmi10", "cmmi8", "cmmi5", "cmr10", "cmmi12", "cmmi9", "cmmi6", "cmr12"])
        XCTAssertEqual(glyphs.map(\.sizeSP), [717619, 524288, 327680, 717619, 786432, 589824, 393216, 786432])
    }
}
