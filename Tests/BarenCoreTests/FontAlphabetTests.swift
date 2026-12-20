import XCTest
@testable import BarenCore

final class FontAlphabetTests: XCTestCase {
    private func compile(_ body: String, engine: BarenEngineProfile = .pTeX, preamble: String = "") throws -> PageDocument {
        let source = "\\documentclass{probe}\\makeatletter\n" + preamble + "\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                 fontProfile: .computerModern, engineProfile: engine)
    }

    func testCenteredTabularUsesTheSelectedMathAxisInsteadOfTheTextSize() throws {
        let body = #"""
        \fontsize{10}{20}\selectfont
        \def\measure#1{\setbox0=\hbox{\begin{tabular}[#1]{@{}ll@{}}和&A\end{tabular}}%
          \typeout{M-#1=\number\ht0/\number\dp0}}
        \measure{c}\measure{t}\measure{b}
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            for (size, expected) in [("12", "851968/458752"), ("9", "802816/507904")] {
                let doc = try compile(body, engine: engine, preamble: #"\DeclareMathSizes{10}{\#(size)}{8}{6}"#)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("M-") },
                               ["M-c=" + expected, "M-t=917500/393220", "M-b=917500/393220"])
            }
        }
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

    func testAlphabeticCountersExposeTheFormatMeaningAndUseLiveHelpers() throws {
        // hyperref tests the formatter with ifx before generating a
        // target. The zero branch is empty in the kernel's ifcase.
        let doc = try compile(#"""
        \def\check#1{\ifcase#1\or A\or B\or C\or D\or E\or F\or G\or H\or I\or J\or
          K\or L\or M\or N\or O\or P\or Q\or R\or S\or T\or U\or V\or W\or X\or
          Y\or Z\else\@ctrerr\fi}
        \ifx\@Alph\check\else\def\@Alph{Alph\number}\fi
        \typeout{zero=[\alph{partnum}\Alph{partnum}]}
        \setcounter{partnum}{2}\let\saved\@Alph
        \typeout{dest=\@Alph\c@partnum2/\Alph{partnum}2}
        {\def\@Alph#1{U\number#1}\def\@alph#1{l\number#1}
         \typeout{local=\Alph{partnum}/\alph{partnum}/\saved\c@partnum}}
        \setcounter{partnum}{26}\typeout{last=\Alph{partnum}/\alph{partnum}}X
        """#, engine: .standard, preamble: #"\newcounter{partnum}"#)
        XCTAssertEqual(doc.messages, ["zero=[]", "dest=B2/B2", "local=U2/l2/B", "last=Z/z"])
    }

    func testOutOfRangeAlphabeticCountersDoNotDisappear() {
        for value in [-1, 27] {
            for command in ["alph", "Alph"] {
                let input = "\\setcounter{partnum}{\(value)}\\\(command){partnum}X"
                XCTAssertThrowsError(try compile(input, engine: .standard, preamble: #"\newcounter{partnum}"#)) {
                    XCTAssertTrue(String(describing: $0).contains("Counter too large"), "\($0)")
                }
            }
        }
        XCTAssertThrowsError(try compile(#"\Alph{unknowncounter}X"#, engine: .standard))
    }

    func testAlphabeticPageStyleAndDirectCounterAgree() throws {
        let doc = try compile(#"""
        \pagenumbering{Alph}\setcounter{page}{26}\typeout{page=\thepage/\Alph{page}}
        \pagenumbering{alph}\setcounter{page}{2}\typeout{page=\thepage/\alph{page}}X
        """#, engine: .standard)
        XCTAssertEqual(doc.messages, ["page=Z/Z", "page=b/b"])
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
