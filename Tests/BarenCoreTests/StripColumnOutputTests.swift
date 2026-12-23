import XCTest
@testable import BarenCore

final class StripColumnOutputTests: XCTestCase {
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=469pt\textheight=550pt\oddsidemargin=0pt\evensidemargin=0pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
    \newenvironment{figure}{\@float{figure}}{\end@float}
    \twocolumn\flushbottom\pagestyle{empty}
    """#

    private func compile(_ body: String, dispatch: String = StripColumnOutput.dispatch,
                         engine: BarenEngineProfile = .dvi) throws -> PageDocument {
        let source = #"""
        \documentclass{probe}\makeatletter
        \newif\if@lastviper\@lastviperfalse
        \newbox\hold@viper\newbox\@viper
        \mathchardef\@Mv=10005 \savingvdiscards=1
        \def\@outputdblcol{\#(StripColumnOutput.pair)}
        \def\@specialoutput{\#(StripColumnOutput.special)}
        \output\#(dispatch)
        \begin{document}
        \#(body)
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": initial]
        return try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: engine)
    }

    private func checkRuleReplay(_ body: String, engine: BarenEngineProfile) throws {
        // The custom strip routine is available only to the document pass.
        // Exercise the same separator on a replayable kernel pair too.
        let kernel = #"\documentclass{probe}\makeatletter\begin{document}"# + body + #"\end{document}"#
        let project = try ProjectInputs(files: ["main.tex": kernel, "probe.cls": initial])
        let job = EngineJob(project: project, fontProfile: .computerModern,
                            engineProfile: engine, outputProduct: .events)
        var result = try job.run("main.tex")
        let live = try XCTUnwrap(job.renderedDocument)
        var layout = try ParagraphLayout.start(profile: .computerModern)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(live.pages), try encoder.encode(layout.build(result).pages))
        result.events.removeLast()
        var edited = try ParagraphLayout.start(profile: .computerModern)
        XCTAssertThrowsError(try edited.build(result)) {
            XCTAssertTrue(String(describing: $0).contains("editing"), "\($0)")
        }
        XCTAssertEqual(live.pages[0].rules.map(\.fillRGB), [0xff0000])
        let changed = kernel.replacingOccurrences(of: #"\def\set@color{"#, with: #"\def\set@color{\typeout{HOOK}"#)
        XCTAssertNotEqual(changed, kernel)
        for width in ["1pt", "0pt"] {
            let input = changed.replacingOccurrences(of: #"\columnseprule=1pt"#, with: #"\columnseprule="# + width)
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                                                   fontProfile: .computerModern, engineProfile: engine)) {
                XCTAssertTrue(String(describing: $0).contains("color driver"), "\(width) \($0)")
            }
        }
    }

    private func compileStrip(_ body: String, setup: String = "",
                              engine: BarenEngineProfile = .dvi) throws -> PageDocument {
        let dist = try ReferenceTeX.current.distribution()
        let style = dist.appendingPathComponent("tex/latex/sttools/cuted.sty")
        guard let data = try? Data(contentsOf: style),
              DisplayCatalogDigest.sha256(data) == "c5b36722c0e04a4257740233f0fed963a95c4b354fe00d0b4b2c3b737d54e5d5" else {
            throw XCTSkip("Requires the cuted 2.0 reference distribution")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = #"""
        \documentclass[twocolumn]{article}
        \usepackage{cuted}
        \pagestyle{empty}
        \makeatletter
        \#(setup)
        \begin{document}
        \#(body)
        \end{document}
        """#
        try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
        return try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
            texmf: dist, fontProfile: .computerModern, engineProfile: engine).document
    }

    func testFirstColumnSplitsAboveTheStripAndHooksPrecedeFollowingBody() throws {
        let doc = try compileStrip(#"""
        \noindent A\write16{PFX:A=\thepage}\par\noindent B.\par
        \noindent F.\par\noindent G.\par
        \begin{strip}
        \noindent H\write16{PFX:H=\thepage}\par
        \end{strip}
        \ifvoid\hold@viper\errmessage{lost strip}\fi
        \noindent R\write16{PFX:R=\thepage}\par\clearpage
        \ifvoid\hold@viper\else\errmessage{retained strip}\fi
        \noindent End.\par
        """#, setup: #"\preCutedStrip{\vskip2pt}\postCutedStrip{\vskip1pt}"#)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:A=1", "PFX:H=1", "PFX:R=1"])
        let first = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(first.map(\.text).joined(), "AB.F.G.HR")
        let a = try XCTUnwrap(first.first { $0.text == "A" })
        let f = try XCTUnwrap(first.first { $0.text == "F" })
        XCTAssertEqual(f.xSP - a.xSP, 239 * 65_536 + 32_768)
        XCTAssertEqual(a.ySP, f.ySP)
        XCTAssertEqual(first.first { $0.text == "H" }?.ySP, 11_486_495)
        XCTAssertEqual(first.first { $0.text == "R" }?.ySP, 13_255_967)
        XCTAssertEqual(doc.pages.last?.runs.map(\.text).joined(), "End.")
    }

    func testStripDestinationsMoveWithTheirBoxesAndRemainUnique() throws {
        let source = #"""
        \noindent A\pdfdest name {early} xyz\par\noindent B\par
        \begin{strip}\noindent X\pdfdest name {wide} xyz\par\end{strip}
        \noindent C\pdfdest name {late} xyz\par
        """#
        let doc = try compileStrip(source, engine: .pdfTeX)
        let anchors = doc.pages.flatMap(\.anchors)
        XCTAssertEqual(anchors.map(\.id), ["early", "wide", "late"])
        XCTAssertEqual(anchors.map(\.ySP), [8_865_055, 10_568_991, 12_272_927])
        XCTAssertThrowsError(try compileStrip(source.replacingOccurrences(of: "{late}", with: "{early}"),
                                              engine: .pdfTeX)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
        }
    }

    func testStripRegisterCanBeReusedOnNextPageBeforeAFloatPage() throws {
        let doc = try compileStrip(#"""
        \noindent A\par\noindent B\par\begin{strip}X\par\end{strip}
        \noindent C\par\clearpage
        \noindent D\par\noindent E\par\begin{strip}Y\par\end{strip}
        \noindent F\par\clearpage
        \begin{figure*}[p]\noindent T\end{figure*}\clearpage
        \noindent Last.\par
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ABXC", "DEYF", "T", "Last."])
    }

    func testRecordingOrdinaryColumnsDoesNotConsumeInsertions() throws {
        let doc = try compileStrip(#"""
        \markboth{L}{R}
        \noindent A\footnote{Note.}\par
        \begin{figure}[b]\noindent Fig.\end{figure}
        \newpage\noindent B\par
        """#)
        XCTAssertEqual(doc.pages.count, 1)
        let text = doc.pages.flatMap(\.runs).map(\.text).joined()
        for item in ["A", "B", "Fig.", "Note."] {
            XCTAssertEqual(text.components(separatedBy: item).count, 2, text)
        }
    }

    func testUnsupportedStripCannotLoseEitherColumnOrAChangedBox() throws {
        let body = #"\noindent A.\par\noindent B.\par\begin{strip}Wide.\par\end{strip}"#
        _ = try compileStrip(body + #"\noindent Last."#)
        for input in [#"\noindent Left.\par\newpage"# + body, body + #"\setbox\hold@viper=\box\voidb@x X"#,
                      body + #"\global\ht\hold@viper=1pt X"#, body + #"\par"# + body] {
            XCTAssertThrowsError(try compileStrip(input)) {
                XCTAssertTrue(String(describing: $0).lowercased().contains("strip"), "\($0)")
            }
        }
    }

    func testOrdinaryPairsPreserveDeferredWritesAndColumnOrder() throws {
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(#"""
            \noindent A\write16{LEFT=\thepage}\newpage
            \noindent B\write16{RIGHT=\thepage}\clearpage
            \noindent C\write16{NEXT=\thepage}\par
            """#, engine: engine)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"])
            XCTAssertEqual(doc.messages, ["LEFT=1", "RIGHT=1", "NEXT=2"])
            let first = try XCTUnwrap(doc.pages.first)
            let right = try XCTUnwrap(first.runs.last), left = try XCTUnwrap(first.runs.first)
            XCTAssertEqual(right.xSP - left.xSP, 239 * 65_536 + 32_768)
        }
    }

    func testFloatAndClearPageUseTheStandardColumnWhenNoStripIsPending() throws {
        let doc = try compile(#"""
        \noindent A\par
        \begin{figure}[h]F\write16{HERE=\thepage}\end{figure}
        \noindent B\par\clearpage\noindent C
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AFB", "C"])
        XCTAssertTrue(doc.messages.contains("HERE=1"))
    }

    func testInvisibleDividerDoesNotPublishTheOrderOfDeferredWrites() throws {
        let driver = #"""
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \def\default@color{gray 0}\let\current@color\default@color
        """#
        let body = #"\noindent A\write16{LEFT=\thepage}\newpage\noindent B"#
        for profile in [BarenEngineProfile.standard, .dvi] {
            let doc = try compile(driver + body, engine: profile)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.runs.map(\.text), ["A", "B"])
            XCTAssertTrue(page.rules.isEmpty)
            XCTAssertNil(page.paintOrder)
            XCTAssertEqual(doc.messages.filter { $0 == "LEFT=1" }.count, 1)
            let explicit = try compile(driver + body + #"\special{color push gray 0}C\special{color pop}"#, engine: profile)
            XCTAssertNotNil(explicit.pages.first?.paintOrder)
            XCTAssertEqual(explicit.pages.first?.runs.last?.fillRGB, 0)
        }
    }

    func testStandardProfileValidatesScopedDVIInkAtColumnBreaks() throws {
        let driver = #"""
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \def\default@color{gray 0}\let\current@color\default@color
        """#
        let body = #"""
        \noindent\special{color push rgb 0 0 1}A\newpage
        \noindent B\special{color pop}\clearpage
        \noindent C
        """#
        for profile in [BarenEngineProfile.standard, .dvi] {
            let red = #"\def\default@color{rgb 1 0 0}\columnseprule=1pt "#
            try checkRuleReplay(driver + red + body, engine: profile)
            let colored = try compile(driver + red + body, engine: profile)
            XCTAssertEqual(colored.pages[0].rules.map(\.fillRGB), [0xff0000])
            let black = try compile(driver + #"\columnseprule=1pt "# + body, engine: profile)
            XCTAssertEqual(black.pages[0].rules.map(\.fillRGB), [0])
            XCTAssertEqual(black.pages.flatMap(\.runs).map(\.fillRGB), [255, 255, nil])
            XCTAssertEqual(colored.pages.flatMap { $0.runs.map(\.fillRGB) }, [255, 255, nil])
            let gray = #"\def\default@color{gray 0.5}\columnseprule=1pt "#
            let exact = try compile(driver + gray + body, engine: profile)
            XCTAssertEqual(exact.pages[0].rules.first?.fillRGBComponents?.red, 0.5)
        }
        let pdf = #"""
        \chardef\main@pdfcolorstack=0\def\@pdfcolorstack{\main@pdfcolorstack}
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color}
        \def\reset@color{\pdfcolorstack\@pdfcolorstack pop\relax}
        \def\default@color{1 0 0 rg 1 0 0 RG}\columnseprule=1pt
        \noindent\pdfcolorstack0 push{0 0 1 rg 0 0 1 RG}A\newpage
        \noindent B\pdfcolorstack0 pop\clearpage\noindent C
        """#
        try checkRuleReplay(pdf, engine: .pdfTeX)
        let painted = try compile(pdf, engine: .pdfTeX)
        XCTAssertEqual(painted.pages[0].rules.map(\.fillRGB), [0xff0000])
        XCTAssertEqual(painted.pages.flatMap(\.runs).map(\.fillRGB), [255, 255, nil])
        let unruled = try compile(driver + #"""
        \columnseprule=0pt
        \noindent\special{ps: 1 0 0 setrgbcolor}A\newpage
        \noindent B\clearpage
        """#)
        XCTAssertTrue(unruled.pages[0].rules.isEmpty)
        XCTAssertEqual(unruled.pages.flatMap(\.runs).map(\.fillRGB), [0xff0000, nil])
        let reference = try compile(driver + body)
        let result = try compile(driver + body, engine: .standard)
        XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"])
        let colors = result.pages.flatMap { $0.runs.map(\.fillRGB) }
        XCTAssertEqual(colors, [255, 255, nil])
        XCTAssertEqual(colors, reference.pages.flatMap { $0.runs.map(\.fillRGB) })
        XCTAssertEqual(result.pages.flatMap { $0.runs.map(\.xSP) }, reference.pages.flatMap { $0.runs.map(\.xSP) })
        XCTAssertEqual(result.pages.flatMap { $0.runs.map(\.ySP) }, reference.pages.flatMap { $0.runs.map(\.ySP) })
        for change in [#"\def\reset@color{}"#, #"\def\set@color{\special{color push gray 0}}"#,
                       #"\def\default@color{unknown}"#, #"\let\special\relax"#] {
            XCTAssertThrowsError(try compile(driver + change + #"\noindent A\clearpage B"#, engine: .standard)) {
                XCTAssertTrue(String(describing: $0).contains("strip"), "\(change) \($0)")
            }
        }
        XCTAssertThrowsError(try compile(driver + #"\noindent A\clearpage B"#, engine: .pdfTeX)) {
            XCTAssertTrue(String(describing: $0).contains("strip"), "\($0)")
        }
        let extended = #"""
        \def\XC@default@color{D}\let\XC@bcolor\relax\let\XC@ecolor\relax
        \let\XC@mcolor\relax
        \def\XC@display{\XC@bcolor\XC@mcolor\set@color\XC@ecolor\ignorespaces}
        \protected\def\normalcolor{\let\current@color\default@color
          \let\XC@current@color\XC@default@color\XC@display}
        """#
        for profile in [BarenEngineProfile.standard, .dvi] {
            let plain = try compile(driver + extended + body, engine: profile)
            XCTAssertEqual(plain.pages.flatMap { $0.runs.map(\.fillRGB) }, colors)
            for hook in [#"\def\XC@mcolor{\typeout{HOOK}}"#, #"\def\XC@bcolor{\global\let\foo\relax}"#,
                         #"\def\XC@ecolor{EDIT}"#, #"\def\ignorespaces{EDIT}"#,
                         #"\def\XC@display{\XC@bcolor EDIT\XC@mcolor\set@color\XC@ecolor\ignorespaces}"#] {
                XCTAssertThrowsError(try compile(driver + extended + hook + body, engine: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("implicit column color"), "\(hook) \($0)")
                }
            }
        }
    }

    func testStandardStripChecksTheSelectedBranchOfAnExtendedColorReset() throws {
        let dvi = #"""
        \def\default@color{gray 0}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        """#
        let pdf = #"""
        \chardef\main@pdfcolorstack=0\def\@pdfcolorstack{\main@pdfcolorstack}
        \def\set@color{\pdfcolorstack\@pdfcolorstack push{\current@color}\aftergroup\reset@color}
        \def\reset@color{\pdfcolorstack\@pdfcolorstack pop\relax}
        \def\default@color{0 g 0 G}
        """#
        let extended = #"""
        \protected\def\normalcolor{\let\current@color\default@color
          \let\XC@current@color\XC@default@color\XC@display}
        \def\XC@default@color{D}\let\XC@bcolor\relax\let\XC@mcolor\relax\let\XC@ecolor\relax
        \def\XC@let@cN#1{\expandafter\let\csname#1\endcsname}
        \def\XC@display{\XC@bcolor\XC@let@cN{\string\color@.}\XC@current@color
          \ifnum\checkcolor>2 \typeout{CHANGED}\fi\XC@mcolor\set@color\XC@ecolor\ignorespaces}
        """#
        let body = #"\noindent A\newpage\noindent B\clearpage\noindent C"#
        for profile in [BarenEngineProfile.dvi, .standard, .pdfTeX] {
            let setup = (profile == .pdfTeX ? pdf : dvi) + extended
            let result = try compile(setup + #"\def\checkcolor{0}"# + body, engine: profile)
            XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"])
            for active in [#"\def\checkcolor{3}"#, #"\def\checkcolor{\ifhmode\ifinner3\else0\fi\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\lastnodetype=11 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\gluestretchorder\lastskip=1 3\else0\fi}"#,
                           #"\def\checkcolor{\ifdim\gluestretch\lastskip=1pt 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\currentgrouplevel>2 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\currentiflevel>2 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\currentiftype=0 3\else0\fi}"#,
                           #"\let\branch\currentifbranch\def\checkcolor{\ifnum\branch=1 3\else0\fi}"#,
                           #"\def\checkcolor{\ifnum\inputlineno>1 3\else0\fi}"#] {
                XCTAssertThrowsError(try compile(setup + active + body, engine: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("implicit column color"), "\(active) \($0)")
                }
            }
        }
    }

    func testStandardStripCannotBorrowADVIPrologueColor() throws {
        let text = #"""
        \begingroup\catcode37=12 \gdef\percent{%}\endgroup
        \immediate\openout8=main.xcp
        \immediate\write8{\percent!}
        \immediate\write8{TeXDict begin}
        \immediate\write8{/XC@blueMatte{0 0 1}XCrgb}
        \immediate\write8{end}
        \immediate\closeout8
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \def\default@color{XC@blueMatte}
        \noindent A\clearpage B
        """#
        let headers = #"\AtBeginDvi{\special{header=xcolor.pro}\special{header=\jobname.xcp}}"#
        let doc = try compile(headers + #"\columnseprule=1pt "# + text)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertEqual(doc.pages[0].rules.map(\.fillRGB), [255])
        XCTAssertThrowsError(try compile(text)) {
            XCTAssertTrue(String(describing: $0).contains("Incomplete xcolor prologue"), "\($0)")
        }
        XCTAssertThrowsError(try compile(text, engine: .standard)) {
            XCTAssertTrue(String(describing: $0).contains("strip"), "\($0)")
        }
    }

    func testChangedDispatchStaysCustomAndLateChangesCannotDisappear() {
        let changed = StripColumnOutput.dispatch.replacingOccurrences(of: #"\@opcol"#, with: #"\typeout{EDIT}\@opcol"#)
        XCTAssertThrowsError(try compile("A", dispatch: changed))
        for change in [#"\def\@specialoutput{\typeout{EDIT}}"#, #"\let\@outputdblcol\relax"#,
                       #"\@lastvipertrue"#, #"\def\@lastviperfalse{\typeout{EDIT}}"#,
                       #"\setbox\@viper=\vbox{X}"#, #"\setbox\hold@viper=\vbox{X}"#,
                       #"\let\@viper\hold@viper"#, #"\mathchardef\@Mv=10004"#,
                       #"\def\@combinedblfloats{\typeout{EDIT}}"#] {
            XCTAssertThrowsError(try compile(#"\noindent A\par "# + change + #"\clearpage B"#), change) {
                XCTAssertTrue(String(describing: $0).contains("strip"), "\(change) \($0)")
            }
        }
        for value in [-10_004, -10_005] {
            XCTAssertThrowsError(try compile(#"\noindent A\par\penalty\#(value)\relax"#)) {
                XCTAssertTrue(String(describing: $0).contains("special output penalty \(value)"), "\($0)")
            }
        }
        XCTAssertThrowsError(try compile(#"\def\@makecol{}\noindent A"#)) {
            XCTAssertTrue(String(describing: $0).contains("makecol"), "\($0)")
        }
    }
}
