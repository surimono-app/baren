import Foundation
import XCTest
@testable import BarenCore

final class ClearPageDepthTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/clearpage-depth")
    }
    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
    }
    private func compile(_ original: String) throws -> PageDocument {
        let source = original.replacingOccurrences(of: #"\\documentclass(?:\[[^\]]*\])?\{article\}"#,
            with: NSRegularExpression.escapedTemplate(for: #"\documentclass{probe}"#), options: .regularExpression)
        let size = original.contains("[11pt]") ? "10.95" : original.contains("[12pt]") ? "12" : "10"
        let baseline = original.contains("[11pt]") ? "13.6" : original.contains("[12pt]") ? "14.5" : "12"
        let initial = #"""
        \def\normalsize{\fontsize{SIZEpt}{BASELINEpt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#.replacingOccurrences(of: "SIZE", with: size).replacingOccurrences(of: "BASELINE", with: baseline)
        let duplex = original.contains("[twoside]") ? #"\let\if@twoside\iftrue"# : ""
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": duplex + initial],
                                 fontProfile: .computerModern)
    }
    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0)
        XCTAssertEqual(try compile(source(name)).messages.filter { $0.hasPrefix("CLEARDEPTH:") }, expected.trace, name)
    }
    private func splitClearPage(_ body: String, top: String = "10pt minus10pt") throws -> PageDocument {
        try compile(#"""
        \documentclass{article}\pagestyle{empty}\textwidth=180pt\textheight=144pt
        \parskip=0pt\parindent=0pt\raggedbottom\topskip=\#(top)\relax
        \def\readpage{\edef\probe{\number\prevdepth/\number\lastnodetype/\number\lastpenalty}%
          \typeout{SPLIT:\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink/\probe}}
        \begin{document}
        \#(body)
        \end{document}
        """#)
    }

    func testSplitToZeroReturnsTheEmptyBoxOnlyWhenTheTopGlueCanShrinkEnough() throws {
        // The first breakpoint follows the write. A feasible forced break
        // after the empty vbox beats it, keeping both the glue and the box.
        let body = #"\clearpage\readpage\noindent A\par\readpage"#
        let short = try splitClearPage(body, top: "10pt minus9.99pt")
        XCTAssertEqual(short.pages.map { $0.runs.map(\.ySP) }, [[8_865_055]])
        XCTAssertEqual(short.messages.first { $0.hasPrefix("SPLIT:") }, "SPLIT:1/0/1073741823/0/0/13/10000")
        let equal = try splitClearPage(body)
        XCTAssertEqual(equal.pages.map { $0.runs.map(\.ySP) }, [[9_651_487]])
        XCTAssertEqual(equal.messages.filter { $0.hasPrefix("SPLIT:") }, [
            "SPLIT:1/655360/9437184/655360/0/13/10000",
            "SPLIT:1/1441792/9437184/655360/0/1/0"
        ])
        let zero = try splitClearPage(#"\topskip=0pt\relax"# + body)
        XCTAssertEqual(zero.pages.map { $0.runs.map(\.ySP) }, [[8_996_127]])
        XCTAssertEqual(zero.messages.first { $0.hasPrefix("SPLIT:") }, "SPLIT:1/0/9437184/0/0/13/10000")
    }

    func testTheReturnedBoxFreezesHeightAndOnlyARealEjectShipsItAlone() throws {
        for after in [#"\topskip=18pt\relax"#, #"\vsize=35pt\relax"#] {
            let doc = try splitClearPage(#"\clearpage"# + after + #"\readpage\noindent A\par"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) }, [[9_651_487]])
            XCTAssertEqual(doc.messages.first { $0.hasPrefix("SPLIT:") }, "SPLIT:1/655360/9437184/655360/0/13/10000")
        }
        let again = try splitClearPage(#"\clearpage\clearpage\noindent A\par"#)
        XCTAssertEqual(again.pages.map { $0.runs.map(\.ySP) }, [[], [9_651_487]])
        let next = try splitClearPage(#"\clearpage\newpage\noindent A\par"#)
        XCTAssertEqual(next.pages.map { $0.runs.map(\.ySP) }, [[], [8_865_055]])
        let last = try splitClearPage(#"\noindent Q\par\clearpage"#)
        XCTAssertEqual(last.pages.map { $0.runs.map(\.ySP) }, [[8_865_055], []])
    }

    func testClearPrefixDoesNotFreezeTheMarginBeforePageRenumbering() throws {
        func duplex(_ body: String) throws -> [Int64] {
            try compile(#"""
            \documentclass[twoside]{article}\pagestyle{empty}\textwidth=180pt
            \oddsidemargin=20pt\evensidemargin=42pt\topskip=10pt minus10pt
            \begin{document}\#(body)\end{document}
            """#).pages.flatMap { $0.runs.map(\.xSP) }
        }
        XCTAssertEqual(try duplex(#"\clearpage\setcounter{page}{4}\noindent A"#), [7_488_799])
        XCTAssertEqual(try duplex(#"\noindent Q\par\clearpage\setcounter{page}{1}\noindent A"#),
                       [6_047_007, 6_047_007])
        XCTAssertEqual(try duplex(#"\clearpage{\count0=2 }\noindent A"#), [6_047_007])
    }

    func testChangingSidesMovesEarlierPositionsAndBothHeldColumnsTogether() throws {
        func duplex(_ body: String) throws -> PageDocument {
            try compile(#"""
            \documentclass[twoside]{article}\pagestyle{empty}\textwidth=180pt
            \oddsidemargin=20pt\evensidemargin=42pt\topskip=10pt minus10pt
            \begin{document}\#(body)\end{document}
            """#)
        }
        let page = try duplex(#"""
        \clearpage\pdfsavepos\write16{POS:\the\pdflastxpos/\the\pdflastypos}%
        \setcounter{page}{4}\noindent A\par
        """#)
        XCTAssertEqual(page.messages.filter { $0.hasPrefix("POS:") }, ["POS:7488798/46515936"])
        let marked = try duplex(#"\clearpage\hypertarget{spot}{}\setcounter{page}{4}\noindent A\par"#)
        XCTAssertEqual(marked.pages.first?.anchors.map(\.xSP), [7_488_799])
        let columns = try duplex(#"""
        \twocolumn\noindent A\par\newpage\setcounter{page}{4}\noindent B\par
        """#)
        XCTAssertEqual(columns.pages.map { $0.runs.map(\.xSP) }, [[7_488_799, 13_714_719]])
    }

    func testLateRenumberingMovesEarlierBodyAndLinkBeforeComposingTheEvenHead() throws {
        let page = try XCTUnwrap(compile(#"""
        \documentclass[twoside]{article}\textwidth=180pt
        \oddsidemargin=20pt\evensidemargin=42pt
        \makeatletter
        \def\ps@fields{\def\@oddhead{O\hfil}\def\@evenhead{E\hfil}%
          \let\@oddfoot\@empty\let\@evenfoot\@empty}
        \pagestyle{fields}\makeatother
        \begin{document}
        \noindent\href{https://example.com}{A}\par
        \setcounter{page}{4}\noindent B\par\end{document}
        """#).pages.first)
        let head = page.runs.filter { $0.role == "header" }
        XCTAssertEqual(head.map(\.text), ["E"])
        XCTAssertEqual(head.map(\.xSP), [7_488_799])
        let body = page.runs.filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text), ["A", "B"])
        XCTAssertEqual(body.map(\.xSP), [7_488_799, 7_488_799])
        XCTAssertEqual(body.first?.link, "https://example.com")
    }

    func testClearPrefixRespectsOddPageAndSpacingAfterTheBreak() throws {
        let odd = try compile(#"""
        \documentclass[twoside]{article}\pagestyle{empty}
        \begin{document}\topskip=0pt\noindent Q\par\cleardoublepage\noindent A\end{document}
        """#)
        XCTAssertEqual(odd.pages.map { $0.runs.map(\.ySP) }, [[8_657_523], [], [8_657_523]])
        let space = try splitClearPage(#"\topskip=0pt\clearpage\vspace{1cm}\noindent A"#)
        XCTAssertEqual(space.pages.map { $0.runs.map(\.ySP) }, [[10_860_806]])
    }

    func testTerminalClearPrefixDoesNotShipPostDocumentWhatsits() throws {
        func after(_ body: String) throws -> PageDocument {
            try compile(#"""
            \documentclass{article}\pagestyle{empty}\topskip=10pt minus10pt
            \AddToHook{enddocument/afterlastpage}{\#(body)}
            \begin{document}\noindent Q\par\end{document}
            """#)
        }
        let unshipped = try after(#"\mark{M}\special{color push rgb 0 0 1}\special{color pop}\write16{TAIL:late}\immediate\write16{TAIL:now}"#)
        XCTAssertEqual(unshipped.pages.count, 1)
        XCTAssertEqual(unshipped.messages.filter { $0.hasPrefix("TAIL:") }, ["TAIL:now"])
        let shipped = try after(#"\write16{TAIL:\thepage}\noindent Z\par\newpage"#)
        XCTAssertEqual(shipped.pages.map { $0.runs.map(\.ySP) }, [[8_865_055], [9_651_487]])
        XCTAssertEqual(shipped.messages.filter { $0.hasPrefix("TAIL:") }, ["TAIL:2"])
    }

    func testAnEjectedPageDoesNotResetTheOuterVerticalNest() throws {
        // Traced before and after unboxing B on the new page. The distance
        // from B to Z also distinguishes baselineskip, lineskip and no glue.
        let cases: [(String, Int, Int64)] = [
            (#"\noindent X\par"#, 0, 786_432),
            (#"\noindent Ag\par"#, 127_431, 659_001),
            (#"\hbox{\vrule height3pt depth9pt width4pt}"#, 589_824, 513_364),
            (#"\hbox{\vrule height3pt depth0pt width1pt}"#, 0, 786_432),
            (#"\noindent X\par\prevdepth=-3pt"#, -196_608, 983_040),
            (#"\noindent X\par\prevdepth=-1000pt"#, -65_536_000, 447_828),
            (#"\noindent X\par\prevdepth=2pt"#, 131_072, 655_360)
        ]
        for command in [#"\newpage"#, #"\penalty-10000 "#, #"\clearpage"#] {
            for (material, before, distance) in cases {
                let source = #"""
                \documentclass{article}\pagestyle{empty}
                \def\depth#1{\dimen252=\prevdepth\typeout{CLEARDEPTH:#1=\number\dimen252}}
                \begin{document}\setbox3=\vbox{\hbox{B}}
                \#(material)\depth{before}\#(command)\depth{break}\unvbox3\depth{after}Z\par
                \end{document}
                """#
                let doc = try compile(source)
                let after = command == #"\clearpage"# ? 0 : before
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("CLEARDEPTH:") },
                    ["CLEARDEPTH:before=\(before)", "CLEARDEPTH:break=\(after)", "CLEARDEPTH:after=\(after)"], source)
                XCTAssertEqual(doc.pages.count, 2, source)
                let last = try XCTUnwrap(doc.pages.last)
                let b = try XCTUnwrap(last.runs.first { $0.text == "B" })
                let z = try XCTUnwrap(last.runs.first { $0.text == "Z" })
                XCTAssertEqual(z.ySP - b.ySP, command == #"\clearpage"# ? 786_432 : distance, source)
            }
        }
    }

    func test01FormatEntryAndArticle10pt() throws { try compare("01-format-entry-and-article-10pt.tex") }
    func test02Article11pt() throws { try compare("02-article-11pt.tex") }
    func test03Article12pt() throws { try compare("03-article-12pt.tex") }
    func test04SuppressedClassOnecolumn() throws { try compare("04-suppressed-class-onecolumn.tex") }
    func test05ExplicitBeforeDocument() throws { try compare("05-explicit-before-document.tex") }
    func test06BeginDocumentHookAssignment() throws { try compare("06-begin-document-hook-assignment.tex") }
    func test07NewpageClearpageAndColumnCommands() throws { try compare("07-newpage-clearpage-and-column-commands.tex") }
    func test08ClearpagePersistsAcrossGroup() throws { try compare("08-clearpage-persists-across-group.tex") }
    func test09ClearpageAfterParagraph() throws { try compare("09-clearpage-after-paragraph.tex") }
    func test10CleardoublepageTwoSided() throws { try compare("10-cleardoublepage-two-sided.tex") }
    func test11SavedClearpageAlias() throws { try compare("11-saved-clearpage-alias.tex") }
    func test15SavedNewpageMeaningRestored() throws { try compare("15-saved-newpage-meaning-restored.tex") }

    func test17RestoredOutputBeforeClearpage() throws { try compare("17-restored-output-before-clearpage.tex") }
    func test18CustomOutputEmptyNewpage() throws { try compare("18-custom-output-empty-newpage.tex") }

    func testCustomOutputAtClearingEmptyBoxRunsTheCallback() throws {
        for name in ["16-custom-output-empty-clearpage.tex", "19-custom-output-column-clearpage.tex",
                     "20-custom-output-double-clearpage.tex", "21-custom-output-two-sided-clearpage.tex"] {
            try compare(name)
        }
    }

    func testNoClassAndNewInternalListKeepIgnoredPreviousDepth() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": #"\dimen252=\prevdepth\typeout{CLEARDEPTH:bare=\number\dimen252}"#])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("CLEARDEPTH:") }, ["CLEARDEPTH:bare=-65536000"])
        let document = try compile(#"\documentclass{article}\setbox0=\vbox{\dimen252=\prevdepth\typeout{CLEARDEPTH:inner=\number\dimen252}}\begin{document}X\end{document}"#)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("CLEARDEPTH:") }, ["CLEARDEPTH:inner=-65536000"])
    }

    func testChangedNestedHelpersRetainExplicitBoundary() throws {
        for name in ["12-current-clearpage-before-column-switch.tex", "13-current-newpage-before-column-switch.tex",
                     "14-current-clearpage-before-double-page.tex"] {
            XCTAssertThrowsError(try compile(source(name))) { error in
                XCTAssertTrue(String(describing: error).contains("inside native column or double-page switching is unsupported"),
                              String(describing: error))
            }
        }
    }
}
