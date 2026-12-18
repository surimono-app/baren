import Foundation
import XCTest
@testable import BarenCore

final class PagePenaltyTests: XCTestCase {
    private func compile(_ body: String, settings: String = "") throws -> PageDocument {
        let input = #"\documentclass{pageproof}\textwidth=34pt \textheight=34pt \parindent=0pt \parskip=0pt "#
            + #"\interlinepenalty=0 \clubpenalty=0 \widowpenalty=0 "# + settings
            + #"\begin{document}"# + body + #"\end{document}"#
        let cls = #"\renewcommand\normalsize{\fontsize{10pt}{12pt}\selectfont}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": input, "pageproof.cls": cls])
    }

    private func pageText(_ document: PageDocument) -> [String] {
        document.pages.map { $0.runs.map(\.text).joined() }
    }

    func testWidowClubAndInterlineChangeRealPageMembership() throws {
        let widow = #"111 222 333 444\par 555 666 777 888"#
        XCTAssertEqual(pageText(try compile(widow)), ["111222333444555666","777888"])
        XCTAssertEqual(pageText(try compile(widow, settings: #"\widowpenalty=10000 "#)),
                       ["111222333444","555666777888"])
        let club = #"111\par 222\par 333 444 555 666 777 888"#
        XCTAssertEqual(pageText(try compile(club)), ["111222333444","555666777888"])
        XCTAssertEqual(pageText(try compile(club, settings: #"\clubpenalty=10000 "#)),
                       ["111222","333444555666777888"])
        let unbreakable = #"111 222 333 444 555 666 777 888\par 999"#
        XCTAssertEqual(pageText(try compile(unbreakable, settings: #"\interlinepenalty=10000 "#)),
                       ["111222333444555666777888","999"])
    }

    func testPackingRetainsAnInterlinePenaltyUntilTheBoxIsOpened() throws {
        let box = #"\setbox2=\vbox{\noindent A\penalty-10000 B\par}"#
        let special = #"\interlinepenalty=-10018 "#
        let intact = try compile(box + #"\setbox3=\vbox{\unvcopy2\setbox4=\lastbox\unskip\edef\Trace{\number\lastpenalty}\typeout{PFX:\Trace}\box4}\box3"#,
                                 settings: special)
        XCTAssertEqual(intact.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:-10018"])
        XCTAssertEqual(pageText(intact), ["AB"])
        XCTAssertThrowsError(try compile(box + #"\unvbox2"#, settings: special)) {
            XCTAssertTrue(String(describing: $0).contains("LaTeX special output penalty -10018"), "\($0)")
        }
        XCTAssertEqual(pageText(try compile(box + #"\unvbox2"#, settings: #"\interlinepenalty=-10000 "#)), ["A", "B"])
    }

    func testForcedInterlinePenaltyDoesNotBypassThePackedHeightLimit() throws {
        let settings = #"\interlinepenalty=-10000 "#
        let body = #"""
        \setbox2=\vbox{\baselineskip=9000pt
        \noindent A\penalty-10000 B\penalty-10000 C\penalty-10000 D\par}\box2
        """#
        XCTAssertThrowsError(try compile(body, settings: settings)) {
            let diagnostic = $0 as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.reason, "Paragraph inside vertical box exceeds the permitted height", "\($0)")
            XCTAssertEqual(diagnostic?.point, SourcePoint(file: "main.tex", line: 2, column: 1))
        }
        // With no further cut, the final line contributes to the height
        // checked at box closure, even if the contents are never unboxed.
        func tall(_ skip: Int) throws -> PageDocument {
            try compile(#"\setbox2=\vbox{\baselineskip=\#(skip)pt \noindent A\penalty-10000 B\par}Z"#,
                        settings: settings)
        }
        XCTAssertEqual(pageText(try tall(16_000)), ["Z"])
        XCTAssertThrowsError(try tall(16_383)) {
            XCTAssertTrue(String(describing: $0).contains("Packed vertical box exceeds the TeX dimension range"), "\($0)")
        }
    }

    func testSplitUsesTheFirstForcedInterlinePenalty() throws {
        let document = try compile(#"""
        \setbox2=\vbox{\noindent A\penalty-10000 B\penalty-10000 C\par}
        \setbox3=\vsplit2 to100pt
        \box3\newpage\box2
        """#, settings: #"\textheight=200pt\interlinepenalty=-10018 "#)
        XCTAssertEqual(pageText(document), ["A", "BC"])
    }

    func testSelectedStandardSpecialPenaltyCannotShipAsAnOrdinaryPage() throws {
        let lines = #"\noindent A\penalty-10000 B\par"#
        for penalty in [-10_001, -10_002, -10_003, -10_004, -10_018] {
            for (body, setup) in [
                (lines, "\\interlinepenalty=\(penalty) "),
                ("\\noindent A\\par\\penalty\(penalty) \\noindent B\\par", ""),
                ("\\setbox2=\\vbox{\\hbox{A}\\penalty\(penalty) \\hbox{B}}\\unvbox2", "")
            ] {
                XCTAssertThrowsError(try compile(body, settings: setup)) { error in
                    XCTAssertTrue(String(describing: error).contains("LaTeX special output penalty \(penalty)"),
                                  "\(setup)\(body): \(error)")
                }
            }
        }
        // Changing the next column's setup does not replace the standard
        // routine's special-output branch.
        XCTAssertThrowsError(try compile(#"A\par\penalty-10018 B"#,
            settings: #"\makeatletter\def\@startcolumn{\typeout{NEXT}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("LaTeX special output penalty -10018"), "\($0)")
        }
        // Only a vertical penalty selected for output enters the routine.
        XCTAssertEqual(pageText(try compile(#"\penalty-10018 \noindent A\penalty-10018 B\par"#)), ["AB"])
        XCTAssertEqual(pageText(try compile(lines, settings: #"\interlinepenalty=-10000 "#)), ["A", "B"])
        XCTAssertEqual(pageText(try compile(#"A\clearpage B"#)), ["A", "B"])
    }

    func testFiniteCostAndVerticalPackingUseTheSameGlue() throws {
        let body = #"111\par 222\par\penaltyVALUE 333\par 444\par 555"#
        let zero = try compile(body.replacingOccurrences(of: "VALUE", with: "0"), settings: #"\parskip=0pt plus 10pt "#)
        let favored = try compile(body.replacingOccurrences(of: "VALUE", with: "-300"), settings: #"\parskip=0pt plus 10pt "#)
        XCTAssertEqual(pageText(zero), ["111222333", "444555"])
        XCTAssertEqual(pageText(favored), ["111222", "333444555"])
        let runs = try XCTUnwrap(favored.pages.first).runs
        XCTAssertEqual(runs[1].ySP - runs[0].ySP, 24 * 65_536)
    }

    func testAliasesAndGroupedAssignmentsBehaveAsTeXIntegers() throws {
        let document = try compile(#"""
        \let\CW\clubpenalty
        \CW=12 {\advance\clubpenalty by 4 \typeout{INNER=\the\CW}}
        \typeout{OUTER=\the\clubpenalty}
        {\global\multiply\CW by 3 }\ifnum\CW=36 \typeout{GLOBAL=\the\CW}\fi
        \typeout{DEFAULT=\the\displaywidowpenalty/\the\brokenpenalty/\the\predisplaypenalty/\the\postdisplaypenalty}
        X
        """#)
        XCTAssertEqual(document.messages, ["INNER=16","OUTER=12","GLOBAL=36","DEFAULT=50/100/10000/0"])
    }

    func testExplicitAndConsecutiveEjectsAndCounterTiming() throws {
        let document = try compile(#"""
        \penalty-10000 111\par 222\par
        \typeout{OLD=\thepage}\penalty-10000 \penalty-10000 \typeout{NEW=\thepage}333
        """#)
        XCTAssertEqual(pageText(document), ["111222","333"])
        XCTAssertEqual(document.messages, ["OLD=1","NEW=2"])
    }

    func testDeferredMarksTravelWithTheBrokenLineAndRunAtShipout() throws {
        let metrics = try TeXFontMetrics(data: Data(PackageResources.barenroman_tfm))
        let source = SourcePoint(file: "main.tex", line: 2, column: 3)
        var layout = ParagraphLayout(metrics: metrics)
        for event: EngineEvent in [
            .classDocument, .textAreaTopOffset(10 * 65_536), .dimension("textheight",34 * 65_536),
            .dimension("textwidth",34 * 65_536), .dimension("parskip",0), .dimension("baselineskip",12 * 65_536),
            .pageNumber(7, localDepth: nil), .text("111 222 333 444",source), .paragraph,
            .text("55",source), .deferredIO(1), .inlineAnchor("midword",source), .text("5 666 777 888",source), .deferredIO(2)
        ] { try layout.consume(event) }
        XCTAssertTrue(layout.takeStandardOutputTransitions().flatMap(\.writes).isEmpty)
        var penalties = PagePenalties()
        penalties.club = 0
        penalties.widow = 10_000
        try layout.consume(.pagePenalties(penalties))
        try layout.consume(.paragraph)
        XCTAssertTrue(layout.takeStandardOutputTransitions().flatMap(\.writes).isEmpty)
        let document = try layout.build(EngineResult(events: [], inputs: [], messages: []))
        let records = layout.takeStandardOutputTransitions().flatMap(\.writes)
        XCTAssertEqual(records.map(\.id), [1,2])
        XCTAssertEqual(records.map(\.page), [8,8])
        XCTAssertEqual(pageText(document), ["111222333444","555666777888"])
        let page = document.pages[1]
        let anchor = try XCTUnwrap(page.anchors.first)
        XCTAssertEqual(anchor.id, "midword")
        XCTAssertEqual(anchor.xSP, page.runs[0].xSP + page.runs[0].advanceSP)
        XCTAssertEqual(anchor.ySP, page.runs[0].ySP)
        XCTAssertTrue(layout.takeStandardOutputTransitions().flatMap(\.writes).isEmpty)
    }

    func testHorizontalForcedAndForbiddenBreaksAndDiscretionaryInk() throws {
        let forced = try compile(#"11\penalty-10000 22"#)
        XCTAssertEqual(Set(forced.pages[0].runs.map(\.ySP)).count, 2)
        let joined = try compile(#"1111\penalty10000 2222"#)
        XCTAssertEqual(Set(joined.pages[0].runs.map(\.ySP)).count, 1)
        let hyphenated = try compile(#"111\-222\-333"#, settings: #"\textwidth=20pt "#)
        XCTAssertEqual(pageText(hyphenated), ["111-222-333"])
        XCTAssertEqual(Set(hyphenated.pages[0].runs.map(\.ySP)).count, 3)
        let whole = try compile(#"11\-22"#)
        XCTAssertEqual(pageText(whole), ["1122"])
    }

    func testUnpenaltyRemovesOnlyTheLastExplicitPenalty() throws {
        let removed = try compile(#"11\penalty-10000\unpenalty 22"#)
        XCTAssertEqual(Set(removed.pages[0].runs.map(\.ySP)).count, 1)

        let retained = try compile(#"11\penalty-10000 \penalty0\unpenalty 22"#)
        XCTAssertEqual(Set(retained.pages[0].runs.map(\.ySP)).count, 2)

        let discretionary = try compile(#"111\-\unpenalty 222"#, settings: #"\textwidth=20pt "#)
        XCTAssertEqual(pageText(discretionary), ["111-222"])
    }
    func testDiscretionaryPagePenaltyOnlyCountsAfterAChosenHyphen() throws {
        let body = #"111\par 222\par 333\-444\-555"#
        let free = try compile(body, settings: #"\hyphenpenalty=-10000 \brokenpenalty=0 "#)
        let blocked = try compile(body, settings: #"\hyphenpenalty=-10000 \brokenpenalty=10000 "#)
        XCTAssertEqual(pageText(free), ["111222333-", "444-555"])
        XCTAssertEqual(pageText(blocked), ["111222", "333-444-555"])
    }

    func testPreDisplayEjectAndSeparateDisplayWidowParameter() throws {
        let skips = #"\abovedisplayskip=0pt \abovedisplayshortskip=0pt \belowdisplayskip=0pt \belowdisplayshortskip=0pt "#
        let body = #"111\par 222\par 333 444 555 666 \[1\] 777"#
        let free = try compile(body, settings: skips + #"\displaywidowpenalty=0 "#)
        let blocked = try compile(body, settings: skips + #"\displaywidowpenalty=10000 "#)
        XCTAssertEqual(pageText(free), ["111222333444", "5556661777"])
        XCTAssertEqual(pageText(blocked), ["111222", "3334445556661", "777"])
        let ejected = try compile(#"111\par 222 \[1\] 333"#, settings: skips + #"\predisplaypenalty=-10000 "#)
        XCTAssertEqual(pageText(ejected), ["111222", "1333"])
        XCTAssertEqual(ejected.pages[0].runs[0].ySP, ejected.pages[1].runs[0].ySP)
    }

    func testOverflowAtAForcedBreakReplaysItBeforeTheNextToken() throws {
        let document = try compile(#"1\par 2\par 3\par\penalty-10000 \typeout{PAGE=\thepage}4"#,
                                   settings: #"\textheight=22pt "#)
        XCTAssertEqual(pageText(document), ["12","3","4"])
        XCTAssertEqual(document.messages, ["PAGE=3"])
    }

    func testUnsuitableInfinitePageShrinkDiagnosesAtUse() throws {
        XCTAssertThrowsError(try compile(#"111\par\vskip0pt minus 1fil 222"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Infinite glue shrinkage"))
        }
        XCTAssertNoThrow(try compile(#"\vskip0pt minus 1fil 111"#))
    }

    func testTopskipMinimumAppliesBetweenTheDocumentHooksOnly() throws {
        let settings = #"""
        \topskip=0pt plus1fil minus5pt\relax
        \AtBeginDocument{\typeout{PFX:hook=\the\topskip}\topskip=-3pt plus1pt minus2pt\relax}
        \AddToHook{begindocument/end}{\typeout{PFX:end=\the\topskip}\topskip=-5pt plus1pt\relax}
        """#
        let document = try compile(#"""
        \typeout{PFX:start=\the\topskip}
        \topskip=0pt plus3pt minus2pt\relax\typeout{PFX:body=\the\topskip}A
        """#, settings: settings)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:hook=0.0pt plus 1.0fil minus 5.0pt", "PFX:end=0.00002pt",
            "PFX:start=-5.0pt plus 1.0pt", "PFX:body=0.0pt plus 3.0pt minus 2.0pt"
        ])
    }

    func testTopskipReplacesTheWholeGlueOnlyBelowOneScaledPoint() throws {
        for (value, expected) in [
            ("0pt plus1fil minus5pt", "0.00002pt"),
            ("1sp plus2pt minus1pt", "0.00002pt plus 2.0pt minus 1.0pt"),
            ("13.25pt plus2pt minus1.25pt", "13.25pt plus 2.0pt minus 1.25pt")
        ] {
            let document = try compile(#"\typeout{PFX:\the\topskip}A"#, settings: #"\topskip=\#(value)\relax"#)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:" + expected], value)
        }
    }

    func testTopskipMinimumReachesTheFirstEmptyBoxAndDiscardsStretch() throws {
        let body = #"\hbox{}\noindent A\par"#
        let fromPreamble = try compile(body, settings: #"\topskip=0pt plus1fil minus5pt\relax"#)
        let fromBody = try compile(#"\topskip=0pt\relax"# + body)
        let baseline = texDimension("1in")! + 12 * 65_536
        XCTAssertEqual(fromPreamble.pages.first?.runs.first?.ySP, baseline + 1)
        XCTAssertEqual(fromBody.pages.first?.runs.first?.ySP, baseline)
    }

    func testZeroTopskipPlacesTheTopOfTheFirstGlyphAtTheTextOrigin() throws {
        let document = try compile(#"\topskip=0pt X"#)
        let first = try XCTUnwrap(document.pages[0].runs.first)
        let metrics = try TeXFontMetrics(data: Data(PackageResources.barenroman_tfm))
        let ink = try XCTUnwrap(metrics.height(of: 88, at: 10 * 65_536))
        XCTAssertEqual(first.ySP, texDimension("1in")! + ink)
    }

    func testVerticalWhatsitAfterASelectedCutShiftsToTheFollowingPage() throws {
        let source = #"111\par 222\par\penalty-300 \write16{MARK=\thepage}333\par 444\par 555"#
        let document = try compile(source, settings: #"\parskip=0pt plus 10pt "#)
        XCTAssertEqual(pageText(document), ["111222", "333444555"])
        XCTAssertTrue(document.messages.contains("MARK=2"))
    }

}
