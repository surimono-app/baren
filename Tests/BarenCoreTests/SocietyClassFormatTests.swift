import XCTest
@testable import BarenCore

final class SocietyClassFormatTests: XCTestCase {
    private func compile(_ source: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    func testClassCanReplaceEquationArrayAndStarUsesTheReplacement() throws {
        let result = try compile(#"""
        \documentclass{baren}
        \makeatletter
        \renewenvironment{eqnarray}{\typeout{OPEN}}{\typeout{CLOSE}}
        \begin{document}
        \begin{eqnarray}a\end{eqnarray}
        \begin{eqnarray*}b\end{eqnarray*}
        \typeout{PERCENT=\@percentchar\@percentchar BoundingBox}
        \end{document}
        """#)
        XCTAssertEqual(result.messages, ["OPEN", "CLOSE", "OPEN", "CLOSE", "PERCENT=%%BoundingBox"])
    }

    func testEncodingSubstitutionsRetainOrderAndTextSymbolsUseTheirSlots() throws {
        let result = try compile(#"""
        \documentclass{baren}
        \makeatletter
        \DeclareFontEncoding{Xx}{}{}
        \DeclareFontSubstitution{Xx}{old}{m}{n}
        {\DeclareFontSubstitution{Xx}{test}{bx}{it}}
        \DeclareFontEncoding{Xx}{}{}
        {\def\cdp@elt#1#2#3#4{\typeout{ENC=#1/#2/#3/#4}}\cdp@list}
        {\csname D@Xx\endcsname\typeout{DEFAULT=\default@family/\default@series/\default@shape}}
        \DeclareTextSymbol{\slot}{OT1}{65}
        {\DeclareTextSymbol{\slot}{OT1}{66}\typeout{INNER=\number\csname OT1\string\slot\endcsname}}
        \typeout{OUTER=\number\csname OT1\string\slot\endcsname}
        \begin{document}\fontencoding{OT1}\selectfont\slot\end{document}
        """#)
        XCTAssertEqual(result.messages, [
            "ENC=OML/cmm/m/it", "ENC=OMS/cmsy/m/n", "ENC=OT1/cmr/m/n", "ENC=T1/cmr/m/n",
            "ENC=TS1/cmr/m/n", "ENC=OMX/cmex/m/n", "ENC=U/cmr/m/n", "ENC=Xx/test/bx/it",
            "DEFAULT=test/bx/it", "INNER=66", "OUTER=65",
        ])
        XCTAssertEqual(result.pages[0].runs.filter { $0.role == "body" }.map(\.texSlot), [65])
        XCTAssertThrowsError(try compile(#"\documentclass{baren}\DeclareFontSubstitution{missing}{cmr}{m}{n}\begin{document}X\end{document}"#))
        XCTAssertThrowsError(try compile(#"\documentclass{baren}\begin{document}\DeclareTextSymbol{\bad}{OT1}{66}\end{document}"#))
    }

    func testDeclaredComputerModernRangesUseRequestedSizeAndRestoreAtGroupEnd() throws {
        let result = try compile(#"""
        \documentclass{baren}
        \DeclareFontShape{OT1}{cmr}{m}{n}{<-8.5>cmr8<8.5-11.5>cmr10<11.5->cmr12}{}
        \DeclareFontShape{OT1}{cmr}{bx}{n}{<8><9><10><12>gen*cmbx}{}
        \begin{document}
        \fontsize{9.25}{12}\selectfont A{\bfseries B}{\fontsize{11.5}{14}\selectfont C}D
        \end{document}
        """#)
        let runs = result.pages[0].runs.filter { $0.role == "body" }
        XCTAssertEqual(runs.map(\.texFont), ["cmr10", "cmbx9", "cmr12", "cmr10"])
        XCTAssertEqual(runs.map(\.sizeSP), [606208, 589824, 753664, 606208])
        XCTAssertEqual(runs.first?.advanceSP, 454657)
    }

    func testBundledProfileKeepsItsBodyAndFolioAfterStockShapeDeclaration() throws {
        let source = #"""
        \documentclass{baren}
        \DeclareFontFamily{OT1}{cmr}{}
        \DeclareFontShape{OT1}{cmr}{m}{n}{<->cmr10}{}
        \pagestyle{plain}
        \begin{document}Test\end{document}
        """#
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.pages[0].runs.filter { $0.role == "footer" }.map(\.text).joined(), "1")
        XCTAssertTrue(result.pages[0].runs.allSatisfy { $0.texFont == nil })
    }

    func testEncodingCompositeUsesSlotReplacementAndPreservesFallback() throws {
        let result = try compile(#"""
        \documentclass{baren}
        \DeclareTextCommand{\pair}{OT1}[1]{F#1}
        \DeclareTextComposite{\pair}{OT1}{X}{65}
        \DeclareTextCompositeCommand{\pair}{OT1}{Y}{BC}
        \DeclareTextComposite{\r}{OT1}{A}{68}
        \begin{document}\fontencoding{OT1}\selectfont
        \pair X\pair Y\pair Z\r{A}\r{B}
        \end{document}
        """#)
        // The final ring and base remain distinct DVI glyphs.
        XCTAssertEqual(result.pages[0].runs.filter { $0.role == "body" }.map(\.texSlot),
                       [65, 66, 67, 70, 90, 68, 23, 66])
    }

    func testPrintedCounterRecognizesTheDirectDecimalExpansion() throws {
        let preamble = #"\documentclass{baren}\makeatletter\pagestyle{plain}\def\thepage{\the\c@page}"#
        let doc = try compile(preamble + #"\begin{document}X\clearpage Y\end{document}"#)
        XCTAssertEqual(doc.pages.map { page in page.runs.filter { $0.role == "footer" }.map(\.text).joined() },
                       ["1", "2"])
        XCTAssertThrowsError(try compile(preamble + #"\def\thepage{A\the\c@page}\begin{document}X\end{document}"#))
    }

    func testDriverGroupsCheckTheSelectedMediaAndRejectMismatches() throws {
        let before = #"\documentclass{baren}\AtBeginDvi{"#
        let after = #"}\begin{document}X\end{document}"#
        _ = try compile(before + #"\begingroup\ifdim\paperwidth>0pt \special{papersize=\the\paperwidth,\the\paperheight}\else\special{wrong}\fi\endgroup"# + after)
        for invalid in [#"\endgroup"#, #"\begingroup"#,
                        #"\begingroup\special{papersize=1pt,1pt}\endgroup"#,
                        #"\begingroup\special{unsupported}\endgroup"#] {
            XCTAssertThrowsError(try compile(before + invalid + after))
        }
    }
}
