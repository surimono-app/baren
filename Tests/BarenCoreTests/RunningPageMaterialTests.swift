import Foundation
import XCTest
@testable import BarenCore

final class RunningPageMaterialTests: XCTestCase {
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{plain}
    """#

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/running-page-material")
    }

    private func compile(_ source: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#),
            "probe.cls": initial
        ], maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
    }

    func testSavedMatchesFollowThePhysicalOutputOrderButDoNotLeakAcrossPasses() throws {
        let source = #"""
        \documentclass{probe}\makeatletter\begin{document}
        \typeout{FIRST=\pdflastmatch0}
        \edef\done{\pdfmatch{ab}{ab}}
        \def\@oddhead{\typeout{HEAD=\pdflastmatch0}\ifnum\pdfmatch{([A-Z])}{hiK}=1 H\fi\hfil}
        \def\@oddfoot{\typeout{FOOT=\pdflastmatch1}\hfil\thepage\hfil}
        A\pageref{B}\newpage\typeout{AFTER=\pdflastmatch0}\pagestyle{plain}B\label{B}
        \end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                              fontProfile: .computerModern)
        XCTAssertGreaterThan(result.auxiliary.passes, 1)
        XCTAssertEqual(result.document.messages.filter { $0.contains("->") },
                       ["FIRST=-1->", "HEAD=0->ab", "FOOT=2->K", "AFTER=2->K"])
    }

    func testColumnTopExpansionsPublishTheirSavedMatch() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter\begin{document}
        \edef\tmp{\pdfmatch{b}{ab}}
        \def\@texttop{\ifnum\pdfmatch{T}{fooT}=1 \vskip0pt\fi}
        A\newpage\typeout{TOP=\pdflastmatch0}
        \let\@texttop\relax B\end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TOP=") }, ["TOP=3->T"])
    }

    func testParagraphEndCommandsStayInertInTheHeaderBox() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter
        \begin{document}
        \def\@oddhead{A\par B\RawParEnd C\endgraf D\hfil}
        X\end{document}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["ABCD"])
    }

    func testChangesToPlainFieldsAfterSelectionReachTheShippedPage() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter
        \begin{document}
        \def\@oddhead{\font\h=cmr10\relax\h H\hfil}
        \edef\save{\the\font}
        X\newpage\typeout{HEAD=\expandafter\string\save}
        \def\@oddfoot{F\hfil}Y\newpage
        \pagestyle{plain}Z
        \end{document}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["H", "H", ""])
        XCTAssertEqual(fieldText(doc, "footer"), ["1", "F", "3"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("HEAD=") }, [#"HEAD=\h"#])
    }

    func testLatePlainFieldsRespectScopeActiveSideAndOnePageOverrides() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter
        \begin{document}
        \def\@evenhead{\bad}\def\@evenfoot{\bad}
        \begingroup
          \def\@oddhead{A\hfil}\def\@oddfoot{B\hfil}
          X\newpage \thispagestyle{empty}Y\newpage
        \endgroup Z\newpage
        \def\@oddhead{\bad}\thispagestyle{plain}W
        \end{document}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["A", "", "", ""])
        XCTAssertEqual(fieldText(doc, "footer"), ["B", "", "3", "4"])
    }

    func testLatePlainFieldsCannotDropUnknownCommandsOrPersistentFonts() {
        for (content, reason) in [(#"\bad"#, "bad"), (#"\global\font\bad=cmr10"#, "persistent font assignment"),
                                  (#"\font\bad=unavailable"#, "Unavailable physical text font")] {
            XCTAssertThrowsError(try compile(#"\documentclass{article}\makeatletter\begin{document}\def\@oddhead{"#
                + content + #"}X\end{document}"#), content) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }

    func testEvenPlainFieldChangedInPreambleAlsoReachesLastPageInReader() throws {
        let source = #"""
        \documentclass{article}\makeatletter\@twosidetrue
        \def\@evenfoot{E\thepage\hfil}
        \begin{document}A\newpage B\newpage C\newpage D\end{document}
        """#
        let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                      marginsMM: .init(top: 18.25, right: 8.5, bottom: 20.75, left: 4.125))
        for layout in [nil, reader] {
            let doc = try compile(source, reader: layout)
            XCTAssertEqual(fieldText(doc, "footer"), ["1", "E2", "3", "E4"])
        }
    }

    func testRunningHeadKeepsNewlySelectedLocalFontAndLeavesBodyAlone() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter
        \def\ps@fields{\ps@empty\def\@oddhead{\font\h=cmr12\relax\h H\hfil}}
        \pagestyle{fields}
        \begin{document}A\newpage B\end{document}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["H", "H"])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.role == "header" }.compactMap(\.texFont), ["cmr12", "cmr12"])
        XCTAssertEqual(runs.filter { $0.role == "body" }.compactMap(\.texFont), ["cmr10", "cmr10"])
    }

    func testChangingPlainFooterInTwoColumnsCannotSilentlyUseTheFolio() {
        XCTAssertThrowsError(try compile(#"""
        \documentclass{article}\makeatletter\begin{document}
        \twocolumn\def\@oddfoot{F\hfil}A\end{document}
        """#)) {
            XCTAssertTrue(String(describing: $0).lowercased().contains("column"), String(describing: $0))
        }
    }

    private let livePlain = #"""
    \documentclass{article}\makeatletter
    \def\ps@plain{\ps@empty\def\@oddfoot{Left\hfil Right}\let\@evenfoot\@oddfoot}
    \pagestyle{plain}\makeatother
    """#

    private let splitFields = #"""
    \documentclass{article}\makeatletter
    \def\ps@headings{\ps@empty\def\@oddhead{H\hfil\thepage}\def\@oddfoot{\hfil F\thepage}}
    \def\ps@plain{\ps@empty\def\@oddfoot{P\hfil\thepage}}
    \pagestyle{headings}\makeatother
    """#

    private func fieldText(_ doc: PageDocument, _ role: String) -> [String] {
        doc.pages.map { $0.runs.filter { $0.role == role }.map(\.text).joined() }
    }

    private func latinColumns(_ body: String, beforeSwitch: Bool,
                              engine: BarenEngineProfile) throws -> PageDocument {
        let fields = #"""
        \documentclass{probe}\makeatletter\@twosidetrue
        \def\ps@outside{%
          \def\@oddhead{\typeout{HEAD=\thepage,\if@firstcolumn Y\else N\fi,\the\col@number}O\hfil\thepage}%
          \def\@evenhead{\typeout{HEAD=\thepage,\if@firstcolumn Y\else N\fi,\the\col@number}\thepage\hfil E}%
          \def\@oddfoot{\typeout{FOOT=\thepage}B\hfil\thepage}%
          \def\@evenfoot{\typeout{FOOT=\thepage}\thepage\hfil C}}
        """#
        let setup = beforeSwitch ? #"\pagestyle{outside}\begin{document}\twocolumn"#
                                 : #"\twocolumn\pagestyle{outside}\begin{document}"#
        return try Baren.compile(entry: "main.tex", files: [
            "probe.cls": initial, "main.tex": fields + setup + body + #"\end{document}"#
        ], fontProfile: .computerModern, engineProfile: engine)
    }

    func testLatinRunningProgramsWaitForBothColumnsAndUseThePhysicalSide() throws {
        for engine in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            for beforeSwitch in [false, true] {
                let doc = try latinColumns(#"""
                \noindent A\newpage B\newpage C\newpage D\par
                """#, beforeSwitch: beforeSwitch, engine: engine)
                XCTAssertEqual(fieldText(doc, "body"), ["AB", "CD"])
                XCTAssertEqual(fieldText(doc, "header"), ["O1", "2E"])
                XCTAssertEqual(fieldText(doc, "footer"), ["B1", "2C"])
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("HEAD=") || $0.hasPrefix("FOOT=") },
                               ["HEAD=1,Y,2", "FOOT=1", "HEAD=2,Y,2", "FOOT=2"])
            }
        }
    }

    func testFloatOnlyPagesKeepPairedRunningFieldsAndWriteOrder() throws {
        let dist = try ReferenceTeX.current.distribution()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        func render(_ second: String, engine: BarenEngineProfile) throws -> PageDocument {
            let source = #"""
            \documentclass[twocolumn,twoside]{article}
            \makeatletter
            \def\ps@headings{\let\@oddfoot\@empty\let\@evenfoot\@empty
            \def\@oddhead{\typeout{O=\thepage}H\rightmark\unskip\hfil\thepage}
            \def\@evenhead{\typeout{E=\thepage}Q\leftmark\unskip\hfil\thepage}
            \let\@mkboth\@gobbletwo\let\sectionmark\@gobble\let\subsectionmark\@gobble}
            \pagestyle{headings}
            \begin{document}
            \markboth{L}{R}\noindent A.
            \begin{figure*}[p]\noindent X\write16{X=\thepage}\rule{10pt}{320pt}\par\end{figure*}
            \#(second)
            \newpage\noindent B.\newpage\noindent C.\newpage\noindent D.\par
            \end{document}
            """#
            try source.write(to: root.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
            return try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1, texmf: dist,
                fontProfile: .computerModern, engineProfile: engine).document
        }
        let more = #"\begin{figure*}[p]\noindent Y\write16{Y=\thepage}\rule{10pt}{320pt}\par\end{figure*}"#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let one = try render("", engine: engine)
            XCTAssertEqual(fieldText(one, "header"), ["HR1", "QL2", "HR3"])
            XCTAssertEqual(one.messages.filter { $0.contains("=") }, ["O=1", "E=2", "X=2", "O=3"])
            let two = try render(more, engine: engine)
            XCTAssertEqual(fieldText(two, "header"), ["HR1", "QL2", "HR3", "QL4"])
            XCTAssertEqual(two.messages.filter { $0.contains("=") }, ["O=1", "E=2", "X=2", "O=3", "Y=3", "E=4"])
        }
    }

    private var returningStyle: String {
        #"""
        \documentclass{article}\makeatletter
        \def\later{\write16{place:style/\the\count0}}
        \def\ps@run{\def\@oddhead{H\hfil\thepage}\let\@evenhead\@oddhead
          \def\@oddfoot{}\let\@evenfoot\@oddfoot}
        \def\ps@special{\ps@run\aftergroup\later}
        \makeatother
        """#
    }

    func testEmptyRightColumnAfterAFloatConsumesTheReturnedWrite() throws {
        let start = returningStyle + #"""
        \makeatletter\newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}
        \newenvironment{figure}{\@float{figure}}{\end@float}\makeatother
        \begin{document}\twocolumn\pagestyle{run}\thispagestyle{special}
        \noindent A\newpage\begin{figure}[p]\noindent X\write16{place:float/\the\count0}
        \rule{10pt}{320pt}\par\end{figure}\noindent B
        """#
        for more in [false, true] {
            let tail = more ? #"\clearpage\noindent C\write16{place:body/\the\count0}"# : ""
            let source = start + tail + #"\end{document}"#
            let doc = try compile(source)
            XCTAssertEqual(doc.pages.count, more ? 3 : 2)
            let expected = ["place:float/2", "place:style/2"] + (more ? ["place:body/3"] : [])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("place:") }, expected)

            let files = [
                "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#),
                "probe.cls": initial
            ]
            let job = try EngineJob(project: ProjectInputs(files: files), fontProfile: .computerModern,
                                    outputProduct: .events)
            let events = try job.run("main.tex")
            var replay = try ParagraphLayout.start(profile: .computerModern)
            let pages = try replay.build(events).pages
            XCTAssertEqual(pages.map { $0.runs.map(\.text) }, doc.pages.map { $0.runs.map(\.text) })
            let sheets = replay.takeStandardOutputTransitions().filter { $0.ships }
            XCTAssertEqual(sheets.map { $0.writes.map(\.id) }, more ? [[], [0, 1], [2]] : [[], [0, 1]])
            XCTAssertEqual(sheets.map { $0.writes.map(\.page) }, more ? [[], [2, 2], [3]] : [[], [2, 2]])
        }
    }

    func testStyleWriteSurvivesAnEmptyRightColumnAtOneColumn() throws {
        let doc = try compile(returningStyle + #"""
        \begin{document}\twocolumn\pagestyle{run}\thispagestyle{special}
        \noindent A\onecolumn\write16{place:edge/\the\count0}\noindent B\end{document}
        """#)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("place:") }, ["place:style/2", "place:edge/2"])
    }

    func testStyleWriteWaitsForBodyMaterialPastAFloatPage() throws {
        let before = returningStyle + #"""
        \makeatletter\newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}
        \newenvironment{figure*}{\@dblfloat{figure}}{\end@dblfloat}\makeatother
        \begin{document}\twocolumn\pagestyle{run}\thispagestyle{special}
        \noindent A\begin{figure*}[p]\noindent X\write16{place:float/\the\count0}
        \rule{10pt}{320pt}\par\end{figure*}\newpage\noindent B\newpage
        """#
        let last = try compile(before + #"\end{document}"#)
        XCTAssertEqual(last.pages.count, 2)
        XCTAssertEqual(last.messages.filter { $0.hasPrefix("place:") }, ["place:float/2"])
        let more = try compile(before + #"\noindent C\write16{place:body/\the\count0}\end{document}"#)
        XCTAssertEqual(more.pages.count, 3)
        XCTAssertEqual(more.messages.filter { $0.hasPrefix("place:") },
                       ["place:float/2", "place:style/3", "place:body/3"])
    }

    func testPairedPageStyleCanOverrideTheColumnMarksLocallyOrGlobally() throws {
        func check(_ first: String, _ commands: String, header: String, delayed: String,
                   after: String = "R/M/R/M", line: UInt = #line) throws {
            let source = #"""
            \documentclass{probe}\makeatletter
            \let\F\firstmark\let\T\topmark
            \def\ps@run{\def\@oddhead{\firstmark\hfil\thepage}\let\@evenhead\@oddhead
                         \def\@oddfoot{}\let\@evenfoot\@oddfoot}
            \def\ps@last{\ps@run\#(commands)}\makeatother
            \begin{document}\twocolumn\pagestyle{run}\thispagestyle{last}
            \mark{\#(first)}\mark{M}\noindent A\write16{C:\firstmark/\topmark/\F/\T}\newpage
            \mark{R}\mark{S}\noindent B\newpage
            \immediate\write16{C:\firstmark/\topmark/\F/\T}\noindent C\end{document}
            """#
            let doc = try compile(source)
            XCTAssertEqual(fieldText(doc, "body"), ["AB", "C"], line: line)
            XCTAssertEqual(fieldText(doc, "header").first, header, line: line)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("C:") },
                           ["C:" + delayed, "C:" + after], line: line)
        }
        try check("L", #"\let\firstmark\botmark"#, header: "S1", delayed: "L//R/M")
        try check("L", #"\let\firstmark\F"#, header: "R1", delayed: "L//R/M")
        try check("", #"\def\firstmark{W}\def\topmark{Y}"#, header: "W1", delayed: "R/M/R/M")
        try check("L", #"\gdef\firstmark{X}\gdef\topmark{U}"#, header: "X1",
                  delayed: "X/U/R/M", after: "X/U/R/M")
    }

    func testPairedStyleRunsAfterParagraphResetAndDefersAftergroupPastTheWrites() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \let\F\firstmark
        \def\report#1{\immediate\write16{P:#1/\thepage/\the\tolerance/\firstmark/\F}}
        \def\later{\report{later}\gdef\firstmark{J}}
        \def\ps@run{\def\@oddhead{\firstmark\hfil\thepage}\let\@evenhead\@oddhead
                     \def\@oddfoot{}\let\@evenfoot\@oddfoot}
        \def\ps@last{\ps@run\def\sloppy{\tolerance9999 \emergencystretch 3em\relax}
                      \let\firstmark\botmark\def\@oddhead{\report{head}\firstmark\hfil\thepage}
                      \aftergroup\relax\aftergroup\later}
        \makeatother\begin{document}\twocolumn\tolerance237\pagestyle{run}\thispagestyle{last}
        \mark{L}\mark{M}\noindent A\write16{P:write/\thepage/\the\tolerance/\firstmark/\F}\newpage
        \mark{R}\mark{S}\noindent B\newpage\report{body}\noindent C\end{document}
        """#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX, .pTeX, .upTeX] {
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern, engineProfile: profile).document
            XCTAssertEqual(fieldText(doc, "body"), ["AB", "C"])
            XCTAssertEqual(fieldText(doc, "header"), ["S1", "J2"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("P:") },
                           ["P:head/1/237/S/R", "P:write/1/237/L/R", "P:later/1/237/L/R", "P:body/2/237/J/R"])
        }
    }

    func testPairedStyleParagraphBoxesUseTheResetIndentation() throws {
        for box in [#"\vbox"#, #"\vtop"#] {
            let source = #"""
            \documentclass{probe}\makeatletter
            \def\ps@run{\def\@oddhead{\hfil\thepage}\let\@evenhead\@oddhead
              \def\@oddfoot{}\let\@evenfoot\@oddfoot}
            \def\ps@special{\ps@run
              \def\@oddhead{\#(box){\hsize=100pt H\par}\hfil}\let\@evenhead\@oddhead}
            \makeatother\begin{document}\twocolumn\pagestyle{run}
            \thispagestyle{special}\noindent A\newpage\noindent B\end{document}
            """#
            let doc = try compile(source)
            XCTAssertEqual(fieldText(doc, "body"), ["AB"])
            XCTAssertEqual(fieldText(doc, "header"), ["H"])
            let head = try XCTUnwrap(doc.pages.first?.runs.first { $0.role == "header" })
            XCTAssertEqual(head.xSP, 8_799_519, box)
            XCTAssertEqual(head.ySP, 6_571_295, box)
        }
    }

    func testOnePageStyleWritesReturnBeforeTheNextColumnBody() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \newcount\ctr \ctr=7
        \def\readnow#1{\immediate\write16{order:#1/\the\count0/\the\ctr}}
        \def\defer#1{\write16{order:#1/\the\count0/\the\ctr}}
        \def\later{\defer{first}\readnow{after}\defer{second}}
        \def\ps@run{\def\@oddhead{\readnow{head}H\hfil}\let\@evenhead\@oddhead
          \def\@oddfoot{}\let\@evenfoot\@oddfoot}
        \def\ps@special{\ps@run\aftergroup\later}
        \makeatother\begin{document}\twocolumn\pagestyle{run}\thispagestyle{special}
        \noindent A\defer{left}\newpage\noindent B\defer{right}
        """#
        let first = ["order:head/1/7", "order:left/1/7", "order:right/1/7", "order:after/1/7"]
        // Ending with just the returned whatsits cannot create another sheet.
        let last = try compile(source + #"\end{document}"#)
        XCTAssertEqual(last.pages.count, 1)
        XCTAssertEqual(last.messages.filter { $0.hasPrefix("order:") }, first)
        let more = try compile(source + #"\newpage\defer{edge}\ctr=9\relax\noindent C\defer{body}\end{document}"#)
        XCTAssertEqual(more.pages.count, 2)
        XCTAssertEqual(more.messages.filter { $0.hasPrefix("order:") }, first + [
            "order:head/2/9", "order:first/2/9", "order:second/2/9", "order:edge/2/9", "order:body/2/9"
        ])
    }

    func testPairedOnePageStyleRunsInsideTheShipoutVBox() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter
        \def\observe#1{\immediate\write16{scope:#1/\the\currentgrouptype/\the\currentgrouplevel}}
        \def\later{\observe{after}}
        \def\ps@run{\def\@oddhead{H\hfil}\let\@evenhead\@oddhead\def\@oddfoot{}\let\@evenfoot\@oddfoot}
        \def\ps@special{\ps@run\observe{box}\begingroup\observe{nested}\endgroup\aftergroup\later}
        \makeatother\begin{document}\twocolumn\pagestyle{run}\thispagestyle{special}
        \mark{L}\noindent A\newpage\noindent B\newpage\noindent C\end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("scope:") },
                       ["scope:box/4/3", "scope:nested/14/4", "scope:after/8/1"])
    }

    func testPairedHeadingWithNoFooterUsesTheLiveClassHookAndTitleOverride() throws {
        let source = #"""
        \documentclass{probe}\makeatletter\@twosidetrue
        \def\ps@headings{\let\@oddfoot\@empty\let\@evenfoot\@empty
          \def\@oddhead{\csname journalflag\endcsname\hfil\llap{\thepage}}
          \def\@evenhead{\rlap{\thepage}\hfil\csname journalflag\endcsname}}
        \def\ps@empty{\def\@oddhead{TEMP\hfil}}
        \twocolumn\pagestyle{headings}\begin{document}
        \thispagestyle{empty}\noindent A\newpage
        \def\ps@empty{\def\@oddhead{\typeout{TITLE=\thepage}T\hfil}}
        \noindent B\newpage\noindent C\newpage
        \def\journalflag{\typeout{RUN=\thepage}R}
        \noindent D\newpage\noindent E\par
        \end{document}
        """#
        for engine in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern, engineProfile: engine)
            XCTAssertEqual(fieldText(doc, "body"), ["AB", "CD", "E"])
            XCTAssertEqual(fieldText(doc, "header"), ["T", "2R", "R3"])
            XCTAssertEqual(fieldText(doc, "footer"), ["", "", ""])
            XCTAssertEqual(doc.messages, ["TITLE=1", "RUN=2", "RUN=3"])
        }
        let bad = source.replacingOccurrences(of: #"\typeout{TITLE=\thepage}"#, with: #"\undefinedtitle"#)
        let hooked = source.replacingOccurrences(of: #"\thispagestyle{empty}"#,
                                                 with: #"\everyhbox{\relax}\thispagestyle{empty}\everyhbox{}"#)
        let second = source.replacingOccurrences(of: #"\thispagestyle{empty}\noindent A\newpage"#,
                                                 with: #"\noindent A\newpage\thispagestyle{empty}"#)
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            func render(_ text: String) throws -> PageDocument {
                try Baren.compile(entry: "main.tex", files: ["main.tex": text, "probe.cls": initial],
                                  fontProfile: .computerModern, engineProfile: engine)
            }
            XCTAssertThrowsError(try render(bad)) {
                XCTAssertTrue(String(describing: $0).contains("undefinedtitle"), "\($0)")
            }
            // Selection cannot install the live override with a box
            // callback. The compact path must still check the late title.
            XCTAssertThrowsError(try render(hooked)) {
                XCTAssertTrue(String(describing: $0).contains("Changed one-page empty style"), "\($0)")
            }
            XCTAssertEqual(fieldText(try render(second), "header"), ["T", "2R", "R3"])
        }
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                               fontProfile: .bundled, engineProfile: .dvi))
    }

    func testLatinColumnPairResolvesFieldsLateAndHonorsAnEmptyPage() throws {
        let doc = try latinColumns(#"""
        \noindent A\newpage\def\@oddhead{X\hfil\thepage}B\newpage
        C\newpage\thispagestyle{empty}D\newpage E\par
        """#, beforeSwitch: false, engine: .dvi)
        XCTAssertEqual(fieldText(doc, "header"), ["X1", "", "X3"])
        XCTAssertEqual(fieldText(doc, "footer"), ["B1", "", "B3"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FOOT=") }, ["FOOT=1", "FOOT=3"])
    }

    func testPairedPageAdvancesTheOutputCounterOnceAfterBothColumnsAndWrites() throws {
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try latinColumns(#"""
            \newcount\physical\physical=7
            \let\savedpage\@outputpage
            \def\@outputpage{\savedpage\global\advance\physical\@ne}
            \def\@oddhead{H\the\physical\hfil}\let\@evenhead\@oddhead
            \def\@oddfoot{F\the\physical\hfil}\let\@evenfoot\@oddfoot
            \noindent A\write16{W=\the\physical}\newpage B\write16{W=\the\physical}
            \newpage C\newpage D\clearpage\typeout{END=\the\physical/\thepage}
            """#, beforeSwitch: false, engine: engine)
            XCTAssertEqual(fieldText(doc, "header"), ["H7", "H8"])
            XCTAssertEqual(fieldText(doc, "footer"), ["F7", "F8"])
            XCTAssertEqual(doc.messages, ["W=7", "W=7", "END=9/3"])
        }
    }

    func testPairedPageDoesNotLoseThePendingIncrementWhenAFieldChangesOutput() throws {
        for change in [
            #"\gdef\@outputpage{\savedpage}"#,
            #"\global\let\@outputpage\savedpage"#,
            #"\gdef\savedpage{\message{extra}}"#
        ] {
            let source = #"""
            \newcount\physical\let\savedpage\@outputpage
            \def\@outputpage{\savedpage\global\advance\physical\@ne}
            \def\@oddhead{\#(change)H\hfil}
            \noindent A\newpage B
            """#
            XCTAssertThrowsError(try latinColumns(source, beforeSwitch: true, engine: .pdfTeX), change) {
                XCTAssertTrue(String(describing: $0).contains("two-column output"), "\(change) \($0)")
            }
        }
    }

    func testPairedPageRejectsWorkBeforeTheSavedPageAndChangedCounterActions() throws {
        for change in [
            #"\def\@outputpage{\global\advance\physical\@ne\savedpage}"#,
            #"\def\@outputpage{\savedpage\global\advance\physical\@ne X}"#,
            #"\def\savedpage{\message{extra}}"#,
            #"\let\physical\c@page"#,
            #"\let\physical\relax"#,
            #"\chardef\@ne=2"#
        ] {
            let source = #"""
            \newcount\physical\let\savedpage\@outputpage
            \def\@outputpage{\savedpage\global\advance\physical\@ne}
            \#(change)\noindent A\newpage B
            """#
            XCTAssertThrowsError(try latinColumns(source, beforeSwitch: true, engine: .pdfTeX), change) {
                XCTAssertTrue(String(describing: $0).contains("two-column output"), "\(change) \($0)")
            }
        }
    }

    func testLatinRunningProgramsRejectChangedColumnOutputBeforePainting() throws {
        for helper in ["@opcol", "@outputdblcol", "@outputpage", "@firstcolumntrue"] {
            let source = #"\def\"# + helper + #"{\message{extra}}\noindent A\newpage B"#
            XCTAssertThrowsError(try latinColumns(source, beforeSwitch: false, engine: .pdfTeX)) {
                XCTAssertTrue(String(describing: $0).contains("two-column output"), String(describing: $0))
            }
        }
    }

    func testLatinOnePageProgramCanBeSelectedOnEitherSideOfTheColumnSwitch() throws {
        let preamble = #"""
        \documentclass{probe}\makeatletter
        \def\ps@regular{\def\@oddhead{R\hfil}\def\@oddfoot{F\hfil}}
        \def\ps@cover{\def\@oddhead{Old\hfil}\def\@oddfoot{Old\hfil}}
        \pagestyle{regular}\begin{document}
        """#
        let body = #"""
        \noindent A\newpage
        \def\ps@cover{\def\@oddhead{New\hfil\thepage}\def\@oddfoot{Last\hfil}}
        \noindent B\newpage C\newpage D\end{document}
        """#
        for setup in [#"\thispagestyle{cover}\twocolumn"#, #"\twocolumn\thispagestyle{cover}"#] {
            let doc = try Baren.compile(entry: "main.tex", files: [
                "probe.cls": initial, "main.tex": preamble + setup + body
            ], fontProfile: .computerModern, engineProfile: .pdfTeX)
            XCTAssertEqual(fieldText(doc, "header"), ["New1", "R"])
            XCTAssertEqual(fieldText(doc, "footer"), ["Last", "F"])
        }
    }

    private func observedColumns(_ body: String, change: String = "") throws -> PageDocument {
        let setup = #"""
        \documentclass{probe}\makeatletter\twocolumn
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \newif\iff@nch@footnote
        \let\latex@makecol\@makecol
        \def\@makecol{%
          \ifvoid\footins\f@nch@footnotefalse\else\f@nch@footnotetrue\fi
          \let\f@nch@topfloat\@toplist
          \let\f@nch@botfloat\@botlist
          \latex@makecol}
        \def\status{\ifx\f@nch@topfloat\@empty t\else T\fi
          \ifx\f@nch@botfloat\@empty b\else B\fi
          \iff@nch@footnote F\else f\fi}
        \def\ps@observe{\def\@oddhead{\status\hfil}\def\@oddfoot{\hfil\status}}
        \pagestyle{observe}
        \def\note{\insert\footins{\hbox{Note}}}
        \def\footnoterule{}
        \begin{document}
        """#
        return try Baren.compile(entry: "main.tex", files: [
            "probe.cls": initial, "main.tex": setup + change + body + #"\end{document}"#
        ], fontProfile: .computerModern, engineProfile: .pdfTeX)
    }

    func testColumnObserversSeeOnlyTheSelectedColumnAndExpireWithIt() throws {
        let doc = try observedColumns(#"""
        \begin{figure}[t]X\end{figure}A\note\newpage B\newpage
        C\newpage\begin{figure}[t]Y\end{figure}D\note\newpage
        \typeout{outer=\iff@nch@footnote F\else f\fi,\ifdefined\f@nch@topfloat T\else t\fi}
        E\newpage\begin{figure}[b]Z\end{figure}F\newpage
        G\newpage H\par
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["tbf", "TbF", "tBf", "tbf"])
        XCTAssertEqual(fieldText(doc, "footer"), ["tbf", "TbF", "tBf", "tbf"])
        XCTAssertTrue(doc.messages.contains("outer=f,t"))
    }

    private var copyrightCombiner: String {
        #"""
        \def\@combinefloats{%
          \ifx\@toplist\@empty\else\@cflt\fi
          \ifx\@botlist\@empty\else\@cflb\fi
          \ifvoid\copyins\else\@cflci\fi}
        \def\@cflci{\typeout{unexpected copyright material}}
        """#
    }

    func testEmptyCopyrightInsertionLeavesThePairedColumnObserverIntact() throws {
        let body = #"\noindent A\newpage\begin{figure}[t]X\end{figure}B\note\newpage C\newpage D"#
        let stock = try observedColumns(body)
        for allocation in [#"\newinsert\copyins"#, #"\count10=240\relax\newinsert\copyins"#] {
            let doc = try observedColumns(body, change: allocation + copyrightCombiner)
            XCTAssertEqual(fieldText(doc, "header"), ["TbF", "tbf"])
            XCTAssertEqual(fieldText(doc, "footer"), fieldText(stock, "footer"))
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text), stock.pages.flatMap(\.runs).map(\.text))
            XCTAssertFalse(doc.messages.contains("unexpected copyright material"))
        }
    }

    func testCopyrightCombinerNeverLosesMaterialOrAnExtraAction() throws {
        for replacement in [
            #"\setbox\copyins=\vbox{X}"#, #"\let\copyins\footins"#,
            #"\let\copyins\bx@A"#, #"\let\copyins\@kludgeins"#, #"\let\@cflci\iftrue"#,
            #"\chardef\copyins=197\relax"#, #"\outer\def\@cflci{}"#,
            #"\g@addto@macro\@combinefloats{\typeout{lost}}"#
        ] {
            let change = #"\newinsert\copyins"# + copyrightCombiner + replacement
            XCTAssertThrowsError(try observedColumns(#"\noindent A\newpage B"#, change: change), replacement) { error in
                XCTAssertTrue(String(describing: error).contains("@combinefloats"), "\(replacement) — \(error)")
            }
        }
    }

    func testEmptyRightColumnAndFloatPageUseDifferentBuilders() throws {
        let empty = try observedColumns(#"\begin{figure}[t]X\end{figure}A\note\clearpage"#)
        XCTAssertEqual(fieldText(empty, "header"), ["tbf"])
        // A float-only column uses @makefcolumn, not the observer. Its two
        // unassigned captures both compare unequal to the empty macro.
        let only = try observedColumns(#"A\newpage\begin{figure}[p]X\end{figure}\clearpage"#)
        XCTAssertEqual(fieldText(only, "header"), ["TBf"])
    }

    func testColumnObserversRefuseOtherProgramsAndUnrepresentedRegisters() throws {
        for change in [#"\def\latex@makecol{}"#, #"\def\f@nch@footnotetrue{}"#,
                       #"\def\@combinefloats{}"#, #"\def\@toplist{changed}"#,
                       #"\g@addto@macro\@makecol{\typeout{after}}"#] {
            XCTAssertThrowsError(try observedColumns(#"\noindent A\newpage B"#, change: change), change)
        }
        XCTAssertThrowsError(try observedColumns(#"""
        \noindent A\newpage\begin{figure}[t]X\end{figure}B
        """#, change: #"\def\status{\f@nch@topfloat}"#)) {
            XCTAssertTrue(String(describing: $0).contains("pending float list"), String(describing: $0))
        }
    }

    func testFullWidthIntroductionCanSelectItsPhysicalPageStyle() throws {
        for fields in [
            #"\thispagestyle{plain}"#,
            #"\thispagestyle{empty}\thispagestyle{plain}"#,
            #"\setbox0=\vbox{\thispagestyle{plain}\noindent X\par}"#
        ] {
            let doc = try compile(#"""
            \documentclass{article}\makeatletter
            \def\ps@outer{\def\@oddhead{H\hfil}\def\@oddfoot{F\hfil}}
            \pagestyle{outer}\begin{document}
            \twocolumn[\noindent Title\par\#(fields)]
            \noindent A\newpage B\newpage C\newpage D\par\end{document}
            """#)
            XCTAssertEqual(fieldText(doc, "header"), ["", "H"])
            XCTAssertEqual(fieldText(doc, "footer"), ["1", "F"])
        }
    }

    func testInnerPageStyleSurvivesADiscardedParagraphAndAHeldFloat() throws {
        for material in [
            #"\setbox0=\vbox{\noindent X\thispagestyle{empty}\par}"#,
            #"\setbox0=\vbox{\thispagestyle{empty}\noindent X\par}"#,
            #"\thispagestyle{empty}\setbox0=\vbox{\noindent X\par}"#,
            #"\begin{figure}[p]\noindent X\thispagestyle{empty}\par\end{figure}"#,
            #"\begin{figure}[p]\thispagestyle{empty}\noindent X\end{figure}"#
        ] {
            let doc = try compile(#"""
            \documentclass{article}\makeatletter
            \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}
            \newenvironment{figure}{\@float{figure}}{\end@float}
            \begin{document}\#(material)
            \noindent A\newpage B\end{document}
            """#)
            let footers = fieldText(doc, "footer")
            XCTAssertEqual(footers.first, "")
            XCTAssertEqual(footers.dropFirst().first, "2")
        }
    }

    private func japaneseColumns(_ body: String, preamble: String = "",
                                 engine: BarenEngineProfile = .pTeX) throws -> PageDocument {
        let cls = initial + "\n" + #"""
        \@twosidetrue\twocolumn
        \def\ps@headings{%
          \def\@oddhead{奇\hfil\thepage}\def\@evenhead{\thepage\hfil 偶}%
          \def\@oddfoot{下\hfil\thepage}\def\@evenfoot{\thepage\hfil 末}}
        \def\ps@front{\def\@oddhead{旧\hfil}\def\@oddfoot{旧\hfil}}
        \pagestyle{headings}
        """#
        let source = #"\documentclass{probe}\makeatletter"# + preamble + #"\begin{document}"#
            + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["probe.cls": cls, "main.tex": source],
                                 fontProfile: .computerModern, engineProfile: engine)
    }

    func testJapaneseShipoutsLeaveFootnoteCountersAlone() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let doc = try japaneseColumns(#"""
            \c@footnote=7 \c@mpfootnote=8
            \def\check{\typeout{COUNT:\the\ReadonlyShipoutCounter/\thetotalpages/\the\c@footnote/\the\c@mpfootnote}}
            \noindent 甲\par\newpage\check\noindent 乙\par\clearpage\check
            """#, engine: profile)
            XCTAssertEqual(doc.pages.count, 1)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("COUNT:") }, ["COUNT:0/0/7/8", "COUNT:1/1/7/8"])
        }
    }

    func testJapaneseFieldsWaitForTheSecondColumnAndExpireAfterOnePhysicalPage() throws {
        let source = #"""
        \thispagestyle{front}
        \noindent 甲A\par\newpage
        \def\ps@front{%
          \def\@oddhead{\typeout{HEAD=\thepage,\if@firstcolumn1\else2\fi,\the\col@number}表\hfil\thepage}%
          \def\@oddfoot{底\hfil\thepage}}
        \noindent 乙B\par\newpage
        \noindent 丙C\par\newpage
        \noindent 丁D\par\newpage
        \noindent 戊E\par\newpage
        \noindent 己F\par
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            let doc = try japaneseColumns(source, engine: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("HEAD=") }, ["HEAD=1,1,2"])
            XCTAssertEqual(fieldText(doc, "header"), ["表1", "2偶", "奇3"])
            XCTAssertEqual(fieldText(doc, "body"), ["甲A乙B", "丙C丁D", "戊E己F"])
            XCTAssertEqual(fieldText(doc, "footer"), ["底1", "2末", "下3"])
        }
    }

    private let equationReset = #"""
    \newif\ifingather@\newif\ifinalign@
    \def\default@tag{\let\tag\dft@tag}
    \def\dft@tag{T}
    \expandafter\def\expandafter\@arrayparboxrestore\expandafter{\@arrayparboxrestore
      \ingather@false\inalign@false\default@tag
      \let\spread@equation\@spread@equation\let\reset@equation\@empty
      \def\print@eqnum{\tagform@\theequation}%
      \def\incr@eqnum{\refstepcounter{equation}\let\incr@eqnum\@empty}}
    """#

    private var fieldParagraphReset: String {
        equationReset + #"\def\sloppy{\tolerance9999\hbadness9999\hfuzz.5\p@ \vfuzz.5\p@}"#
    }

    func testOrdinaryRunningFieldsObserveLocalEquationResetAndRestoreTheBody() throws {
        let source = splitFields + #"\makeatletter"# + equationReset + #"""
        \def\observe{\tag\ifingather@ G\else g\fi\ifinalign@ A\else a\fi/\the\tolerance/\the\hbadness}
        \def\ps@opening{\ps@empty\def\@oddhead{\observe\hfil}\def\@oddfoot{\hfil\observe}}
        \begin{document}\def\tag{X}\ingather@true\inalign@true\tolerance237 \hbadness713
        \thispagestyle{opening}\noindent A\clearpage
        \typeout{BODY=\observe}\noindent B\end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(fieldText(doc, "header"), ["Tga/237/713", "H2"])
        XCTAssertEqual(fieldText(doc, "footer"), ["Tga/237/713", "F2"])
        XCTAssertTrue(doc.messages.contains("BODY=XGA/237/713"))
        for change in [#"\def\default@tag{}"#, #"\def\ingather@false{\global\let\ifingather@\iffalse}"#,
                       #"\g@addto@macro\@arrayparboxrestore{X}"#] {
            XCTAssertThrowsError(try compile(source.replacingOccurrences(of: #"\thispagestyle"#,
                with: change + #"\thispagestyle"#)), change)
        }
    }

    func testRunningFieldsObserveLiteralSloppyAssignmentsInTheirOwnGroup() throws {
        let source = splitFields + #"\makeatletter"# + equationReset + #"""
        \def\sloppy{\tolerance9999\hbadness4000\hfuzz1\p@ \vfuzz1\p@}
        \def\observe{\the\tolerance/\the\hbadness/\number\hfuzz/\number\vfuzz}
        \def\ps@opening{\ps@empty\def\@oddhead{\observe\hfil}\def\@oddfoot{\hfil\observe}}
        \begin{document}
        \tolerance237 \hbadness713 \hfuzz.25pt \vfuzz.75pt
        \thispagestyle{opening}\noindent A\clearpage
        \typeout{BODY=\observe}\noindent B\end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(fieldText(doc, "header"), ["9999/4000/65536/65536", "H2"])
        XCTAssertEqual(fieldText(doc, "footer"), ["9999/4000/65536/65536", "F2"])
        XCTAssertTrue(doc.messages.contains("BODY=237/713/16384/49152"))
        let rebound = source.replacingOccurrences(of: #"\def\@oddhead{\observe"#,
            with: #"\def\@oddhead{\gdef\sloppy{\tolerance9999\hbadness4000\hfuzz2\p@ \vfuzz1\p@}\observe"#)
        XCTAssertThrowsError(try compile(rebound)) {
            XCTAssertTrue(String(describing: $0).contains("running-page reset helper changed"), "\($0)")
        }
        for bad in [#"\vfuzz1\p@ X"#, #"\vfuzz1\p@ \global\hbadness77"#, #"\vfuzz\hfuzz"#] {
            XCTAssertThrowsError(try compile(source.replacingOccurrences(of: #"\vfuzz1\p@"#, with: bad)), bad)
        }
    }

    func testSloppyResetIdentityIncludesEachLiteralValue() throws {
        let original = #"\tolerance899\hbadness7600\hfuzz1.125\p@ \vfuzz.375\p@"#
        func reset(_ text: String) throws -> RunningSloppyReset? {
            RunningSloppyReset.literalFuzz(try EngineJob.standardOutputFontSymbols(text))
        }
        let expected = try XCTUnwrap(reset(original))
        XCTAssertEqual(expected, .fuzz(tolerance: 899, badness: 7600, horizontalSP: 73728, verticalSP: 24576))
        for number in ["899", "7600", "1.125", ".375"] {
            let changed = try XCTUnwrap(reset(original.replacingOccurrences(of: number, with: "2")))
            XCTAssertNotEqual(changed, expected, number)
        }
        XCTAssertNotNil(try reset(original.replacingOccurrences(of: "899", with: "10000")))
        for bad in ["899.5", "10001", "99999999999999999999", #"\count0"#] {
            XCTAssertNil(try reset(original.replacingOccurrences(of: "899", with: bad)), bad)
        }
    }

    func testJapanesePhysicalFieldsObserveLocalEquationAndToleranceReset() throws {
        let body = #"""
        \def\tag{X}\tolerance237 \hbadness713
        \def\observe{\tag\the\tolerance/\the\hbadness/\the\hfuzz}
        \def\ps@front{\def\@oddhead{\observe\hfil}\def\@oddfoot{\hfil\observe}}
        \def\@evenhead{\observe\hfil}\def\@evenfoot{\hfil\observe}
        \thispagestyle{front}
        \noindent A\newpage\noindent B\newpage
        \noindent C\newpage\noindent D\clearpage
        \typeout{BODY=\tag\the\tolerance/\the\hbadness}
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            let doc = try japaneseColumns(body, preamble: fieldParagraphReset, engine: engine)
            let expected = Array(repeating: "T9999/9999/0.5pt", count: 2)
            XCTAssertEqual(fieldText(doc, "header"), expected)
            XCTAssertEqual(fieldText(doc, "footer"), expected)
            XCTAssertTrue(doc.messages.contains("BODY=X237/713"))
            let other = equationReset + #"\def\sloppy{\tolerance899\hbadness4000\hfuzz1\p@ \vfuzz.25\p@}"#
            let changed = try japaneseColumns(body, preamble: other, engine: engine)
            XCTAssertEqual(fieldText(changed, "header"), Array(repeating: "T899/4000/1.0pt", count: 2))
            XCTAssertEqual(fieldText(changed, "footer"), Array(repeating: "T899/4000/1.0pt", count: 2))
            XCTAssertTrue(changed.messages.contains("BODY=X237/713"))
        }
    }

    func testJapaneseResetRejectsChangedHelpersAndEqualGlobalWrites() throws {
        let body = #"""
        \hbadness713
        \def\@oddhead{\global\hbadness713 H\hfil}\def\@oddfoot{\the\hbadness\hfil}
        \noindent A\newpage B
        """#
        XCTAssertThrowsError(try japaneseColumns(body, preamble: fieldParagraphReset)) {
            XCTAssertTrue(String(describing: $0).contains("running-page reset"), String(describing: $0))
        }
        for change in [#"\let\hbadness\vbadness"#, #"\def\default@tag{\message{unsafe}}"#,
                       #"\def\sloppy{\tolerance9999\hbadness9999\hfuzz.5\p@ \vfuzz.5\p@ X}"#] {
            XCTAssertThrowsError(try japaneseColumns("A", preamble: fieldParagraphReset + change), change)
        }
    }

    func testRunningFamilySpacingReachesTheFooterAndFollowingBody() throws {
        let family = #"""
        \DeclareFontFamily{OT1}{cmss}{\fontdimen2\font=5pt }
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{}
        \def\sample{\fontsize{12}{18}\usefont{OT1}{cmss}{m}{n}%
          \typeout{GAP=\number\fontdimen2\font}}
        """#
        let body = #"""
        \def\ps@front{\def\@oddhead{\sample H I\hfil}\def\@oddfoot{\sample F G\hfil}}
        \thispagestyle{front}
        \noindent A\newpage\noindent B\clearpage
        \noindent{\sample C D}\newpage\noindent{\sample E J}
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            let doc = try japaneseColumns(body, preamble: family, engine: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("GAP=") }, Array(repeating: "GAP=327680", count: 4))
            for (page, first, second) in [(0, "H", "I"), (0, "F", "G"), (1, "C", "D"), (1, "E", "J")] {
                let runs = doc.pages[page].runs
                let left = try XCTUnwrap(runs.first { $0.text == first })
                let right = try XCTUnwrap(runs.first { $0.text == second })
                XCTAssertEqual(right.xSP - left.xSP - left.advanceSP, 5 * 65536)
            }
        }
        for invalid in [#"\fontdimen2\font=1pt"#, #"\fontdimen6\font=1pt"#, #"\hyphenchar\font=0"#] {
            let changed = body.replacingOccurrences(of: #"\sample H"#, with: #"\sample "# + invalid + " H")
            XCTAssertThrowsError(try japaneseColumns(changed, preamble: family), invalid)
        }
    }

    // A package may install its math strut globally while the header
    // selects a script size. The original box and its packed descendants
    // must remain available when the main list or the replay copies it.
    func testRunningMathStrutSurvivesCopyAndUnboxing() throws {
        let setup = #"""
        \newbox\strutbox@
        \def\reset@strutbox@{\global\setbox\strutbox@\hbox{%
          \lower.5\normallineskiplimit\vbox{\kern-\normallineskiplimit\copy\strutbox}}}
        \normallineskiplimit=1.25pt
        """#
        let body = #"""
        \def\observe#1{\typeout{STRUT-#1=\number\wd\strutbox@/\number\ht\strutbox@/\number\dp\strutbox@}}
        \def\@oddhead{\fontsize{12}{19}\selectfont\reset@strutbox@\observe{H}H\hfil}
        \def\@oddfoot{\observe{F}\copy\strutbox@ F\hfil}
        \noindent A\newpage B\clearpage
        \observe{B}
        \setbox0=\hbox{\unhcopy\strutbox@\setbox2=\lastbox
            \ifvbox2\setbox4=\vbox{\unvcopy2}\typeout{CHILD-DEPTH=\number\dp4}\fi}
        \noindent\copy\strutbox@ C\unhcopy\strutbox@ D
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            let doc = try japaneseColumns(body, preamble: setup, engine: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("STRUT-") },
                           ["H", "F", "B"].map { "STRUT-" + $0 + "=0/748745/414519" })
            XCTAssertTrue(doc.messages.contains("CHILD-DEPTH=373559"), "\(doc.messages)")
            XCTAssertEqual(fieldText(doc, "body"), ["AB", "CD"])
        }
        for changed in [setup.replacingOccurrences(of: #"\copy\strutbox"#, with: #"\copy\strutbox\hbox{X}"#),
                        setup.replacingOccurrences(of: #"\newbox\strutbox@"#, with: #"\chardef\strutbox@=11"#),
                        setup + #"\def\reset@strutbox@{\global\setbox\strutbox@\hbox{X}}"#] {
            XCTAssertThrowsError(try japaneseColumns(body, preamble: changed)) {
                XCTAssertTrue(String(describing: $0).contains("global box assignment"), String(describing: $0))
            }
        }
    }

    func testJapaneseStockSloppyStaysProtectedDuringTheArrayReset() throws {
        let setup = #"""
        \def\ps@empty{\def\@oddhead{\the\tolerance\hfil}\def\@oddfoot{\the\hfuzz\hfil}}
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            let body = #"\tolerance=237 \hfuzz=3pt \thispagestyle{empty}\noindent A\newpage B"#
            let doc = try japaneseColumns(body, preamble: setup, engine: engine)
            XCTAssertEqual(fieldText(doc, "header"), ["237"])
            XCTAssertEqual(fieldText(doc, "footer"), ["3.0pt"])
        }
    }

    func testJapaneseClassCanPutMaterialOnAnEmptyNamedPage() throws {
        let setup = #"""
        \def\ps@empty{\def\@oddhead{旧\hfil}\let\@evenhead\@oddhead
            \def\@oddfoot{注\hfil}\let\@evenfoot\@oddfoot\let\@mkboth\@gobbletwo}
        \let\ps@outer\ps@empty
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            for name in ["empty", "outer"] {
                let body = #"""
                \thispagestyle{\#(name)}
                \noindent A\newpage
                \def\ps@\#(name){\def\@oddhead{\typeout{LIVE=\thepage}表\hfil\thepage}%
                    \def\@oddfoot{記\hfil\thepage}\let\@mkboth\@gobbletwo}
                \noindent B\newpage\noindent C\newpage D
                """#
                let doc = try japaneseColumns(body, preamble: setup + fieldParagraphReset, engine: engine)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("LIVE=") }, ["LIVE=1"])
                XCTAssertEqual(fieldText(doc, "header"), ["表1", "2偶"])
                XCTAssertEqual(fieldText(doc, "footer"), ["記1", "2末"])
            }
        }
        let broken = #"\thispagestyle{empty}\def\ps@empty{\noSuchCommand}A\newpage B"#
        XCTAssertThrowsError(try japaneseColumns(broken, preamble: setup))
    }

    func testJapaneseOutputStateAndWritesAreSharedOnlyAcrossThePhysicalPage() throws {
        let doc = try japaneseColumns(#"""
        \newcount\seen
        \def\@oddhead{\global\advance\seen by 1
          \def\scope{local}\write16{WRITE-H=\thepage}\the\seen\hfil}
        \def\@oddfoot{\write16{WRITE-F=\thepage}\hfil\ifdefined\scope X\else Y\fi\the\seen}
        \noindent 左\write16{WRITE-L=\thepage}\newpage
        \typeout{SEEN=\the\seen}
        \noindent 右\write16{WRITE-R=\thepage}\newpage
        \typeout{SEEN=\the\seen}
        \noindent 次
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["1", "2偶"])
        XCTAssertEqual(fieldText(doc, "footer"), ["Y1", "2末"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WRITE-") || $0.hasPrefix("SEEN=") },
                       ["SEEN=0", "WRITE-H=1", "WRITE-L=1", "WRITE-R=1", "WRITE-F=1", "SEEN=1"])
    }

    private let driver = #"""
    \protected\def\normalcolor{\let\current@color\default@color\set@color}
    \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
    \def\reset@color{\special{color pop}}
    \def\default@color{ Black}
    """#

    func testLatinDVIProtectsTheBodyColorFromHeaderAndFooterChanges() throws {
        func render(_ change: String = "", _ reader: ReaderPageLayout? = nil,
                    engine: BarenEngineProfile = .dvi) throws -> PageDocument {
            let source = #"""
            \documentclass{probe}\makeatletter\@twosidetrue
            \#(driver)
            \def\default@color{gray 0}\let\current@color\default@color
            \def\XC@default@color{D}\def\XC@current@color{C}
            \let\XC@bcolor\relax\let\XC@mcolor\relax\let\XC@ecolor\relax
            \def\XC@display{\XC@bcolor\XC@mcolor\set@color\XC@ecolor\ignorespaces}
            \protected\def\normalcolor{\let\current@color\default@color
              \let\XC@current@color\XC@default@color\XC@display}
            \def\ps@fields{%
              \def\@oddhead{{\def\current@color{rgb 1 0 0}\set@color H}\hfil\XC@current@color\thepage}%
              \def\@oddfoot{{\def\current@color{rgb 0 1 0}\set@color F}\hfil\XC@current@color\thepage}%
              \def\@evenhead{{\def\current@color{rgb 1 0 0}\set@color A}\hfil\XC@current@color\thepage}%
              \def\@evenfoot{{\def\current@color{rgb 0 1 0}\set@color B}\hfil\XC@current@color\thepage}}
            \pagestyle{fields}\begin{document}
            \#(change)
            \noindent\special{color push rgb 0 0 1}P\newpage
            \noindent Q\special{color pop}\par
            \typeout{AFTER:\XC@current@color}
            \end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern, engineProfile: engine, readerLayout: reader).document
        }
        for percent in [nil, 80, 113, 200] as [Int?] {
            let reader = percent.map { ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                marginsMM: .init(top: 12.125, right: 13.375, bottom: 19.5, left: 14.875), textScalePercent: $0) }
            let doc = try render("", reader)
            let standard = try render("", reader, engine: .standard)
            XCTAssertEqual(standard.pages.map { $0.runs.map(\.text) }, doc.pages.map { $0.runs.map(\.text) })
            XCTAssertEqual(standard.pages.map { $0.runs.map(\.fillRGB) }, doc.pages.map { $0.runs.map(\.fillRGB) })
            XCTAssertEqual(standard.pages.map { $0.runs.map(\.xSP) }, doc.pages.map { $0.runs.map(\.xSP) })
            XCTAssertEqual(standard.pages.map { $0.runs.map(\.ySP) }, doc.pages.map { $0.runs.map(\.ySP) })
            XCTAssertEqual(fieldText(doc, "header"), ["HD1", "AD2"])
            XCTAssertEqual(fieldText(doc, "footer"), ["FD1", "BD2"])
            for page in doc.pages {
                XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0, 0, 255, 0x00ff00, 0, 0])
            }
            XCTAssertTrue(doc.messages.contains("AFTER:C"))
            // The classic writer emits resolved ink changes, flattening
            // the input driver's push/pop pairs into direct RGB specials.
            let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
            let ink = bytes.components(separatedBy: "color rgb ").dropFirst().map { String($0.prefix(11)) }
            let one = ["1.0 0.0 0.0", "0.0 0.0 0.0", "0.0 0.0 1.0", "0.0 1.0 0.0", "0.0 0.0 0.0"]
            XCTAssertEqual(ink, one + one)
        }
        for change in [#"\def\set@color{\special{color push gray 0}}"#, #"\def\reset@color{}"#,
                       #"\def\default@color{unknown}"#, #"\def\XC@display{\set@color}"#] {
            for profile in [BarenEngineProfile.dvi, .standard] {
                XCTAssertThrowsError(try render(change, engine: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("changed paragraph or color helper"), "\($0)")
                }
            }
        }
    }

    func testPDFColorStackRestoresTheBodyInkAfterLocalFieldColors() throws {
        func render(_ changes: String = "", reader: ReaderPageLayout? = nil) throws -> PageDocument {
            let source = #"""
            \documentclass{probe}\makeatletter
            \chardef\main@pdfcolorstack=0\def\@pdfcolorstack{\main@pdfcolorstack}
            \def\set@color{\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color}
            \def\reset@color{\pdfcolorstack\@pdfcolorstack pop\relax}
            \def\default@color{0 g 0 G}\let\current@color\default@color
            \def\XC@default@color{D}\def\XC@current@color{C}
            \let\XC@bcolor\relax\let\XC@mcolor\relax\let\XC@ecolor\relax
            \def\XC@display{\XC@bcolor\XC@mcolor\set@color\XC@ecolor\ignorespaces}
            \protected\def\normalcolor{\let\current@color\default@color
              \let\XC@current@color\XC@default@color\XC@display}
            \def\ps@fields{%
              \def\@oddhead{{\def\current@color{1 0 0 rg 1 0 0 RG}\set@color H}\hfil\XC@current@color\thepage}%
              \def\@oddfoot{{\def\current@color{0 1 0 rg 0 1 0 RG}\set@color F}\hfil\XC@current@color\thepage}}
            \pagestyle{fields}\begin{document}
            \#(changes)
            \noindent\pdfcolorstack0 push{0 0 1 rg 0 0 1 RG}P\newpage
            \noindent Q\pdfcolorstack0 pop\relax\par
            \typeout{AFTER:\XC@current@color}
            \end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern, engineProfile: .pdfTeX, readerLayout: reader).document
        }

        let readers = [80, 113, 200].map { percent in
            ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                             marginsMM: .init(top: 12.125, right: 13.375, bottom: 19.5, left: 14.875),
                             textScalePercent: percent)
        }
        for reader in [nil] + readers {
            let doc = try render(reader: reader)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["HD1PFD1", "HD2QFD2"])
            for page in doc.pages {
                XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0, 0, 255, 0x00ff00, 0, 0])
            }
            XCTAssertTrue(doc.messages.contains("AFTER:C"))
        }
        for change in [
            #"\chardef\main@pdfcolorstack=1"#, #"\def\@pdfcolorstack{0\relax}"#,
            #"\def\reset@color{}"#, #"\def\default@color{0 g 1 G}"#,
            #"\def\set@color{\pdfcolorstack0 push{0 g 0 G}}"#
        ] {
            XCTAssertThrowsError(try render(change), change) {
                XCTAssertTrue(String(describing: $0).contains("changed paragraph or color helper"), "\($0)")
            }
        }
        XCTAssertThrowsError(try render(#"\def\XC@mcolor{\pdfcolorstack0 pop\relax}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unmatched color pop in a running field"), "\($0)")
        }
    }

    func testPairedRunningFieldsBalanceTheDriverResetAroundEachBox() throws {
        let doc = try japaneseColumns(#"""
        \def\ps@front{%
          \def\@oddhead{{\def\current@color{rgb 1 0 0}\set@color 表}\hfil\thepage}%
          \def\@oddfoot{{\def\current@color{rgb 0 1 0}\set@color 底}\hfil\thepage}}
        \thispagestyle{front}
        \noindent\special{color push rgb 0 0 1}甲\newpage
        \noindent 乙\newpage
        \noindent 丙\newpage
        \noindent 丁\special{color pop}
        """#, preamble: driver)
        func colors(_ role: String) -> [Int?] {
            doc.pages.flatMap(\.runs).filter { $0.role == role }.map(\.fillRGB)
        }
        XCTAssertEqual(fieldText(doc, "header"), ["表1", "2偶"])
        XCTAssertEqual(fieldText(doc, "footer"), ["底1", "2末"])
        XCTAssertEqual(colors("header"), [0xff0000, 0, 0, 0])
        XCTAssertEqual(colors("body"), [255, 255, 255, 255])
        XCTAssertEqual(colors("footer"), [0x00ff00, 0, 0, 0])
    }

    func testExtendedDriverRestoresBothColorNamesInsideEachField() throws {
        let extended = driver + #"""
        \def\XC@default@color{D}\def\XC@current@color{C}
        \let\XC@bcolor\relax\let\XC@mcolor\relax\let\XC@ecolor\relax
        \def\XC@display{\XC@bcolor\XC@mcolor\set@color\XC@ecolor\ignorespaces}
        \protected\def\normalcolor{\let\current@color\default@color
          \let\XC@current@color\XC@default@color\XC@display}
        """#
        let body = #"""
        \def\ps@front{\def\@oddhead{H\hfil\XC@current@color}\def\@oddfoot{F\hfil\XC@current@color}}
        \thispagestyle{front}
        \noindent\special{color push rgb 0 0 1}X\newpage
        \noindent Y\special{color pop}\clearpage
        \typeout{AFTER:\XC@current@color}
        """#
        let doc = try japaneseColumns(body, preamble: extended)
        XCTAssertEqual(fieldText(doc, "header"), ["HD"])
        XCTAssertEqual(fieldText(doc, "footer"), ["FD"])
        XCTAssertTrue(doc.messages.contains("AFTER:C"))
        XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.fillRGB), [255, 255])
        let select = #"\def\XC@mcolor{\def\current@color{rgb 1 0 0}}"#
        let masked = try japaneseColumns(body, preamble: extended + select)
        let ruled = try japaneseColumns(body, preamble: extended + select + #"\columnseprule=1pt "#)
        XCTAssertEqual(ruled.pages.flatMap(\.rules).map(\.fillRGB), [0xff0000])
        XCTAssertEqual(ruled.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.fillRGB), [255, 255])
        for role in ["header", "footer"] {
            XCTAssertEqual(masked.pages.flatMap(\.runs).filter { $0.role == role }.map(\.fillRGB), [0xff0000, 0xff0000])
        }
        for command in [#"\gdef\XC@current@color{X}"#, #"\global\let\XC@mcolor\relax"#] {
            let unsafe = body.replacingOccurrences(of: #"H\hfil"#, with: command + #"H\hfil"#)
            XCTAssertThrowsError(try japaneseColumns(unsafe, preamble: extended), command) {
                XCTAssertTrue(String(describing: $0).contains("running-page reset"), String(describing: $0))
            }
        }
        for broken in [#"\def\XC@display{}"#, #"\def\XC@ecolor{\aftergroup\relax}"#,
                       #"\def\XC@mcolor{\special{color push Red}}"#] {
            XCTAssertThrowsError(try japaneseColumns(body, preamble: extended + broken))
        }
    }

    func testColoredFieldPacksJapaneseSpacingBeforeRestoringBodyGlue() throws {
        // Each field selects its own spacing while the body uses zero.
        // An enclosing color group ends after the inner fixed-width box.
        let source = #"""
        \xkanjiskip=0pt
        \def\@oddhead{\xkanjiskip=2pt 和A\hfil}
        \def\@oddfoot{\xkanjiskip=3pt 和A\hfil}
        \noindent 和A\newpage X
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            for color in ["", driver] {
                let doc = try japaneseColumns(source, preamble: color, engine: engine)
                for (role, space) in [("header", 2), ("footer", 3), ("body", 0)] {
                    let runs = doc.pages.flatMap(\.runs).filter { $0.role == role }
                    let left = try XCTUnwrap(runs.first { $0.text == "和" })
                    let right = try XCTUnwrap(runs.first { $0.text == "A" })
                    XCTAssertEqual(right.xSP - left.xSP - left.advanceSP, Int64(space * 65536), role)
                }
            }
        }
    }

    func testFieldBoxTypeAndLocalColorAcrossParagraphResets() throws {
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            for color in ["", driver] {
                let red = color.isEmpty ? "" : #"\def\current@color{rgb 1 0 0}\set@color "#
                let body = #"""
                \def\@oddhead{\#(red)見出し\number\currentgrouptype\hfil}
                \def\@oddfoot{\hfil 注\number\currentgrouptype}
                \noindent A\newpage B
                """#
                let doc = try japaneseColumns(body, preamble: fieldParagraphReset + color, engine: engine)
                XCTAssertEqual(fieldText(doc, "header"), ["見出し2"])
                XCTAssertEqual(fieldText(doc, "footer"), ["注2"])
                if !color.isEmpty {
                    for run in doc.pages.flatMap(\.runs) {
                        XCTAssertEqual(run.fillRGB ?? 0, run.role == "header" ? 0xff0000 : 0)
                    }
                }
            }
        }
    }

    func testFieldAftergroupStaysWithinItsOwnHeaderOrFooterBox() throws {
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            for (preamble, message) in [("", "Aftergroup at a live running-field boundary"),
                                       (driver, "Unexpected aftergroup or changed color driver")] {
                for field in ["@oddhead", "@oddfoot"] {
                    let prefix = #"\def\"# + field
                    let pending = prefix + #"{A\hfil\aftergroup\relax}X\newpage Y"#
                    XCTAssertThrowsError(try japaneseColumns(pending, preamble: preamble, engine: engine)) {
                        XCTAssertTrue(String(describing: $0).contains(message), String(describing: $0))
                    }
                    let nested = prefix + #"{A{\aftergroup B}\hfil}X\newpage Y"#
                    let doc = try japaneseColumns(nested, preamble: preamble, engine: engine)
                    XCTAssertEqual(fieldText(doc, field == "@oddhead" ? "header" : "footer"), ["AB"])
                }
            }
        }
    }

    func testFieldColorScopeRejectsEscapingActionsAndBrokenDriverPairs() throws {
        for change in [#"\aftergroup\relax"#, #"\aftergroup\reset@color"#,
                       #"\special{color push Red}"#, #"\def\reset@color{}"#] {
            let fields = #"\def\@oddhead{\hfil A"# + change + "}"
            XCTAssertThrowsError(try japaneseColumns(fields + #"X\newpage Y"#, preamble: driver), change) {
                XCTAssertTrue(String(describing: $0).contains("color"), String(describing: $0))
            }
        }
        XCTAssertThrowsError(try japaneseColumns(#"X\newpage Y"#,
            preamble: driver + #"\def\default@color{\message{unexpected}Black}"#)) {
            XCTAssertTrue(String(describing: $0).contains("color"), String(describing: $0))
        }
    }

    func testRestoredFormatBaselineRegisterCannotEscapeTheResetWriteGuard() throws {
        XCTAssertThrowsError(try compile(#"""
        \documentclass{article}\makeatletter
        \newskip\alternate \let\original\normalbaselineskip \let\normalbaselineskip\alternate
        \begin{document}
        \global\let\normalbaselineskip\original
        \def\@oddhead{\global\normalbaselineskip=30pt\hfil}
        \def\@oddfoot{\vbox{\baselineskip\normalbaselineskip\hbox{a}\hbox{b}}\hfil}
        X\end{document}
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("running-page reset"), String(describing: $0))
        }
    }

    func testARealCircleAlignmentCanBePackedInsideALiveHeader() throws {
        let doc = try japaneseColumns(#"""
        \def\@oddhead{{\usefont{OMS}{txsy}{m}{n}\textcircled{\usefont{OT1}{cmr}{m}{n}g}}\hfil}
        \noindent 甲\newpage 乙
        """#, preamble: #"""
        \DeclareFontFamily{OMS}{txsy}{\skewchar\font48 }
        \DeclareFontShape{OMS}{txsy}{m}{n}{<->txsy}{}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["g◯"])
        let head = try XCTUnwrap(doc.pages.first).runs.filter { $0.role == "header" }
        XCTAssertEqual(try XCTUnwrap(head.last).ySP - (try XCTUnwrap(head.first)).ySP, 20233)
    }

    func testJapaneseLiveFieldsSurviveColumnSwitchesAndLateOverrides() throws {
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            let doc = try japaneseColumns(#"""
            \onecolumn\noindent 甲\par\twocolumn
            \noindent 乙\par\newpage
            \noindent 丙\par\onecolumn
            \noindent 丁\par
            """#, engine: engine)
            XCTAssertEqual(fieldText(doc, "header"), ["奇1", "2偶", "奇3"])
            XCTAssertEqual(fieldText(doc, "body"), ["甲", "乙丙", "丁"])
            XCTAssertEqual(fieldText(doc, "footer"), ["下1", "2末", "下3"])
            let late = try japaneseColumns(#"""
            \twocolumn[{\noindent 広い題名\par}]
            \noindent 左\par\newpage
            \thispagestyle{front}\noindent 右\par\newpage
            \noindent 次\par
            """#, engine: engine)
            XCTAssertEqual(fieldText(late, "header"), ["旧", "2偶"])
            XCTAssertEqual(fieldText(late, "body"), ["広い題名左右", "次"])
            XCTAssertEqual(fieldText(late, "footer"), ["旧", "2末"])
        }
    }

    func testJapaneseLiveFieldsCountFloatPagesInPhysicalOrder() throws {
        let preamble = #"""
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \newenvironment{figure*}{\@dblfloat{figure}}{\end@dblfloat}
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            let stacked = try japaneseColumns(#"""
            \noindent 第一\par
            \begin{figure}[p]\centering 図A\end{figure}
            \clearpage\noindent 第二\par
            """#, preamble: preamble, engine: engine)
            XCTAssertEqual(fieldText(stacked, "header"), ["奇1", "2偶"])
            XCTAssertEqual(fieldText(stacked, "body"), ["第一図A", "第二"])
            XCTAssertEqual(fieldText(stacked, "footer"), ["下1", "2末"])
            let spread = try japaneseColumns(#"""
            \noindent 第一\par
            \begin{figure*}[p]\centering 両段図B\end{figure*}
            \clearpage\noindent 第二\par
            """#, preamble: preamble, engine: engine)
            XCTAssertEqual(fieldText(spread, "header"), ["奇1", "2偶", "奇3"])
            XCTAssertEqual(fieldText(spread, "body"), ["第一", "両段図B", "第二"])
            XCTAssertEqual(fieldText(spread, "footer"), ["下1", "2末", "下3"])
        }
    }

    func testJapaneseFieldsRejectUnmodeledOutputWrappers() throws {
        for helper in ["@opcol", "@outputdblcol", "@outputpage", "@firstcolumntrue"] {
            XCTAssertThrowsError(try japaneseColumns(#"\noindent 甲\newpage 乙"#,
                preamble: #"\def\"# + helper + #"{\message{extra}}"#), helper) {
                XCTAssertTrue(String(describing: $0).contains("two-column output"), String(describing: $0))
            }
        }
    }

    func testHeadAndFootArePackedOnTheirOwnPages() throws {
        let doc = try compile(splitFields + #"""
        \begin{document}A\newpage\thispagestyle{plain}B\newpage
        \thispagestyle{empty}C\newpage D\end{document}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["H1", "", "", "H4"])
        XCTAssertEqual(fieldText(doc, "footer"), ["F1", "P2", "", "F4"])
    }

    func testDirectHeaderAssignmentsAfterPlainRemainLiveAcrossAOnePageOverride() throws {
        let source = #"""
        \documentclass{article}\makeatletter\@twosidetrue
        \pagestyle{plain}
        \def\@oddhead{O\thepage\hfil}\def\@evenhead{\hfil E\thepage}
        \let\@oddfoot\@empty\let\@evenfoot\@empty
        \begin{document}
        A\newpage B\newpage
        \thispagestyle{plain}C\newpage
        \def\@evenhead{Late\hfil\thepage}D\newpage
        \thispagestyle{empty}E\end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(fieldText(doc, "header"), ["O1", "E2", "", "Late4", ""])
        XCTAssertEqual(fieldText(doc, "footer"), ["", "", "3", "", ""])
        let single = try compile(source.replacingOccurrences(of: #"\@twosidetrue"#, with: #"\@twosidefalse"#))
        XCTAssertEqual(fieldText(single, "header"), ["O1", "O2", "", "O4", ""])
        let bad = source.replacingOccurrences(of: #"O\thepage"#, with: #"\UnknownHeader\thepage"#)
        XCTAssertThrowsError(try compile(bad)) {
            XCTAssertTrue(String(describing: $0).contains("UnknownHeader"), String(describing: $0))
        }
    }

    func testHeadingFieldsAndPlainOverrideResolveAtShipout() throws {
        let doc = try compile(splitFields + #"""
        \begin{document}\thispagestyle{plain}A
        \makeatletter\def\ps@plain{\ps@empty\def\@oddfoot{\hfil T\hfil}}\makeatother
        \newpage B\makeatletter\def\@oddfoot{L\hfil\thepage}\makeatother\end{document}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["", "H2"])
        XCTAssertEqual(fieldText(doc, "footer"), ["T", "L2"])
    }

    func testUnusedUnsupportedFieldIsNotRunOrSilentlySkippedWhenNeeded() throws {
        let changed = splitFields + #"\makeatletter\def\@oddfoot{\UndefinedInFoot}\makeatother"#
        let single = try compile(changed + #"\begin{document}\thispagestyle{empty}A\end{document}"#)
        XCTAssertEqual(fieldText(single, "footer"), [""])
        XCTAssertThrowsError(try compile(changed + #"\begin{document}\thispagestyle{empty}A\newpage B\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("UndefinedInFoot"), String(describing: $0))
        }
    }

    func testEvenFootIsNotLostWhenOddFootIsEmpty() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter\@twosidetrue
        \def\ps@headings{\ps@empty\def\@oddhead{R\hfil}\def\@evenhead{\hfil L}\def\@evenfoot{E\thepage\hfil}}
        \pagestyle{headings}\makeatother
        \begin{document}A\newpage B\newpage C\end{document}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["R", "L", "R"])
        XCTAssertEqual(fieldText(doc, "footer"), ["", "E2", ""])
    }

    func testOnePageHeadingsInstallTheirOwnFieldsAndRestoreTheBaseStyle() throws {
        for (base, head, foot) in [
            ("", "H2", "F2"), (#"\pagestyle{plain}"#, "", "P2"), (#"\pagestyle{empty}"#, "", "")
        ] {
            let doc = try compile(splitFields + base +
                #"\begin{document}\thispagestyle{headings}A\newpage B\end{document}"#)
            XCTAssertEqual(fieldText(doc, "header"), ["H1", head], base)
            XCTAssertEqual(fieldText(doc, "footer"), ["F1", foot], base)
        }
    }

    func testOnePageHeadingAliasIsResolvedByNameAtWrappedShipout() throws {
        let doc = try compile(splitFields + #"""
        \makeatletter\let\ps@title\ps@headings\makeatother
        \output\expandafter{\the\output\typeout{AFTER-HEAD}}
        \begin{document}\thispagestyle{title}A
        \makeatletter\def\ps@title{\ps@empty\def\@oddfoot{Z\hfil}}\makeatother
        \newpage B\end{document}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["", "H2"])
        XCTAssertEqual(fieldText(doc, "footer"), ["Z", "F2"])
        XCTAssertEqual(doc.messages.filter { $0 == "AFTER-HEAD" }.count, 4)
    }

    func testNonMacroOrParameterizedFootIsNotMistakenForAnEmptyField() throws {
        for bad in [#"\let\@oddfoot=X"#, #"\def\@oddfoot##1{}"#] {
            let setup = #"\documentclass{article}\makeatletter\def\ps@headings{\ps@empty"#
                + #"\def\@oddhead{{\slshape\rightmark}\hfil\thepage}"# + bad
                + #"}\pagestyle{headings}\makeatother\begin{document}"#
            XCTAssertThrowsError(try compile(setup + #"A\end{document}"#)) {
                XCTAssertTrue(String(describing: $0).contains("separate footer"), String(describing: $0))
            }
            XCTAssertNoThrow(try compile(setup + #"\thispagestyle{empty}A\end{document}"#))
        }
    }

    func testCleardoublepageSuppressesOnlyTheJapaneseBlankVersoFolio() throws {
        let source = #"""
        \documentclass{probe}\makeatletter\@twosidetrue\pagestyle{plain}
        \begin{document}A\cleardoublepage B\end{document}
        """#
        // Compare the three article pages with latex, platex and uplatex.
        // All advance the counter, including a verso with no painted marks.
        for engine in [BarenEngineProfile.standard, .pTeX, .upTeX] {
            let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                             fontProfile: .computerModern, engineProfile: engine)
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() },
                           ["A1", engine == .standard ? "2" : "", "B3"], engine.rawValue)
        }
    }

    func testTwoColumnsKeepCompactOnePageHeadsAndRejectAnUnpaintedFoot() throws {
        let compact = #"""
        \documentclass{article}\makeatletter
        \def\ps@headings{\ps@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
        \pagestyle{headings}\makeatother\begin{document}\twocolumn
        \thispagestyle{headings}
        """#
        let beforeSwitch = compact.replacingOccurrences(of: #"\twocolumn"#, with: "") + #"\twocolumn "#
        for program in [compact, beforeSwitch] {
            let doc = try compile(program + #"A\end{document}"#)
            XCTAssertEqual(fieldText(doc, "header"), ["1"])
            XCTAssertEqual(fieldText(doc, "footer"), [""])
        }
        let changed = compact + #"\makeatletter\def\ps@headings{\ps@empty\def\@oddfoot{X\hfil}}\makeatother "#
        XCTAssertThrowsError(try compile(changed + #"A\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("separate footer"), String(describing: $0))
        }
        XCTAssertNoThrow(try compile(changed + #"\thispagestyle{empty}A\end{document}"#))
    }

    func testOnePageStyleCanCrossAnEmptyColumnSwitchInEitherDirection() throws {
        let doc = try compile(splitFields + #"""
        \pagestyle{empty}\begin{document}\twocolumn
        \thispagestyle{headings}\onecolumn A\newpage B\end{document}
        """#)
        XCTAssertEqual(fieldText(doc, "header"), ["H1", ""])
        XCTAssertEqual(fieldText(doc, "footer"), ["F1", ""])
    }

    func testLateFootAfterPersistentCompactStyleIsCheckedAtOutput() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \def\ps@headings{\ps@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
        \pagestyle{headings}\def\@oddfoot{L\hfil}\makeatother
        \begin{document}\twocolumn
        """#
        XCTAssertThrowsError(try compile(source + #" A\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("separate footer"), String(describing: $0))
        }
        XCTAssertNoThrow(try compile(source + #"\thispagestyle{empty}A\end{document}"#))
        let late = source.replacingOccurrences(of: #"\def\@oddfoot{L\hfil}"#, with: #"\def\@oddhead{V\hfil}"#)
        XCTAssertThrowsError(try compile(late + #" A\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("changed before shipout"), String(describing: $0))
        }
    }

    func testCompactOnePageHeadStillWorksWithAChangedColorReset() throws {
        let compact = #"""
        \documentclass{article}\makeatletter
        \def\normalcolor{}
        \def\ps@headings{\ps@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
        \pagestyle{headings}\makeatother\begin{document}
        \thispagestyle{headings}A\end{document}
        """#
        let doc = try compile(compact)
        XCTAssertEqual(fieldText(doc, "header"), ["1"])
        XCTAssertEqual(fieldText(doc, "footer"), [""])
    }

    func testSingleColumnOnePageHeadMatchesThePersistentArticleHead() throws {
        let setup = #"""
        \documentclass{article}\makeatletter
        \def\ps@headings{\ps@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
        \pagestyle{headings}\makeatother
        """#
        let plain = try compile(setup + #"\begin{document}A\end{document}"#)
        let once = try compile(setup + #"\begin{document}\thispagestyle{headings}A\end{document}"#)
        XCTAssertEqual(fieldText(once, "header"), ["1"])
        let a = try XCTUnwrap(plain.pages[0].runs.first { $0.role == "header" })
        let b = try XCTUnwrap(once.pages[0].runs.first { $0.role == "header" })
        XCTAssertEqual(a.xSP, b.xSP)
        XCTAssertEqual(a.ySP, b.ySP)
        XCTAssertEqual(a.texFont, b.texFont)
        let late = #"\makeatletter\def\@oddfoot{X\hfil}\makeatother\begin{document}A\end{document}"#
        XCTAssertThrowsError(try compile(setup + late)) {
            XCTAssertTrue(String(describing: $0).contains("separate footer"), String(describing: $0))
        }
    }

    func testRepeatedHeadingSelectionsKeepLateBoundFields() throws {
        let many = String(repeating: #"\pagestyle{headings}"#, count: 258)
        let doc = try compile(splitFields + many + #"\begin{document}A\end{document}"#)
        XCTAssertEqual(fieldText(doc, "footer"), ["F1"])
    }

    func testPlainFieldsAreSelectedAtShipoutAndOnlyOverrideOnePage() throws {
        for (body, expected) in [
            (#"\thispagestyle{plain}\pagestyle{empty}"#, ["LeftRight", ""]),
            (#"\thispagestyle{empty}\thispagestyle{plain}"#, ["LeftRight", "LeftRight"]),
            (#"\thispagestyle{plain}\thispagestyle{empty}"#, ["", "LeftRight"]),
            (#"\thispagestyle{plain}\makeatletter\def\ps@plain{\ps@empty\def\@oddfoot{Z\hfil}}\makeatother"#,
             ["Z", "LeftRight"])
        ] {
            let doc = try compile(livePlain + #"\begin{document}"# + body + #" A\newpage B\end{document}"#)
            let fields = doc.pages.map { $0.runs.filter { $0.role == "footer" }.map(\.text).joined() }
            XCTAssertEqual(fields, expected, body)
        }
    }

    func testPlainOverrideRunsInsideWrappedOutputBeforeItsSuffix() throws {
        let doc = try compile(livePlain + #"""
        \output\expandafter{\the\output\typeout{AFTER-PAGE}}
        \begin{document}\thispagestyle{plain}\pagestyle{empty}A\newpage B\end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "footer" }.map(\.text).joined() },
                       ["LeftRight", ""])
        XCTAssertEqual(doc.messages.filter { $0 == "AFTER-PAGE" }.count, 4)
    }

    func testBundledRaisedFooterRunsOnlyOnThePageThatUsesIt() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \def\ps@leaf{\def\@oddfoot{\raisebox{-2pt}[0pt]{Stamp\thepage}\hss}}
        \begin{document}\thispagestyle{leaf}A\end{document}
        """#
        func bundled(_ text: String) throws -> PageDocument {
            try Baren.compile(entry: "main.tex", files: ["main.tex": text, "probe.cls": initial])
        }
        let twoPages = source.replacingOccurrences(of: #"A\end{document}"#, with: #"A\newpage B\end{document}"#)
            .replacingOccurrences(of: "Stamp", with: #"\typeout{STAMP:\thepage}Stamp"#)
        let lowered = try bundled(twoPages)
        let control = try bundled(twoPages.replacingOccurrences(of: "-2pt", with: "0pt"))
        XCTAssertEqual(fieldText(lowered, "footer"), ["Stamp1", "2"])
        XCTAssertEqual(lowered.messages.filter { $0.hasPrefix("STAMP:") }, ["STAMP:1"])
        let first = try XCTUnwrap(lowered.pages.first?.runs.first { $0.role == "footer" })
        let baseline = try XCTUnwrap(control.pages.first?.runs.first { $0.role == "footer" })
        XCTAssertEqual(first.xSP, baseline.xSP)
        XCTAssertEqual(first.ySP - baseline.ySP, 2 * 65_536)
        let late = source.replacingOccurrences(of: #"A\end{document}"#,
            with: #"\def\ps@leaf{\def\@oddfoot{\raisebox{4pt}{Next\thepage}}}A\end{document}"#)
        let raised = try bundled(late)
        XCTAssertEqual(fieldText(raised, "footer"), ["Next1"])
        let updated = try XCTUnwrap(raised.pages.first?.runs.first { $0.role == "footer" })
        XCTAssertEqual(updated.ySP - baseline.ySP, -4 * 65_536)
        let replaced = late.replacingOccurrences(of: #"\raisebox{4pt}{Next\thepage}"#, with: "Other")
        XCTAssertThrowsError(try bundled(replaced)) { error in
            XCTAssertTrue(String(describing: error).contains("one-page footer or its layout changed"), "\(error)")
        }
        let missing = source.replacingOccurrences(of: "Stamp", with: #"\missingfield"#)
        XCTAssertThrowsError(try bundled(missing)) { error in
            XCTAssertTrue(String(describing: error).contains(#"\missingfield"#), "\(error)")
        }
        XCTAssertEqual(fieldText(try compile(source), "footer"), ["Stamp1"])
        let changed = source.replacingOccurrences(of: #"\thispagestyle{leaf}"#,
                                                 with: #"\thispagestyle{leaf}\thispagestyle{empty}"#)
        XCTAssertEqual(fieldText(try bundled(changed.replacingOccurrences(of: "Stamp", with: #"\missingfield"#)),
                                 "footer"), [""])
        let unknown = source.replacingOccurrences(of: #"\raisebox{-2pt}[0pt]{Stamp\thepage}\hss"#, with: "Other")
        XCTAssertThrowsError(try bundled(unknown)) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported page style head or footer template"))
            XCTAssertNil((error as? BarenError)?.requirement)
        }
    }

    func testRaisedFooterInTheStandardLetterClass() throws {
        let base = try ReferenceTeX.current.distribution().appendingPathComponent("tex/latex/base")
        let letter = try String(contentsOf: base.appendingPathComponent("letter.cls"), encoding: .utf8)
        let size = try String(contentsOf: base.appendingPathComponent("size11.clo"), encoding: .utf8)
        let source = #"""
        \documentclass[11pt]{letter}
        \date{June 1}\location{East gate}\telephone{Office 16}
        \begin{document}\begin{letter}{Bob}
        \opening{Dear Bob,}Test.\closing{Regards,}
        \end{letter}\end{document}
        """#
        let files = ["main.tex": source, "letter.cls": letter, "size11.clo": size]
        let bundled = try Baren.compile(entry: "main.tex", files: files)
        XCTAssertEqual(fieldText(bundled, "footer").map { $0.filter { !$0.isWhitespace } }, ["EastgateOffice16"])
        let doc = try Baren.compileProject(entry: "main.tex", files: files, fontProfile: .computerModern).document
        XCTAssertEqual(fieldText(doc, "footer").map { $0.filter { !$0.isWhitespace } }, ["EastgateOffice16"])
    }

    func testOnePageRaisedFooterRetainsShiftAndLateAssignments() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \def\labeltext{Before}
        \def\ps@leaf{\let\@oddhead\@empty
          \def\@oddfoot{\raisebox{-7pt}[0pt]{\hb@xt@\textwidth{%
            \hspace*{12pt}\labeltext\hfill\thepage}}\hss}}
        \begin{document}
        \thispagestyle{leaf}\def\labeltext{(Late)}A\newpage B\end{document}
        """#
        for percent in [nil, 80, 113, 200] as [Int?] {
            let reader = percent.map { ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                marginsMM: .init(top: 12.125, right: 13.375, bottom: 19.5, left: 14.875), textScalePercent: $0) }
            let shifted = try compile(source, reader: reader)
            // The Reader scales absolute positions, including the footer.
            // Compare two independently constructed boxes after that mapping
            // instead of rounding a scaled difference between their baselines.
            let reference = source.replacingOccurrences(
                of: #"\raisebox{-7pt}[0pt]{"#, with: #"\hbox{\setbox0=\hbox{\lower7pt"#)
                .replacingOccurrences(of: #"}}\hss"#, with: #"}}\ht0=0pt\box0}\hss"#)
            let lowered = try compile(reference, reader: reader)
            let normal = try compile(source.replacingOccurrences(of: "-7pt", with: "0pt"), reader: reader)
            XCTAssertEqual(fieldText(shifted, "footer"), ["(Late)1", "2"])
            XCTAssertEqual(shifted.pages.count, lowered.pages.count)
            XCTAssertEqual(shifted.pages.count, normal.pages.count)
            for (index, page) in shifted.pages.enumerated() {
                guard index < lowered.pages.count, index < normal.pages.count else { continue }
                let reference = lowered.pages[index].runs
                let control = normal.pages[index].runs
                XCTAssertEqual(page.runs.count, reference.count)
                XCTAssertEqual(page.runs.count, control.count)
                for ((run, expected), baseline) in zip(zip(page.runs, reference), control) {
                    XCTAssertEqual(run.text, expected.text)
                    XCTAssertEqual(run.xSP, expected.xSP)
                    XCTAssertEqual(run.ySP, expected.ySP)
                    XCTAssertEqual(run.texFont, expected.texFont)
                    if index == 0 && run.role == "footer" {
                        XCTAssertGreaterThan(run.ySP, baseline.ySP)
                        if reader == nil { XCTAssertEqual(run.ySP - baseline.ySP, 7 * 65536) }
                    } else {
                        XCTAssertEqual(run.ySP, baseline.ySP)
                    }
                }
            }
        }
    }

    func testRaisedFooterExecutesOnlyWhenShipped() throws {
        let source = #"""
        \documentclass{article}\makeatletter\pagestyle{empty}
        \def\ps@leaf{\def\@oddfoot{\raisebox{2pt}[0pt][0pt]{\unknownfield}\hss}}
        \begin{document}\thispagestyle{leaf}\thispagestyle{empty}A\end{document}
        """#
        XCTAssertEqual(fieldText(try compile(source), "footer"), [""])
        let active = source.replacingOccurrences(of: #"\thispagestyle{empty}"#, with: "")
        let late = active.replacingOccurrences(of: #"\unknownfield"#, with: #"X\thepage"#)
        XCTAssertEqual(fieldText(try compile(late), "footer"), ["X1"])
        XCTAssertThrowsError(try compile(active)) { error in
            XCTAssertTrue(String(describing: error).contains(#"\unknownfield"#), "\(error)")
        }
    }

    func testOnePageFooterBoxOnACompactStyleUsesTheLiveDefinitionAtShipout() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \def\ps@leaf{\let\@oddhead\@empty\let\@evenhead\@empty
          \def\@oddfoot{\hbox to \textwidth{Before\hfil}}\let\@evenfoot\@oddfoot}
        \begin{document}
        \noindent A\newpage\thispagestyle{leaf}
        \def\ps@leaf{\typeout{LEAF:\thepage}\ps@empty
          \def\@oddfoot{\hbox to \textwidth{\iftrue Late\hfil\thepage\else Old\fi}}}
        \noindent B\newpage\noindent C\end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(fieldText(doc, "footer"), ["1", "Late2", "3"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("LEAF:") }, ["LEAF:2"])
    }

    func testRunningFieldsUseTheSnapshotOfAMSPunctuationWithoutChangingTheBody() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \frenchspacing
        \def\frenchspacing{\sfcode`\.1006\sfcode`\?1005\sfcode`\!1004%
          \sfcode`\:1003\sfcode`\;1002\sfcode`\,1001 }
        \def\ps@leaf{\ps@empty
          \def\@oddhead{\typeout{PFX:H=\the\sfcode46/\the\sfcode63/\the\sfcode33/\the\sfcode58/\the\sfcode59/\the\sfcode44}%
            a. a? a! a: a; a, a\hfil\thepage}}
        \pagestyle{leaf}\begin{document}
        \nonfrenchspacing\def\frenchspacing{CHANGED}
        A\newpage\typeout{PFX:B=\the\sfcode46}B\end{document}
        """#
        let doc = try compile(source)
        let factors = "PFX:H=1006/1005/1004/1003/1002/1001"
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [factors, "PFX:B=3000", factors])
        XCTAssertFalse(fieldText(doc, "header").joined().contains("CHANGED"))
        let extra = source.replacingOccurrences(of: #"1001 }"#, with: #"1001 \message{EXTRA}}"#)
        XCTAssertThrowsError(try compile(extra)) {
            XCTAssertTrue(String(describing: $0).contains("normalsfcodes"), String(describing: $0))
        }
    }

    func testOnePageRightFolioSelectsItsSizeAtShipoutAndRestoresThePageStyle() throws {
        let source = #"""
        \documentclass{article}\makeatletter\@twosidetrue
        \def\small{\fontsize{9pt}{11pt}\selectfont}
        \def\ps@leaf{\let\@oddhead\@empty\let\@evenhead\@empty
          \def\@oddfoot{\reset@font\small\hfil\thepage}\let\@evenfoot\@oddfoot}
        \begin{document}
        \thispagestyle{leaf}A\newpage
        \thispagestyle{leaf}\def\small{\fontsize{8pt}{9pt}\selectfont}B\newpage
        C\newpage\thispagestyle{leaf}\thispagestyle{empty}D\end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(fieldText(doc, "footer"), ["1", "2", "3", ""])
        let feet = doc.pages.flatMap { $0.runs.filter { $0.role == "footer" } }
        XCTAssertEqual(feet.map(\.sizeSP), [9 * 65_536, 8 * 65_536, 10 * 65_536])
        // Both margins are 62pt, and the text block is exactly 345pt wide.
        XCTAssertEqual(feet.prefix(2).map { $0.xSP + $0.advanceSP },
                       Array(repeating: PageCoordinateOrigin.physicalOneInchSP + 407 * 65_536, count: 2))
    }

    func testOnePageRightFolioNeverIgnoresAnExtraCommand() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \def\ps@leaf{\let\@oddhead\@empty\let\@evenhead\@empty
          \def\@oddfoot{\hfil\thepage\UnknownAction}\let\@evenfoot\@oddfoot}
        \begin{document}\thispagestyle{leaf}X\end{document}
        """#
        XCTAssertThrowsError(try compile(source))
        let late = source.replacingOccurrences(of: #"\thepage\UnknownAction"#, with: #"\thepage"#)
            .replacingOccurrences(of: #"\thispagestyle{leaf}X"#, with:
                #"\thispagestyle{leaf}\def\ps@leaf{\def\@oddfoot{\hfil\thepage\UnknownAction}}X"#)
        XCTAssertThrowsError(try compile(late)) {
            XCTAssertTrue(String(describing: $0).contains("UnknownAction"), String(describing: $0))
        }
    }

    func testOnePageFooterBoxOnAnEmptyStyleIsLocalAndOnlyRunsWhenSelected() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \def\ps@leaf{\let\@oddhead\@empty\let\@evenhead\@empty
          \def\@oddfoot{\hbox to \textwidth{\hfil Seal\thepage}}\let\@evenfoot\@oddfoot}
        \begin{document}
        \thispagestyle{leaf}\thispagestyle{empty}A\newpage
        \thispagestyle{leaf}B\newpage C\end{document}
        """#
        XCTAssertEqual(fieldText(try compile(source), "footer"), ["", "Seal2", ""])
    }

    func testOnePageFooterBoxRunsOnlyTheSelectedFieldAndBranch() throws {
        let source = #"""
        \documentclass{article}\makeatletter\@twosidetrue
        \def\ps@leaf{\def\@oddfoot{\hbox to \textwidth{\ifshow Seal\hfil\else\bad\fi}}%
          \let\@evenfoot\@oddfoot}
        \let\ifshow\iffalse
        \begin{document}
        \thispagestyle{leaf}\thispagestyle{plain}A\newpage
        \thispagestyle{leaf}\let\ifshow\iftrue B\newpage C\end{document}
        """#
        XCTAssertEqual(fieldText(try compile(source), "footer"), ["1", "Seal", "3"])
        let invalid = source.replacingOccurrences(of: #"\let\ifshow\iftrue"#, with: "")
        XCTAssertThrowsError(try compile(invalid)) { error in
            XCTAssertTrue(String(describing: error).contains(#"\bad"#), "\(error)")
        }
    }

    func testOnePageFooterBoxCannotMaskLateInvalidSetupOrADestination() throws {
        let prefix = #"""
        \documentclass{article}\makeatletter
        \def\ps@leaf{\def\@oddfoot{\hbox{Before}}}
        \begin{document}\thispagestyle{leaf}
        """#
        for change in [#"\def\ps@leaf#1{}"#, #"\def\ps@leaf{Text}"#, #"\let\ps@leaf\relax"#,
                       #"\def\ps@leaf{\def\@oddfoot{\hbox{\pdfdest name{F}xyz\relax}}}"#] {
            XCTAssertThrowsError(try compile(prefix + change + #" A\end{document}"#), change)
        }
    }

    func testRunningFieldsShareOneNormalFontResetIncludingTheOpeningPage() throws {
        let doc = try compile(splitFields + #"""
        \makeatletter\newcount\serial
        \def\report#1{\typeout{PU:#1/\thepage/\the\serial/\f@size}}
        \def\ps@opening{\ps@empty\def\@oddhead{\report{Q}Q\hfil}\def\@oddfoot{\report{F}\hfil F}}
        \def\@oddhead{\report{H}H\hfil}\def\@oddfoot{\report{G}\hfil G}
        \AddToHook{shipout/before}{\report{before}}
        \begin{document}\fontsize{9}{11}\selectfont
        \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
          \report{\expandafter\fontname\font@name}\endgroup}
        \thispagestyle{opening}\noindent A\clearpage\report{body}\noindent B\end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
            "PU:cmr9/1/1/9", "PU:cmr10/1/2/10", "PU:Q/1/2/10", "PU:F/1/2/10",
            "PU:before/1/2/9", "PU:body/2/2/9",
            "PU:cmr9/2/3/9", "PU:cmr10/2/4/10", "PU:H/2/4/10", "PU:G/2/4/10", "PU:before/2/4/9"
        ])
        XCTAssertEqual(fieldText(doc, "header"), ["Q", "H"])
        XCTAssertEqual(fieldText(doc, "footer"), ["F", "G"])
    }

    func testRunningPickupSharesTheEquationResetAcrossBothColumns() throws {
        let doc = try compile(splitFields + #"\makeatletter"# + equationReset + #"""
        \twocolumn\newcount\serial
        \def\@oddhead{\tag\the\serial\hfil}\def\@oddfoot{\hfil\tag\the\serial}
        \begin{document}\def\tag{X}
        \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
          \typeout{PU:\tag\the\serial}\endgroup}
        \noindent A\newpage B\clearpage\typeout{PU:body\tag\the\serial}\end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, ["PU:T1", "PU:T2", "PU:bodyX2"])
        XCTAssertEqual(fieldText(doc, "header"), ["T2"])
        XCTAssertEqual(fieldText(doc, "footer"), ["T2"])
    }

    func testRunningPickupCannotBeSilentlyReplacedBetweenFields() {
        let source = splitFields + #"""
        \makeatletter\begin{document}
        \let\stockpickup\pickup@font
        \g@addto@macro\pickup@font{\begingroup\typeout{PU:live}\endgroup}
        \def\@oddhead{\global\let\pickup@font\stockpickup H\hfil}
        \noindent A\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("running-page reset"), String(describing: $0))
        }
    }

    func testOnePageStyleCanRestoreTheUnchangedTopSkip() throws {
        let stock = try compile(splitFields + #"""
        \topskip=10pt plus1pt minus2pt\relax
        \begin{document}\noindent A\newpage\noindent B\end{document}
        """#)
        let baseline = try XCTUnwrap(stock.pages.last?.runs.first { $0.text == "B" }).ySP
        for prefix in ["", #"\global"#] {
            let doc = try compile(splitFields + #"""
            \makeatletter\topskip=10pt plus1pt minus2pt\relax
            \newskip\normaltopskip\normaltopskip=\topskip
            \def\ps@opening{\ps@empty\#(prefix)\topskip\normaltopskip\typeout{TOP=\the\topskip}}
            \begin{document}\thispagestyle{opening}
            \noindent A\newpage\noindent B\end{document}
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TOP=") }, ["TOP=10.0pt plus 1.0pt minus 2.0pt"])
            XCTAssertEqual(fieldText(doc, "header"), ["", "H2"])
            XCTAssertEqual(fieldText(doc, "footer"), ["", "F2"])
            XCTAssertEqual(try XCTUnwrap(doc.pages.last?.runs.first { $0.text == "B" }).ySP, baseline)
        }
    }

    func testOnePageStyleCannotOverwriteAnOuterTopSkip() throws {
        XCTAssertThrowsError(try compile(splitFields + #"""
        \makeatletter\topskip=10pt
        \def\ps@opening{\ps@empty\global\topskip=12pt\relax}
        \begin{document}\begingroup\topskip=12pt\relax
        \thispagestyle{opening}A\newpage\endgroup B\end{document}
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("Layout or delayed I/O"), String(describing: $0))
        }
    }

    func testOnePageStyleRejectsChangesToTheDetachedPageBuilder() throws {
        for assignment in [#"\topskip=11pt plus1pt minus2pt"#,
                           #"\global\topskip=10pt plus2pt minus2pt"#,
                           #"\global\topskip=10pt plus1pt minus3pt"#,
                           #"\topskip=10pt plus1fil minus2pt"#,
                           #"\topskip=9pt\topskip=10pt plus1pt minus2pt"#,
                           #"\global\parskip=\topskip"#] {
            XCTAssertThrowsError(try compile(splitFields + #"""
            \makeatletter\topskip=10pt plus1pt minus2pt\relax
            \def\ps@opening{\ps@empty\#(assignment)\relax}
            \begin{document}\thispagestyle{opening}A\end{document}
            """#), assignment)
        }
    }

    func testNamedOverrideUsesTheActualPageAtWrappedOutputAndRestoresItsParent() throws {
        let doc = try compile(splitFields + #"""
        \makeatletter
        \def\ps@opening{\typeout{STAMP:early}\ps@empty}
        \edef\KeepOutput{\the\output}\output={\KeepOutput}
        \begin{document}
        \noindent A\newpage\thispagestyle{opening}
        \def\ps@opening{\typeout{STAMP:\thepage}\ps@empty\def\@oddfoot{Start\hfil\thepage}}
        \noindent B\newpage\noindent C\end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("STAMP:") }, ["STAMP:2"])
        XCTAssertEqual(fieldText(doc, "header"), ["H1", "", "H3"])
        XCTAssertEqual(fieldText(doc, "footer"), ["F1", "Start2", "F3"])
    }

    func testLiveNamedOverrideRejectsLateParametersAndRenderedSetup() throws {
        for definition in [#"\def\ps@opening#1{}"#, #"\def\ps@opening{X}"#, #"\let\ps@opening\relax"#] {
            let prefix = #"\makeatletter\def\ps@opening{\ps@empty}\begin{document}\thispagestyle{opening}"#
            XCTAssertThrowsError(try compile(splitFields + prefix + definition + #" A\end{document}"#), definition)
        }
    }

    func testPlainOverrideRejectsChangedArgumentsAndRenderedSetup() throws {
        for body in [#"\def\ps@plain#1{}"#, #"\def\ps@plain{X}"#, #"\let\ps@plain\relax"#] {
            XCTAssertThrowsError(try compile(livePlain + #"\begin{document}\thispagestyle{plain}\makeatletter"#
                + body + #"\makeatother A\end{document}"#), body)
        }
    }

    private let localUpdate = #"""
    \documentclass{article}\pagestyle{empty}
    \begin{document}
    A\par\makeatletter
    \def\refreshpar{\iftrue\let\refreshpar\relax\fi\parindent=17pt\parskip=3pt\relax}
    \AddToHook{selectfont}{\refreshpar}
    \AddToHook{shipout/before}{\typeout{PROBE=before/\the\parindent/\the\parskip}\ifx\refreshpar\relax\typeout{PROBE=leak}\else\typeout{PROBE=active}\fi}
    \newpage
    \typeout{PROBE=after/\the\parindent/\the\parskip}
    \makeatother B\end{document}
    """#

    private func liveUpdate(head: String, foot: String, first: String = "") -> String {
        let fields = #"""
        \makeatletter
        \def\measure#1{\typeout{FIELD=#1/\the\parindent/\the\parskip/\ifx\refreshpar\relax off\else on\fi}}
        \def\ps@headings{\ps@empty\def\@oddhead{\#(head)H\hfil}\def\@oddfoot{\#(foot)\hfil F}}
        \pagestyle{headings}\makeatother
        """#
        return localUpdate.replacingOccurrences(of: #"\pagestyle{empty}"#, with: fields)
            .replacingOccurrences(of: #"A\par"#, with: first + #"A\par"#)
    }

    func testBothRunningFieldsReadTheFontUpdateBeforeLocalChanges() throws {
        let source = liveUpdate(head: #"\measure{H}\parindent=1pt\measure{inside}"#,
                                foot: #"\measure{F}\selectfont\measure{again}"#)
        let doc = try compile(source)
        XCTAssertEqual(fieldText(doc, "header"), ["H", "H"])
        XCTAssertEqual(fieldText(doc, "footer"), ["F", "F"])
        let page = ["FIELD=H/17.0pt/3.0pt/off", "FIELD=inside/1.0pt/3.0pt/off",
                    "FIELD=F/17.0pt/3.0pt/off", "FIELD=again/17.0pt/3.0pt/off"]
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FIELD=") }, page + page)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE=") },
                       ["PROBE=before/0.0pt/0.0pt", "PROBE=active", "PROBE=after/15.0pt/0.0pt plus 1.0pt",
                        "PROBE=before/0.0pt/0.0pt", "PROBE=active"])
    }

    func testEmptyOverrideDoesNotReuseRunningFieldReset() throws {
        let doc = try compile(liveUpdate(head: #"\measure{H}"#, foot: #"\measure{F}"#,
                                         first: #"\thispagestyle{empty}"#))
        XCTAssertEqual(fieldText(doc, "header"), ["", "H"])
        XCTAssertEqual(fieldText(doc, "footer"), ["", "F"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FIELD=") },
                       ["FIELD=H/17.0pt/3.0pt/off", "FIELD=F/17.0pt/3.0pt/off"])
    }

    func testGlobalChangesToLiveParagraphHookOrItsLengthsAreRejected() throws {
        for assignment in [#"\global\let\refreshpar\relax"#, #"\global\parindent=15pt"#,
                           #"\global\parskip=0pt plus1pt"#, #"\global\let\par@updaterelative\relax"#,
                           #"\global\parfillskip=1pt "#, #"\global\edef\f@parindent{\the\parindent}"#,
                           #"\global\def\scr@parskip{2pt}"#] {
            let source = liveUpdate(head: assignment, foot: #"\measure{F}"#)
            XCTAssertThrowsError(try compile(source), assignment) {
                XCTAssertTrue(String(describing: $0).contains("running-page reset helper changed"),
                              String(describing: $0))
            }
        }
    }

    func testLiveParagraphUpdateCanBeSelectedOnOnePage() throws {
        let source = liveUpdate(head: #"\measure{H}"#, foot: #"\measure{F}"#,
                                first: #"\thispagestyle{headings}"#)
            .replacingOccurrences(of: #"\pagestyle{headings}"#, with: #"\pagestyle{empty}"#)
        let doc = try compile(source)
        XCTAssertEqual(fieldText(doc, "header"), ["H", ""])
        XCTAssertEqual(fieldText(doc, "footer"), ["F", ""])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FIELD=") },
                       ["FIELD=H/17.0pt/3.0pt/off", "FIELD=F/17.0pt/3.0pt/off"])
    }

    func testUnknownLiveParagraphProgramsStillStop() throws {
        let source = liveUpdate(head: #"\measure{H}"#, foot: #"\measure{F}"#)
        for change in [#"\global\parindent=17pt"#, #"\typeout{unexpected}"#, #"\par@updaterelative"#] {
            let variant = source.replacingOccurrences(of: #"\parindent=17pt\parskip=3pt\relax"#, with: change)
            XCTAssertThrowsError(try compile(variant), change) {
                XCTAssertTrue(String(describing: $0).contains("nonempty selectfont hook"), String(describing: $0))
            }
        }
    }

    func testSelectFontParagraphUpdateEndsBeforeShipoutAndRestoresItsControl() throws {
        for setup in [#"\pagestyle{empty}"#, #"\pagestyle{plain}\thispagestyle{empty}"#] {
            var source = localUpdate.replacingOccurrences(of: #"\pagestyle{empty}"#, with: "")
            source = source.replacingOccurrences(of: #"A\par"#, with: setup + #"A\par"#)
            source = source.replacingOccurrences(of: #"\makeatother B"#, with: #"\makeatother\pagestyle{empty}B"#)
            let doc = try compile(source)
            XCTAssertEqual(doc.pages.count, 2)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE=") },
                           ["PROBE=before/0.0pt/0.0pt", "PROBE=active", "PROBE=after/15.0pt/0.0pt plus 1.0pt",
                            "PROBE=before/0.0pt/0.0pt", "PROBE=active"], setup)
            XCTAssertEqual(fieldText(doc, "footer"), ["", ""])
        }
    }

    func testLocalUpdateDoesNotSkipDimensionScanningOrTrailingText() throws {
        for assignment in [#"\parindent=30000pt"#, #"\parindent=2pt X"#, #"\parskip=missing"#] {
            let invalid = localUpdate.replacingOccurrences(of: #"\parindent=17pt\parskip=3pt"#, with: assignment)
            XCTAssertThrowsError(try compile(invalid), assignment) {
                XCTAssertFalse(String(describing: $0).contains("nonempty selectfont hook"), String(describing: $0))
            }
        }
    }

    func testLocalUpdateRejectsActiveControlsAndObservableEffects() throws {
        for change in [#"\global\parindent=2pt"#, #"\aftergroup\refreshpar"#,
                       #"\immediate\write16{TEXT}"#, #"\message{lost}"#,
                       #"\parskip=1pt\relax\gdef\bad{}"#] {
            let source = localUpdate.replacingOccurrences(of: #"\parindent=17pt\parskip=3pt"#, with: change)
            XCTAssertThrowsError(try compile(source), change) {
                XCTAssertTrue(String(describing: $0).contains("nonempty selectfont hook"), String(describing: $0))
            }
        }
    }

    func testRelativeParagraphUpdateRejectsIncompleteProgram() throws {
        let source = localUpdate.replacingOccurrences(of: #"\parindent=17pt\parskip=3pt\relax"#,
                                                      with: #"\par@updaterelative"#)
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("nonempty selectfont hook"), String(describing: $0))
        }
    }

    func testLocalUpdateAtBreakInDifferentFontRestoresBodyFont() throws {
        let source = localUpdate.replacingOccurrences(of: #"A\par"#, with: #"\itshape A\par"#)
        let doc = try compile(source)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.pages[0].runs.first?.texFont, "cmti10")
        XCTAssertEqual(doc.pages[1].runs.first?.texFont, "cmti10")
        XCTAssertFalse(doc.messages.contains("PROBE=leak"))

        let larger = localUpdate.replacingOccurrences(of: #"A\par"#, with: #"\fontsize{12pt}{14pt}\selectfont A\par"#)
        let big = try compile(larger)
        XCTAssertEqual(big.pages.count, 2)
        XCTAssertEqual(big.pages[0].runs.first?.sizeSP, 12 * 65536)
        XCTAssertEqual(big.pages[1].runs.first?.sizeSP, 12 * 65536)
        XCTAssertFalse(big.messages.contains("PROBE=leak"))
    }

    func testRelativeParagraphUpdateWithOriginalClassAndChangedUnitParser() throws {
        let dist = try ReferenceTeX.current.distribution()
        let cls = dist.appendingPathComponent("tex/latex/koma-script/scrbook.cls")
        guard FileManager.default.fileExists(atPath: cls.path),
              try String(contentsOf: cls, encoding: .utf8).contains("2024/10/24 v3.43 KOMA-Script") else {
            throw XCTSkip("The pinned KOMA-Script class is unavailable")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        func run(_ change: String, live: Bool = false) throws -> PageDocument {
            let fields = #"""
            \makeatletter
            \def\ps@headings{\ps@empty\def\@oddhead{H\hfil}\def\@oddfoot{\hfil F}%
              \def\@evenhead{E\hfil}\def\@evenfoot{\hfil G}}
            \pagestyle{headings}\makeatother
            """#
            let source = #"""
            \documentclass{scrbook}
            \#(live ? fields : #"\pagestyle{empty}"#)
            \begin{document}
            A\par\makeatletter
            \parindent=17pt
            \setparsizes{1.2em}{2pt}{0pt plus 1fil}
            \AddToHook{shipout/before}{\typeout{PROBE=before/\the\parindent}}
            \#(change)
            \newpage
            \typeout{PROBE=after/\the\parindent}
            \ifx\par@update\relax\typeout{PROBE=leak}\else\typeout{PROBE=active}\fi
            \makeatother B
            \end{document}
            """#
            try source.write(to: dir.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
            return try Baren.compileProject(entry: "main.tex", root: dir, maxPasses: 1, texmf: dist,
                                            fontProfile: .computerModern).document
        }
        let doc = try run("")
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE=") },
                       ["PROBE=before/0.0pt", "PROBE=after/17.0pt", "PROBE=active", "PROBE=before/0.0pt"])
        let live = try run("", live: true)
        XCTAssertEqual(fieldText(live, "header"), ["H", "E"])
        XCTAssertEqual(fieldText(live, "footer"), ["F", "G"])
        XCTAssertEqual(live.messages.filter { $0.hasPrefix("PROBE=") }, doc.messages.filter { $0.hasPrefix("PROBE=") })
        for command in ["parskip@update", "scr@defaultunits", "scr@@@defaultunits", "scr@parindent"] {
            XCTAssertThrowsError(try run(#"\def\"# + command + #"{\message{unexpected}}"#)) {
                XCTAssertTrue(String(describing: $0).contains("nonempty selectfont hook"), String(describing: $0))
            }
        }
    }

    func testParagraphFontHookRequiresAnEmptyStyleAndADisablingLet() throws {
        for (before, after) in [
            (#"\pagestyle{empty}"#, #"\pagestyle{plain}"#),
            (#"\iftrue"#, #"\iffalse"#),
            (#"\let\refreshpar\relax"#, #"\let\other\relax"#),
            (#"\let\refreshpar\relax"#, #"\let\refreshpar\relax\global\let\other\relax"#),
            (#"\AddToHook{selectfont}{\refreshpar}"#, #"\AddToHook{selectfont}{\refreshpar\refreshpar}"#)
        ] {
            let doc = localUpdate.replacingOccurrences(of: before, with: after)
            XCTAssertThrowsError(try compile(doc), after) {
                XCTAssertTrue(String(describing: $0).contains("nonempty selectfont hook"), String(describing: $0))
            }
        }
    }

    func testSelectFontRelaxAliasIsResolvedAgainInsideEachField() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter
        \let\alias\relax\AddToHook{selectfont}{\alias}
        \def\ps@plain{\ps@empty\def\@oddfoot{\def\alias{\typeout{LOCAL=YES}}\selectfont L\hfil R}}
        \pagestyle{plain}\makeatother
        \begin{document}\thispagestyle{plain}A\newpage B\end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "footer" }.map(\.text).joined() }, ["LR", "LR"])
        XCTAssertEqual(doc.messages.filter { $0 == "LOCAL=YES" }, ["LOCAL=YES", "LOCAL=YES"])
    }

    func testDeferredFloatPageConsumesTheOverrideBeforeTheBodyResumes() throws {
        let doc = try compile(livePlain + #"""
        \makeatletter
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \makeatother
        \begin{document}
        \thispagestyle{plain}\pagestyle{empty}
        \begin{figure}[p]Test\end{figure}\clearpage B
        \end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "footer" }.map(\.text).joined() },
                       ["LeftRight", ""])
    }

    func testGenericFieldsAndLiveEffectsMatchTheOriginalTraceAndDVI() throws {
        let frozen = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(frozen["cases"] as? [String: [String: Any]])
        for name in ["01-generic-fields.tex", "02-live-page-counter.tex", "05-live-effects-and-writes.tex", "06-redefined-field.tex", "07-field-line-settings.tex"] {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            let document = try compile(source)
            let expected = try XCTUnwrap(cases[name])
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("FIELD:") }, expected["trace"] as? [String], name)
            let original = try XCTUnwrap(expected["referenceDocument"] as? [String: Any])
            let pages = try XCTUnwrap(original["pages"] as? [[String: Any]])
            XCTAssertEqual(document.pages.count, pages.count, name)
            for (page, reference) in zip(document.pages, pages) {
                XCTAssertEqual(page.widthSP, (reference["widthSP"] as? NSNumber)?.int64Value, name)
                XCTAssertEqual(page.heightSP, (reference["heightSP"] as? NSNumber)?.int64Value, name)
                let runs = try XCTUnwrap(reference["runs"] as? [[String: Any]])
                XCTAssertEqual(page.runs.count, runs.count, name)
                for (run, originalRun) in zip(page.runs, runs) {
                    XCTAssertEqual(run.texFont, originalRun["texFont"] as? String, name)
                    XCTAssertEqual(run.texSlot.map(Int.init), originalRun["texSlot"] as? Int, name)
                    XCTAssertEqual(run.xSP, (originalRun["xSP"] as? NSNumber)?.int64Value, name)
                    XCTAssertEqual(run.ySP, (originalRun["ySP"] as? NSNumber)?.int64Value, name)
                    XCTAssertEqual(run.advanceSP, (originalRun["advanceSP"] as? NSNumber)?.int64Value, name)
                    XCTAssertEqual(run.sizeSP, (originalRun["sizeSP"] as? NSNumber)?.int64Value, name)
                }
            }
        }
    }

    func testEmptyPageOverrideExpiresBeforeTheFollowingCustomFields() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("01-generic-fields.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\noindent Body."#, with: #"\thispagestyle{empty}\noindent First.\newpage\noindent Second."#)
        let document = try compile(source)
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertTrue(document.pages[0].runs.allSatisfy { $0.role == "body" })
        XCTAssertEqual(document.pages[1].runs.filter { $0.role == "header" }.map(\.text).joined(), "LeftRight")
        XCTAssertEqual(document.pages[1].runs.filter { $0.role == "footer" }.map(\.text).joined(), "Center")
    }

    func testTwoSidedSelectionReadsTheLivePhysicalPageCounter() throws {
        let source = #"""
        \documentclass{article}\makeatletter\@twosidetrue
        \def\ps@fields{\def\@oddhead{Odd\hfil}\def\@evenhead{\hfil Even}%
          \def\@oddfoot{\hfil\thepage\hfil}\let\@evenfoot\@oddfoot}
        \pagestyle{fields}\makeatother
        \begin{document}A\newpage B\newpage C\end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() }, ["Odd", "Even", "Odd"])
        XCTAssertEqual(document.pages.map { $0.runs.filter { $0.role == "footer" }.map(\.text).joined() }, ["1", "2", "3"])
    }

    func testLiveWrapperPrefixSetsFieldsBeforePackingAndRestoresThemAfterShipout() throws {
        for name in [#"\@opcol"#, #"\@outputpage"#] {
            let doc = try compile(#"""
            \documentclass{article}\makeatletter\@twosidetrue
            \newcount\mycounter\def\tagname{old}
            \def\ps@fields{%
              \def\@oddhead{\typeout{FIELD:head/\tagname/\the\mycounter}\tagname\hfil}%
              \let\@evenhead\@oddhead
              \def\@oddfoot{\hfil\the\mycounter}\let\@evenfoot\@oddfoot}
            \let\stock\#(name)%
            \def\#(name){\typeout{FIELD:pre/\thepage}\def\tagname{new}%
              \advance\mycounter1\relax\stock\typeout{FIELD:post/\thepage}}
            \pagestyle{fields}
            \begin{document}
            \noindent A\write16{FIELD:body/\tagname/\the\mycounter}\newpage
            \noindent B\newpage\typeout{FIELD:after/\tagname/\the\mycounter}
            \end{document}
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() },
                           ["new", "new"], name)
            XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "footer" }.map(\.text).joined() },
                           ["1", "1"], name)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FIELD:") }, [
                "FIELD:pre/1", "FIELD:head/new/1", "FIELD:body/new/1", "FIELD:post/2",
                "FIELD:pre/2", "FIELD:head/new/1", "FIELD:post/3", "FIELD:after/old/0"
            ], name)
        }
    }

    func testLiveWrapperCannotReplaceOrSkipThePhysicalBox() throws {
        for (action, reason) in [
            ("", "must ship exactly once"),
            (#"\stock\stock"#, "must ship exactly once"),
            (#"\ht\@outputbox=12pt\relax\stock"#, "changed output box")
        ] {
            let source = #"""
            \documentclass{article}\makeatletter
            \def\ps@fields{\def\@oddhead{Odd\hfil}\let\@oddfoot\@empty}
            \let\stock\@outputpage\def\@outputpage{\#(action)}
            \pagestyle{fields}\begin{document}A\end{document}
            """#
            XCTAssertThrowsError(try compile(source), action) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(action): \(error)")
            }
        }
    }

    func testUnsupportedPhysicalGroupObservationIsExplicit() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \def\ps@fields{\def\@oddhead{\typeout{FIELD:group=\the\currentgrouplevel}\hfil}%
          \let\@evenhead\@oddhead\let\@oddfoot\@empty\let\@evenfoot\@empty}
        \pagestyle{fields}\makeatother\begin{document}A\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Physical frame group observation"), String(describing: $0))
        }
    }

    func testLocalFieldResetDefinitionsRestoreAndGlobalAssignmentsAreExplicit() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("negative/reset-helper-global.tex"), encoding: .utf8)
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("A running-page reset helper changed"), String(describing: $0))
        }
        let local = try compile(source.replacingOccurrences(of: #"\global\let\label"#, with: #"\let\label"#))
        XCTAssertFalse(local.messages.contains { $0.hasPrefix("FIELD:changed-label=") })
        XCTAssertEqual(local.pages.count, 1)
        XCTAssertEqual(local.pages[0].runs.filter { $0.role == "header" }.map(\.text).joined(), "Head")
        XCTAssertEqual(local.pages[0].runs.filter { $0.role == "footer" }.map(\.text).joined(), "Foot")
        // Restoring the exact pre-output meaning is also a global effect: the
        // original physical frame had already assigned label to @gobble.
        let equalOuterMeaning = source
            .replacingOccurrences(of: #"\def\ps@fields"#, with: #"\let\SavedLabel\label\def\ps@fields"#)
            .replacingOccurrences(of: #"\global\let\label\ChangedLabel"#,
                                  with: #"\global\let\label\SavedLabel"#)
        XCTAssertThrowsError(try compile(equalOuterMeaning)) {
            XCTAssertTrue(String(describing: $0).contains("A running-page reset helper changed"), String(describing: $0))
        }
    }

    func testIndirectParagraphAndNFSSResetEffectsRemainExplicit() throws {
        let paragraph = try String(contentsOf:
            fixtures.appendingPathComponent("negative/reset-parbox-global.tex"), encoding: .utf8)
        let nfss = try String(contentsOf:
            fixtures.appendingPathComponent("negative/reset-nfss-global.tex"), encoding: .utf8)
        for source in [paragraph, nfss] {
            XCTAssertThrowsError(try compile(source)) {
                XCTAssertTrue(String(describing: $0).contains("A running-page reset helper changed"), String(describing: $0))
            }
        }
        let localParagraph = try compile(paragraph.replacingOccurrences(of:
            #"\global\let\if@nobreak"#, with: #"\let\if@nobreak"#))
        XCTAssertEqual(localParagraph.messages.filter { $0.hasPrefix("FIELD:") }, ["FIELD:wrong-nobreak"])
        let localNFSS = try compile(nfss.replacingOccurrences(of: #"\gdef\f@series"#, with: #"\def\f@series"#))
        XCTAssertEqual(localNFSS.messages.filter { $0.hasPrefix("FIELD:") }, ["FIELD:series=m"])
        // Even an equal global definition crosses the field's local group;
        // it must be diagnosed by assignment provenance, not value inequality.
        let equalNFSS = nfss.replacingOccurrences(of: #"\gdef\f@series{bx}"#, with: #"\gdef\f@series{m}"#)
        XCTAssertThrowsError(try compile(equalNFSS)) {
            XCTAssertTrue(String(describing: $0).contains("A running-page reset helper changed"), String(describing: $0))
        }
        // The right-hand side of the paragraph reset is also observable.
        // The footer may not acquire a new meaning merely because it resets.
        let paragraphDependency = paragraph.replacingOccurrences(of:
            #"\global\let\if@nobreak\iftrue"#, with: #"\global\let\@@par\relax"#)
        XCTAssertThrowsError(try compile(paragraphDependency)) {
            XCTAssertTrue(String(describing: $0).contains("A running-page reset helper changed"), String(describing: $0))
        }
    }

    func testGlobalResetRegisterWritesUseStorageIdentityAndLocalWritesRestore() throws {
        let source = try String(contentsOf:
            fixtures.appendingPathComponent("negative/reset-register-global.tex"), encoding: .utf8)
        let assignments = [
            #"\global\parindent=15pt"#,
            #"\let\ResetLength\parindent\global\advance\ResetLength15pt"#,
            #"\let\ResetLength\parindent\global\multiply\ResetLength1"#,
            #"\let\ResetLength\parindent\global\divide\ResetLength1"#,
            #"\let\ResetSkip\parskip\global\ResetSkip=0pt plus1pt"#,
            #"\skipdef\ResetSkip=12\global\ResetSkip=12pt"#,
            #"\let\ResetTolerance\tolerance\global\ResetTolerance=200"#,
            #"\toksdef\ResetTokens=12\global\ResetTokens{}"#,
            #"\global\sfcode46=3000"#,
            #"\def\Store####1{\everypar{####1}\relax}\global\Store{}"#,
            #"\def\Store####1####2####3{\everypar{####1}\edef####3{\the\everypar}}\global\Store{}X\Stored"#,
            #"\global\expandafter\everypar\expandafter{\the\everypar\relax}"#
        ]
        for assignment in assignments {
            let input = source.replacingOccurrences(of: #"\global\parindent=15pt"#, with: assignment)
            XCTAssertThrowsError(try compile(input), assignment) {
                XCTAssertTrue(String(describing: $0).contains("A running-page reset helper changed"),
                              assignment + ": " + String(describing: $0))
            }
            let local = try compile(input.replacingOccurrences(of: #"\global"#, with: ""))
            XCTAssertEqual(local.messages.filter { $0.hasPrefix("FIELD:") }, ["FIELD:indent=0.0pt"], assignment)
            XCTAssertEqual(local.pages.count, 1, assignment)
        }
        let unrelated = source
            .replacingOccurrences(of: #"\global\parindent=15pt"#,
                with: #"\global\def\Retained{kept}\global\count230=7\global\dimen230=2pt"#)
            .replacingOccurrences(of: #"FIELD:indent=\the\parindent"#,
                with: #"FIELD:retained=\Retained/\the\count230/\the\dimen230"#)
        XCTAssertEqual(try compile(unrelated).messages.filter { $0.hasPrefix("FIELD:") },
                       ["FIELD:retained=kept/7/2.0pt"])
        let nullFont = try String(contentsOf:
            fixtures.appendingPathComponent("negative/global-nullfont.tex"), encoding: .utf8)
        XCTAssertThrowsError(try compile(nullFont)) {
            XCTAssertTrue(String(describing: $0).contains("A persistent font assignment in live running material"),
                          String(describing: $0))
        }
        let localFont = try compile(nullFont.replacingOccurrences(of: #"\global\nullfont"#, with: #"\nullfont"#))
        XCTAssertEqual(localFont.pages.count, 1)
        XCTAssertTrue(localFont.pages[0].runs.filter { $0.role == "header" }.isEmpty)
        XCTAssertEqual(localFont.pages[0].runs.filter { $0.role == "footer" }.map(\.text).joined(), "Foot")
    }
}
