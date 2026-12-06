import XCTest
@testable import BarenCore

final class TextCompanionTests: XCTestCase {
    private func document(_ body: String, profile: BarenFontProfile = .computerModern) throws -> PageDocument {
        let source = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: profile)
    }

    func testEscapedDollarSelectsTS1WhileNumericOT1Slot36RemainsPound() throws {
        let doc = try document(#"\chardef\raw=36\relax{\itshape\raw\$\textdollar}A"#)
        let runs = doc.pages[0].runs.filter { $0.role == "body" }
        XCTAssertEqual(runs.map(\.text), ["£", "$", "$", "A"])
        XCTAssertEqual(runs.map(\.texFont), ["cmti10", "tcti1000", "tcti1000", "cmr10"])
        XCTAssertEqual(runs.map(\.texSlot), [36, 36, 36, 65])
        XCTAssertEqual(runs[2].xSP, runs[1].xSP + runs[1].advanceSP)
    }

    func testPhysicalShapeAndDesignSelection() throws {
        let doc = try document(#"\textdegree{\slshape\textdegree}{\bfseries\textyen}{\scshape\copyright}{\fontsize{10.95}{12}\selectfont\texteuro}"#)
        let body = doc.pages[0].runs.filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.texFont), ["tcrm1000", "tcsl1000", "tcbx1000", "tcrm1000", "tcrm1095"])
        XCTAssertEqual(body.map(\.texSlot), [176, 176, 165, 169, 191])
        XCTAssertEqual(body.last?.sizeSP, 717619)
    }

    func testUnicodeUsesTheDocumentMeaningOfTheNamedCommand() throws {
        let doc = try document(#"µ©€{\renewcommand{\texteuro}{X}€}€"#)
        let body = doc.pages[0].runs.filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text), ["µ", "©", "€", "X", "€"])
        XCTAssertEqual(body.map(\.texFont), ["tcrm1000", "tcrm1000", "tcrm1000", "cmr10", "tcrm1000"])
    }

    func testNamedWrapperUsesRedefinedTargetWhileLetKeepsFormerSymbol() throws {
        let doc = try document(#"\let\cash\textdollar{\renewcommand{\textdollar}{X}\$\cash}\$"#)
        XCTAssertEqual(doc.pages[0].runs.filter { $0.role == "body" }.map(\.text), ["X", "$", "$"])
    }

    func testOMSandOMLPunctuationAndRuleUnderscore() throws {
        let doc = try document(#"\{\}\textbackslash\textbar\textless\textgreater{\bfseries\{\textless}\_"#)
        let body = doc.pages[0].runs.filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text), ["{", "}", "\\", "|", "<", ">", "{", "<"])
        XCTAssertEqual(body.map(\.texFont), ["cmsy10", "cmsy10", "cmsy10", "cmsy10", "cmmi10", "cmmi10", "cmbsy10", "cmmib10"])
        XCTAssertEqual(doc.pages[0].rules.first?.widthSP, 196610)
        XCTAssertEqual(doc.pages[0].rules.first?.heightSP, 26214)
    }

    func testBundledEscapedDollarKeepsExistingProfile() throws {
        XCTAssertEqual(try document(#"A\$B"#, profile: .bundled).pages[0].runs.first?.text, "A$B")
    }
}
