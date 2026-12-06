import XCTest
@testable import BarenCore

final class FontAlphabetTests: XCTestCase {
    private func compile(_ body: String, engine: BarenEngineProfile = .pTeX, preamble: String = "") throws -> PageDocument {
        let source = "\\documentclass{probe}\\makeatletter\n" + preamble + "\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                 fontProfile: .computerModern, engineProfile: engine)
    }

    func testJapaneseAndRomanRequestsCanBeNestedIndependently() throws {
        for (engine, encoding) in [(BarenEngineProfile.pTeX, "JY1"), (.upTeX, "JY2")] {
            let doc = try compile(#"""
            \def\selection{\typeout{\k@encoding/\k@family/\f@family/\f@series}}
            \selection
            {\usefont{\kanjiencodingdefault}{\gtdefault}{m}{n}\selection
              {\usefont{OT1}{cmss}{bx}{n}\selection\noindent A日\par}
              \selection}\selection
            """#, engine: engine)
            XCTAssertEqual(doc.messages, ["mc/cmr/m", "gt/cmr/m", "gt/cmss/bx", "gt/cmr/m", "mc/cmr/m"].map { encoding + "/" + $0 })
            XCTAssertEqual(doc.pages.first?.runs.first?.texFont, "cmssbx10")
        }
    }

    func testExplicitAlphabetsExpandInOrderAndIgnoreFollowingSpaces() throws {
        let doc = try compile(#"""
        \noindent\usekanji{JY1}{gt}{m}{n} 日\useroman{OT1}{cmss}{bx}{n} A\par
        \usekanji{JT1}{mc}{m}{n}\typeout{\k@encoding/\k@family/\fontname\jfont/\fontname\tfont}
        \useroman{OT1}{cmss}{\f@series}{n}\typeout{\f@family/\f@series/\fontname\font}
        """#)
        XCTAssertEqual(doc.messages, ["JT1/mc/min10/tmin10", "cmss/bx/cmssbx10"])
        XCTAssertThrowsError(try compile(#"\useroman{JY1}{mc}{m}{n} X"#))
        XCTAssertThrowsError(try compile(#"\usekanji{OT1}{cmr}{m}{n} X"#))
        XCTAssertThrowsError(try compile(#"\usefont{JY3}{gt}{m}{n} X"#))
    }

    func testRomanUsefontReadsClassShapeAndRetainsTheRequestedFields() throws {
        let doc = try compile(#"""
        \noindent{\usefont{OT1}{cmss}{bx}{n}  A}\par
        \typeout{\f@family/\f@series}
        """#, engine: .standard, preamble: #"\DeclareFontShape{OT1}{cmss}{bx}{n}{<->cmss9}{}"#)
        XCTAssertEqual(doc.pages[0].runs.first?.texFont, "cmss9")
        XCTAssertEqual(doc.messages, ["cmr/m"])
    }

    func testAuthorLabelsAcceptBracedRegistersAndConsumeOneArgument() throws {
        let doc = try compile(#"""
        \@tempcntb=2 \typeout{test=\@alph{\@tempcntb}/\@Alph{26}/\@alph12}
        X
        """#)
        XCTAssertEqual(doc.messages, ["test=b/Z/a2"])
    }

    func testTabularRejectsHorizontalRuleInsideCellOrAfterColumnBreak() throws {
        for body in [#"A\hline B"#, #"A&\hline B"#, #"{\hline} A"#] {
            XCTAssertThrowsError(try compile(#"\begin{tabular}{ll}"# + body + #"\end{tabular}"#,
                                             engine: .standard))
        }
    }
}
